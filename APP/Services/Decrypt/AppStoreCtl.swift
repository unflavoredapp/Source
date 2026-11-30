import Darwin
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

    /// When true, free-app pull/decrypt must use AppStoreCTL — never silent FairPlay CDN fallback.
    var isPreferred: Bool {
        get { UserDefaults.standard.bool(forKey: Self.preferredKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.preferredKey)
            objectWillChange.send()
        }
    }

    var isAvailable: Bool { binaryPath != nil }

    /// Preference alone — callers refresh/resolve before running; do not gate UI routing on discovery.
    var wantsPreferredPath: Bool { isPreferred }

    /// Ready to run CTL for a free app (preference + binary present).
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
            let ver = (try? ExternalProcess.run(
                executable: path,
                arguments: ["version"],
                requireExists: false
            ))?.stdout
                .trimmingCharacters(in: .whitespacesAndNewlines)
            await MainActor.run {
                self?.versionText = (ver?.isEmpty == false) ? ver : nil
            }
        }
    }

    /// Refresh discovery; throws `notInstalled` if the CLI still cannot be found.
    @discardableResult
    func requireBinary() throws -> String {
        if let existing = binaryPath ?? Self.resolveBinaryPath() {
            binaryPath = existing
            return existing
        }
        refresh()
        guard let path = binaryPath else {
            throw AppStoreCtlError.notInstalled
        }
        return path
    }

    // MARK: - Paths

    /// Rootless + rootful locations used by palera1n / Dopamine / Liter8 packages.
    static let candidatePaths: [String] = [
        "/var/jb/usr/bin/appstorectl",
        "/var/jb/bin/appstorectl",
        "/var/jb/usr/local/bin/appstorectl",
        "/usr/bin/appstorectl",
        "/usr/local/bin/appstorectl",
        "/var/bin/appstorectl",
        "/opt/bin/appstorectl",
        "/jb/usr/bin/appstorectl",
        "/var/LIY/usr/bin/appstorectl"
    ]

    private static let shellCandidates: [String] = [
        "/var/jb/bin/sh",
        "/var/jb/usr/bin/sh",
        "/var/jb/bin/bash",
        "/var/jb/usr/bin/bash",
        "/bin/sh",
        "/bin/bash"
    ]

    static func resolveBinaryPath() -> String? {
        let fm = FileManager.default

        for path in candidatePaths {
            if isUsableBinary(at: path) { return path }
        }

        // Dopamine / rootless: scan .jbroot-* containers the sandbox can list.
        if let names = try? fm.contentsOfDirectory(atPath: "/var/containers/Bundle/Application") {
            for name in names where name.contains("jbroot") {
                let base = "/var/containers/Bundle/Application/\(name)"
                for suffix in ["/usr/bin/appstorectl", "/bin/appstorectl", "/usr/local/bin/appstorectl"] {
                    let path = base + suffix
                    if isUsableBinary(at: path) { return path }
                }
            }
        }

        // Probe candidates via posix_spawn even when FileManager hides them.
        for path in candidatePaths {
            if probeBinary(at: path) { return path }
        }

        // Shell `command -v` / locate without requiring FileManager to see /bin/sh.
        for shell in shellCandidates {
            if let found = lookupViaShell(shell) { return found }
        }

        return nil
    }

    private static func isUsableBinary(at path: String) -> Bool {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: path) || fm.fileExists(atPath: path) {
            return true
        }
        // access(2) sometimes sees jailbreak paths FileManager denies.
        if access(path, X_OK) == 0 || access(path, F_OK) == 0 {
            return true
        }
        return false
    }

    private static func probeBinary(at path: String) -> Bool {
        guard let result = try? ExternalProcess.run(
            executable: path,
            arguments: ["version"],
            requireExists: false
        ) else { return false }
        // Any spawn that produced output or exit 0 means the binary is reachable.
        if result.status == 0 { return true }
        let out = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return !out.isEmpty
    }

    private static func lookupViaShell(_ shell: String) -> String? {
        let scripts = [
            "command -v appstorectl",
            "type -P appstorectl 2>/dev/null",
            "ls /var/jb/usr/bin/appstorectl /var/jb/bin/appstorectl /usr/bin/appstorectl 2>/dev/null | head -1"
        ]
        for script in scripts {
            guard let result = try? ExternalProcess.run(
                executable: shell,
                arguments: ["-lc", script],
                requireExists: false
            ), result.status == 0 else { continue }
            let trimmed = result.stdout
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isNewline)
                .map(String.init)
                .first { !$0.isEmpty }
            guard let trimmed, !trimmed.isEmpty else { continue }
            if isUsableBinary(at: trimmed) || probeBinary(at: trimmed) {
                return trimmed
            }
            // Shell found it; trust the path even if FileManager cannot see it.
            return trimmed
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
        let binary = try requireBinary()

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

        let env = Self.jailbreakProcessEnvironment()
        let result = try await Task.detached(priority: .userInitiated) {
            try ExternalProcess.run(
                executable: binary,
                arguments: args,
                environment: env,
                requireExists: false,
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
        let binary = try requireBinary()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let outputURL = outputDirectory.appendingPathComponent("\(bundleID)_appstorectl-decrypted.ipa")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        let args = ["export", bundleID, "-o", outputURL.path]
        isBusy = true
        defer { isBusy = false }
        let env = Self.jailbreakProcessEnvironment()
        let result = try await Task.detached(priority: .userInitiated) {
            try ExternalProcess.run(
                executable: binary,
                arguments: args,
                environment: env,
                requireExists: false,
                onLine: onLine
            )
        }.value
        guard result.status == 0, FileManager.default.fileExists(atPath: outputURL.path) else {
            throw AppStoreCtlError.commandFailed(result.stderr.isEmpty ? result.stdout : result.stderr)
        }
        return outputURL
    }

    /// Ensure PATH includes rootless bin dirs so appstorectl helpers resolve.
    private static func jailbreakProcessEnvironment() -> [String: String] {
        var pathParts = [
            "/var/jb/usr/bin",
            "/var/jb/bin",
            "/var/jb/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        if let existing = ProcessInfo.processInfo.environment["PATH"], !existing.isEmpty {
            pathParts.append(existing)
        }
        return ["PATH": pathParts.joined(separator: ":")]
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
