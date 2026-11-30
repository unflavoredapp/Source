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

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        kind: ActivityKind,
        level: ActivityLevel = .info,
        title: String,
        detail: String = "",
        meta: [String: String] = [:]
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.level = level
        self.title = title
        self.detail = detail
        self.meta = meta
    }

    var exportBlock: String {
        let stamp = ISO8601DateFormatter().string(from: date)
        var lines = ["[\(stamp)] \(kind.rawValue.uppercased()) · \(level.rawValue) · \(title)"]
        if !detail.isEmpty { lines.append("  \(detail)") }
        for key in meta.keys.sorted() {
            if let value = meta[key], !value.isEmpty {
                lines.append("  \(key): \(value)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Persistent ring buffer of user-visible app actions (download / decrypt / install / OTA / sign).
@MainActor
final class ActivityLogStore: ObservableObject {
    static let shared = ActivityLogStore()

    @Published private(set) var events: [ActivityEvent] = []

    private let defaultsKey = "UnL.activityLog.v1"
    private let maxEvents = 400

    private init() {
        events = Self.load()
    }

    func record(
        kind: ActivityKind,
        level: ActivityLevel = .info,
        title: String,
        detail: String = "",
        meta: [String: String] = [:]
    ) {
        let event = ActivityEvent(
            kind: kind,
            level: level,
            title: title,
            detail: detail,
            meta: meta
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
        bytes: Int64? = nil
    ) {
        var meta: [String: String] = [
            "app": name,
            "bundle": bundleID,
            "version": version
        ]
        if let source, !source.isEmpty { meta["source"] = source }
        if let bytes, bytes > 0 {
            meta["size"] = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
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
        error: String? = nil
    ) {
        var meta: [String: String] = [
            "app": name,
            "bundle": bundleID,
            "version": version
        ]
        if let source, !source.isEmpty { meta["source"] = source }
        if let path, !path.isEmpty { meta["path"] = path }
        if let bytes, bytes > 0 {
            meta["size"] = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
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
        via: String = "FairPlay"
    ) {
        var meta: [String: String] = [
            "app": name,
            "bundle": bundleID,
            "engine": via
        ]
        if let output { meta["output"] = output }
        record(
            kind: .decrypt,
            level: success ? .success : .failure,
            title: success ? "Decrypt finished · \(name)" : "Decrypt failed · \(name)",
            detail: message ?? (success ? "Removed FairPlay encryption" : "Decrypt did not complete"),
            meta: meta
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
        extra: [String: String] = [:]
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
            meta: meta
        )
    }

    func signEvent(
        name: String,
        success: Bool,
        detail: String = "",
        meta: [String: String] = [:]
    ) {
        var m = meta
        m["app"] = name
        record(
            kind: .sign,
            level: success ? .success : .failure,
            title: success ? "Signed · \(name)" : "Sign failed · \(name)",
            detail: detail,
            meta: m
        )
    }

    func serverLine(_ line: String) {
        record(
            kind: .ota,
            level: line.localizedCaseInsensitiveContains("fail") ? .warning : .info,
            title: "Install server",
            detail: line,
            meta: ["channel": "loopback"]
        )
    }

    // MARK: - Persistence

    private func persist() {
        guard let data = try? JSONEncoder().encode(events) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    private static func load() -> [ActivityEvent] {
        guard let data = UserDefaults.standard.data(forKey: "UnL.activityLog.v1"),
              let decoded = try? JSONDecoder().decode([ActivityEvent].self, from: data) else {
            return []
        }
        return decoded
    }
}
