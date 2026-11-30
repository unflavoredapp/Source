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

    /// Markdown block so kinds read as distinct sections in the continual feed.
    var exportBlock: String {
        let stamp = ISO8601DateFormatter().string(from: date)
        let levelMark: String = {
            switch level {
            case .success: return "OK"
            case .failure: return "FAIL"
            case .warning: return "WARN"
            case .info: return "INFO"
            }
        }()
        var lines = [
            "",
            "## \(kind.rawValue.uppercased()) · \(levelMark)",
            "**\(title)**",
            "`\(stamp)`"
        ]
        if !detail.isEmpty {
            lines.append("")
            lines.append(detail)
        }
        let metaLines = meta.keys.sorted().compactMap { key -> String? in
            guard let value = meta[key], !value.isEmpty else { return nil }
            return "- **\(key):** \(value)"
        }
        if !metaLines.isEmpty {
            lines.append("")
            lines.append(contentsOf: metaLines)
        }
        if !transcript.isEmpty {
            lines.append("")
            lines.append("```")
            for line in transcript.split(separator: "\n", omittingEmptySubsequences: false) {
                lines.append(String(line))
            }
            lines.append("```")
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

    private let defaultsKey = "UnL.activityLog.v2"
    private let maxEvents = 800

    private init() {
        events = Self.load()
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
    }

    func clear() {
        events = []
        persist()
    }

    /// Chronological (oldest → newest) continuous transcript — one feed, not cards.
    var chronologicalEvents: [ActivityEvent] {
        events.reversed()
    }

    /// Flattened continual log for on-screen feed + copy/export.
    var continualFeedText: String {
        if events.isEmpty {
            return "_No activity yet — downloads, decrypts, signs, and installs append here._"
        }
        return chronologicalEvents.map(\.exportBlock).joined(separator: "\n")
    }

    var exportText: String { continualFeedText }

    /// Full install-log document: fingerprint identity + privilege + continual feed.
    func fingerprintDocument(
        code: String,
        privilegeTitle: String,
        privilegeNote: String?,
        fingerprintLines: [(String, String)]
    ) -> String {
        let fingerprint = fingerprintLines
            .map { "- **\($0.0):** \($0.1)" }
            .joined(separator: "\n")
        var privilege = "- **Role:** \(privilegeTitle)"
        if let privilegeNote, !privilegeNote.isEmpty {
            privilege += "\n- **Note:** \(privilegeNote)"
        }
        return """
        # UnL Install Log

        ## License
        `\(code)`

        ## Privileges
        \(privilege)

        ## Fingerprint
        \(fingerprint)

        ---

        # Continual feed
        \(continualFeedText)
        """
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
