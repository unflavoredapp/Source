import Foundation
import SwiftUI

/// Categories for the Install Log activity feed.
enum ActivityKind: String, Codable, CaseIterable, Identifiable {
    case download
    case decrypt
    case install
    case sign
    case ota
    case account
    case general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .download: return "activity_kind_download".localized
        case .decrypt: return "activity_kind_decrypt".localized
        case .install: return "activity_kind_install".localized
        case .sign: return "activity_kind_sign".localized
        case .ota: return "activity_kind_ota".localized
        case .account: return "activity_kind_account".localized
        case .general: return "activity_kind_general".localized
        }
    }

    var systemImage: String {
        switch self {
        case .download: return "arrow.down.circle.fill"
        case .decrypt: return "lock.open.fill"
        case .install: return "square.and.arrow.down.fill"
        case .sign: return "signature"
        case .ota: return "globe"
        case .account: return "person.crop.circle"
        case .general: return "list.bullet.rectangle"
        }
    }
}

enum ActivityLevel: String, Codable {
    case info
    case success
    case warning
    case failure

    var color: Color {
        switch self {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .failure: return .red
        }
    }
}

struct ActivityEvent: Identifiable, Codable, Equatable {
    let id: UUID
    let date: Date
    let kind: ActivityKind
    let level: ActivityLevel
    let title: String
    let detail: String
    /// Structured extras (source URL, OTA method, size, bundle, version…).
    let meta: [String: String]
    /// Full raw transcript — never trimmed for display; uN hides nothing.
    let transcript: String

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        kind: ActivityKind,
        level: ActivityLevel = .info,
        title: String,
        detail: String = "",
        meta: [String: String] = [:],
        transcript: String = ""
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.level = level
        self.title = title
        self.detail = detail
        self.meta = meta
        self.transcript = transcript
    }

    /// Plain export block for Copy Log (matches on-screen card fields).
    var exportBlock: String {
        let stamp = ISO8601DateFormatter().string(from: date)
        var lines = ["[\(stamp)] \(kind.rawValue.uppercased()) · \(level.rawValue) · \(title)"]
        if !detail.isEmpty { lines.append("  \(detail)") }
        for key in meta.keys.sorted() {
            if let value = meta[key], !value.isEmpty {
                lines.append("  \(key): \(value)")
            }
        }
        if !transcript.isEmpty {
            lines.append("  --- transcript ---")
            for line in transcript.split(separator: "\n", omittingEmptySubsequences: false) {
                lines.append("  \(line)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Persistent ring buffer of user-visible app actions (download / decrypt / install / OTA / sign).
/// Intentionally verbose — full transcripts, no redaction of technical detail.
@MainActor
final class ActivityLogStore: ObservableObject {
    static let shared = ActivityLogStore()

    @Published private(set) var events: [ActivityEvent] = []
    /// Events newer than the last time Install Log was opened (Tube top-bar bell badge).
    @Published private(set) var unseenCount: Int = 0

    private let defaultsKey = "UnL.activityLog.v2"
    private let seenKey = "UnL.activityLog.lastSeenAt.v1"
    private let maxEvents = 800
    private var lastSeenAt: Date

    private init() {
        // First launch of the Tube bell: start "seen" at now so old history doesn't badge 9+.
        if let stored = UserDefaults.standard.object(forKey: seenKey) as? Date {
            lastSeenAt = stored
        } else {
            lastSeenAt = Date()
            UserDefaults.standard.set(lastSeenAt, forKey: seenKey)
        }
        events = Self.load()
        refreshUnseenCount()
    }

    func record(
        kind: ActivityKind,
        level: ActivityLevel = .info,
        title: String,
        detail: String = "",
        meta: [String: String] = [:],
        transcript: String = ""
    ) {
        let event = ActivityEvent(
            kind: kind,
            level: level,
            title: title,
            detail: detail,
            meta: meta,
            transcript: transcript
        )
        events.insert(event, at: 0)
        if events.count > maxEvents {
            events = Array(events.prefix(maxEvents))
        }
        persist()
        refreshUnseenCount()
    }

    func clear() {
        events = []
        persist()
        refreshUnseenCount()
    }

    /// Call when the user opens Install Log so the Tube bell badge clears.
    func markAllSeen() {
        lastSeenAt = Date()
        UserDefaults.standard.set(lastSeenAt, forKey: seenKey)
        unseenCount = 0
    }

    private func refreshUnseenCount() {
        unseenCount = events.filter { $0.date > lastSeenAt }.count
    }

    var exportText: String {
        if events.isEmpty { return "(no activity yet)" }
        return events.map(\.exportBlock).joined(separator: "\n\n")
    }

    // MARK: - Convenience recorders

    func downloadStarted(
        name: String,
        bundleID: String,
        version: String,
        source: String?,
        bytes: Int64? = nil,
        extra: [String: String] = [:]
    ) {
        var meta: [String: String] = [
            "app": name,
            "bundle": bundleID,
            "version": version
        ]
        for (k, v) in extra where !v.isEmpty { meta[k] = v }
        if let source, !source.isEmpty { meta["source"] = source }
        if let bytes, bytes > 0 {
            meta["size"] = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            meta["bytes"] = "\(bytes)"
        }
        record(
            kind: .download,
            level: .info,
            title: "Download started · \(name)",
            detail: source.map { "Fetching from \($0)" } ?? "Fetching IPA",
            meta: meta
        )
    }

    func downloadFinished(
        name: String,
        bundleID: String,
        version: String,
        source: String?,
        path: String?,
        bytes: Int64?,
        success: Bool,
        error: String? = nil,
        extra: [String: String] = [:]
    ) {
        var meta: [String: String] = [
            "app": name,
            "bundle": bundleID,
            "version": version,
            "success": success ? "true" : "false"
        ]
        for (k, v) in extra where !v.isEmpty { meta[k] = v }
        if let source, !source.isEmpty { meta["source"] = source }
        if let path, !path.isEmpty { meta["path"] = path }
        if let bytes, bytes > 0 {
            meta["size"] = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            meta["bytes"] = "\(bytes)"
        }
        if let error, !error.isEmpty { meta["error"] = error }
        record(
            kind: .download,
            level: success ? .success : .failure,
            title: success ? "Download finished · \(name)" : "Download failed · \(name)",
            detail: error ?? (success ? "IPA saved locally" : "Download did not complete"),
            meta: meta
        )
    }

    func decryptFinished(
        name: String,
        bundleID: String,
        success: Bool,
        output: String?,
        message: String?,
        via: String = "FairPlay",
        transcript: String = "",
        extra: [String: String] = [:]
    ) {
        var meta: [String: String] = [
            "app": name,
            "bundle": bundleID,
            "engine": via,
            "success": success ? "true" : "false"
        ]
        for (k, v) in extra where !v.isEmpty { meta[k] = v }
        if let output { meta["output"] = output }
        if let message, !message.isEmpty { meta["message"] = message }
        meta["transcript_lines"] = "\(transcript.split(separator: "\n", omittingEmptySubsequences: false).count)"
        record(
            kind: .decrypt,
            level: success ? .success : .failure,
            title: success ? "Decrypt finished · \(name)" : "Decrypt failed · \(name)",
            detail: message ?? (success ? "Removed FairPlay encryption" : "Decrypt did not complete"),
            meta: meta,
            transcript: transcript
        )
    }

    func installEvent(
        name: String,
        bundleID: String,
        version: String?,
        method: String,
        phase: String,
        level: ActivityLevel = .info,
        detail: String = "",
        extra: [String: String] = [:],
        transcript: String = ""
    ) {
        var meta = extra
        meta["app"] = name
        meta["bundle"] = bundleID
        meta["method"] = method
        if let version, !version.isEmpty { meta["version"] = version }
        meta["phase"] = phase
        let kind: ActivityKind = method.lowercased().contains("ota") || method.lowercased().contains("itms")
            ? .ota
            : .install
        record(
            kind: kind,
            level: level,
            title: "\(phase) · \(name)",
            detail: detail.isEmpty ? "Install via \(method)" : detail,
            meta: meta,
            transcript: transcript
        )
    }

    func signEvent(
        name: String,
        success: Bool,
        detail: String = "",
        meta: [String: String] = [:],
        transcript: String = ""
    ) {
        var m = meta
        m["app"] = name
        m["success"] = success ? "true" : "false"
        m["transcript_lines"] = "\(transcript.split(separator: "\n", omittingEmptySubsequences: false).count)"
        record(
            kind: .sign,
            level: success ? .success : .failure,
            title: success ? "Signed · \(name)" : "Sign failed · \(name)",
            detail: detail,
            meta: m,
            transcript: transcript
        )
    }

    func serverLine(_ line: String) {
        record(
            kind: .ota,
            level: line.localizedCaseInsensitiveContains("fail") ? .warning : .info,
            title: "Install server",
            detail: line,
            meta: ["channel": "loopback", "raw": line]
        )
    }

    // MARK: - Persistence

    private func persist() {
        guard let data = try? JSONEncoder().encode(events) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    private static func load() -> [ActivityEvent] {
        // Prefer v2; fall back to v1 (no transcript) if present.
        if let data = UserDefaults.standard.data(forKey: "UnL.activityLog.v2"),
           let decoded = try? JSONDecoder().decode([ActivityEvent].self, from: data) {
            return decoded
        }
        // Legacy v1 payloads without `transcript` — decode via a shim.
        struct LegacyEvent: Codable {
            let id: UUID
            let date: Date
            let kind: ActivityKind
            let level: ActivityLevel
            let title: String
            let detail: String
            let meta: [String: String]
        }
        if let data = UserDefaults.standard.data(forKey: "UnL.activityLog.v1"),
           let legacy = try? JSONDecoder().decode([LegacyEvent].self, from: data) {
            return legacy.map {
                ActivityEvent(
                    id: $0.id,
                    date: $0.date,
                    kind: $0.kind,
                    level: $0.level,
                    title: $0.title,
                    detail: $0.detail,
                    meta: $0.meta,
                    transcript: ""
                )
            }
        }
        return []
    }
}
