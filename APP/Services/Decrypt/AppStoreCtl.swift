import Foundation
import UIKit

/// Bridge to the on-device [appstorectl](https://github.com/appknox/appstorectl) CLI.
/// Available only on jailbroken devices where the package is installed
/// (`apt install` the release `.deb`). Uses Apple's own purchase pipeline to
/// install a free App Store app, then exports a decrypted IPA.
@MainActor
final class AppStoreCtl: ObservableObject {
    static let shared = AppStoreCtl()

    static let preferredKey = "APP.appStoreCtlPreferred"
    static let projectURL = URL(string: "https://github.com/appknox/appstorectl")!

    @Published private(set) var binaryPath: String?
    @Published private(set) var versionText: String?
    @Published private(set) var isBusy = false
    @Published var lastError: String?

    /// When true and the CLI is present, free-app decrypt prefers AppStoreCTL.
    var isPreferred: Bool {
        get { UserDefaults.standard.bool(forKey: Self.preferredKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.preferredKey)
            objectWillChange.send()
        }
    }

    var isAvailable: Bool { binaryPath != nil }

    var shouldUseForFreeApps: Bool { isAvailable && isPreferred }

    private init() {
        refresh()
    }

    func refresh() {
        binaryPath = Self.resolveBinaryPath()
        versionText = nil
        lastError = nil
        guard let path = binaryPath else { return }
        Task.detached(priority: .utility) { [weak self] in
            let ver = (try? ExternalProcess.run(executable: path, arguments: ["version"]))?.stdout
                .trimmingCharacters(in: .whitespacesAndNewlines)
            await MainActor.run {
                self?.versionText = (ver?.isEmpty == false) ? ver : nil
            }
        }
    }

    // MARK: - Paths

    /// Rootless + rootful locations used by palera1n / Dopamine / Liter8 packages.
    static let candidatePaths: [String] = [
        "/var/jb/usr/bin/appstorectl",
        "/var/jb/bin/appstorectl",
        "/usr/bin/appstorectl",
        "/usr/local/bin/appstorectl",
        "/var/bin/appstorectl",
        "/opt/bin/appstorectl"
    ]

    static func resolveBinaryPath() -> String? {
        let fm = FileManager.default
        for path in candidatePaths {
            if fm.isExecutableFile(atPath: path) || fm.fileExists(atPath: path) {
                return path
            }
        }
        // Last resort on jailbreaks with a custom PATH (avoid spawning sh in sandbox otherwise).
        guard EnvironmentDetector.shared.isJailbroken,
              FileManager.default.fileExists(atPath: "/bin/sh") || FileManager.default.fileExists(atPath: "/var/jb/bin/sh") else {
            return nil
        }
        let shell = FileManager.default.fileExists(atPath: "/var/jb/bin/sh") ? "/var/jb/bin/sh" : "/bin/sh"
        if let pathResult = try? ExternalProcess.run(
            executable: shell,
            arguments: ["-lc", "command -v appstorectl"]
        ), pathResult.status == 0 {
            let trimmed = pathResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, fm.fileExists(atPath: trimmed) { return trimmed }
        }
        return nil
    }

    // MARK: - Install + export

    struct InstallRequest {
        let bundleID: String
        let adamID: Int?
        let displayName: String
        let outputDirectory: URL
    }

    /// Purchases (free), installs, decrypts, and exports an IPA via appstorectl.
    /// Streams CLI lines through `onLine`. Returns the written IPA URL.
    func installAndExport(
        _ request: InstallRequest,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let binary = binaryPath ?? Self.resolveBinaryPath() else {
            throw AppStoreCtlError.notInstalled
        }
        binaryPath = binary

        try FileManager.default.createDirectory(
            at: request.outputDirectory,
            withIntermediateDirectories: true
        )

        let safeName = request.bundleID
            .replacingOccurrences(of: "/", with: "_")
        let outputURL = request.outputDirectory
            .appendingPathComponent("\(safeName)_appstorectl-decrypted.ipa")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        var args = ["install", request.bundleID, "-o", outputURL.path, "--accept"]
        if let adam = request.adamID, adam > 0 {
            args += ["--adam", String(adam)]
        }

        isBusy = true
        lastError = nil
        defer { isBusy = false }

        onLine("appstorectl \(args.joined(separator: " "))")
        onLine("binary  \(binary)")

        let result = try await Task.detached(priority: .userInitiated) {
            try ExternalProcess.run(
                executable: binary,
                arguments: args,
                onLine: { line in
                    onLine(line)
                }
            )
        }.value

        if result.status != 0 {
            let detail = [result.stderr, result.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? "exit \(result.status)"
            lastError = detail
            throw AppStoreCtlError.commandFailed(detail)
        }

        // Prefer the -o path; fall back to parsing "[+] wrote <path>".
        if FileManager.default.fileExists(atPath: outputURL.path) {
            return outputURL
        }
        if let written = Self.parseWrotePath(from: result.stdout + "\n" + result.stderr),
           FileManager.default.fileExists(atPath: written) {
            let dest = outputURL
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: written), to: dest)
            return dest
        }
        throw AppStoreCtlError.outputMissing
    }

    /// Export + decrypt an already-installed app (no purchase).
    func exportInstalled(
        bundleID: String,
        outputDirectory: URL,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard let binary = binaryPath ?? Self.resolveBinaryPath() else {
            throw AppStoreCtlError.notInstalled
        }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let outputURL = outputDirectory.appendingPathComponent("\(bundleID)_appstorectl-decrypted.ipa")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        let args = ["export", bundleID, "-o", outputURL.path]
        isBusy = true
        defer { isBusy = false }
        let result = try await Task.detached(priority: .userInitiated) {
            try ExternalProcess.run(executable: binary, arguments: args, onLine: onLine)
        }.value
        guard result.status == 0, FileManager.default.fileExists(atPath: outputURL.path) else {
            throw AppStoreCtlError.commandFailed(result.stderr.isEmpty ? result.stdout : result.stderr)
        }
        return outputURL
    }

    private static func parseWrotePath(from text: String) -> String? {
        // [+] wrote       /var/jb/tmp/appstorectl-exports/….ipa   468.8 KB
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains("wrote") else { continue }
            let parts = trimmed.split(whereSeparator: \.isWhitespace)
            if let ipa = parts.first(where: { $0.lowercased().hasSuffix(".ipa") }) {
                return String(ipa)
            }
        }
        return nil
    }
}

enum AppStoreCtlError: LocalizedError {
    case notInstalled
    case paidApp
    case commandFailed(String)
    case outputMissing

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "appstorectl_err_missing".localized
        case .paidApp:
            return "appstorectl_err_paid".localized
        case .commandFailed(let detail):
            return "appstorectl_err_failed".localized + "\n" + detail
        case .outputMissing:
            return "appstorectl_err_no_output".localized
        }
    }
}
