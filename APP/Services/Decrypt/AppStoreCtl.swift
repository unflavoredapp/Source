import Darwin
import Foundation
import UIKit

/// Bridge to the on-device [appstorectl](https://github.com/appknox/appstorectl) CLI.
/// Available only on jailbroken devices where the package is installed
/// (`apt install` the release `.deb`). Uses Apple's own purchase pipeline to
/// install a free App Store app, then exports a decrypted IPA.
///
/// Invocation mirrors a NewTerm / SSH session: login shell + rootless PATH/HOME/TMPDIR,
/// write IPA under `/var/jb/tmp/appstorectl-exports/`, then copy into the app container.
@MainActor
final class AppStoreCtl: ObservableObject {
    static let shared = AppStoreCtl()

    static let preferredKey = "APP.appStoreCtlPreferred"
    static let projectURL = URL(string: "https://github.com/appknox/appstorectl")!

    /// Default export dir used by the CLI itself (see appstorectl README).
    static let jbExportDirectory = "/var/jb/tmp/appstorectl-exports"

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
        guard binaryPath != nil else { return }
        Task.detached(priority: .utility) { [weak self] in
            let ver = (try? Self.runCLI(arguments: ["version"]))?.stdout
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

        // Probe via login shell `command -v` — same resolution NewTerm uses.
        if let found = lookupViaShell() { return found }

        // Last resort: spawn probe without FileManager visibility.
        for path in candidatePaths {
            if probeBinary(at: path) { return path }
        }

        return nil
    }

    private static func isUsableBinary(at path: String) -> Bool {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: path) || fm.fileExists(atPath: path) {
            return true
        }
        if access(path, X_OK) == 0 || access(path, F_OK) == 0 {
            return true
        }
        return false
    }

    private static func probeBinary(at path: String) -> Bool {
        guard let result = try? ExternalProcess.run(
            executable: path,
            arguments: ["version"],
            environment: jailbreakProcessEnvironment(),
            requireExists: false
        ) else { return false }
        if result.status == 0 { return true }
        let out = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return !out.isEmpty
    }

    private static func lookupViaShell() -> String? {
        let scripts = [
            "command -v appstorectl",
            "type -P appstorectl 2>/dev/null",
            "ls /var/jb/usr/bin/appstorectl /var/jb/bin/appstorectl /usr/bin/appstorectl 2>/dev/null | head -1"
        ]
        for script in scripts {
            guard let result = try? ExternalProcess.runLoginShell(
                script,
                environment: jailbreakProcessEnvironment()
            ), result.status == 0 else { continue }
            let trimmed = result.stdout
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isNewline)
                .map(String.init)
                .first { !$0.isEmpty }
            guard let trimmed, !trimmed.isEmpty else { continue }
            return trimmed
        }
        return nil
    }

    // MARK: - Install + export

    struct InstallRequest {
        let bundleID: String
        let adamID: Int?
        /// External version id for `appstorectl install --evid` (older / pinned builds).
        let evid: String?
        let displayName: String
        let outputDirectory: URL

        init(
            bundleID: String,
            adamID: Int?,
            evid: String? = nil,
            displayName: String,
            outputDirectory: URL
        ) {
            self.bundleID = bundleID
            self.adamID = adamID
            self.evid = evid
            self.displayName = displayName
            self.outputDirectory = outputDirectory
        }
    }

    /// Purchases (free), installs, decrypts, and exports an IPA via appstorectl.
    /// Streams CLI lines through `onLine`. Returns the written IPA URL inside the app container.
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
        let finalURL = request.outputDirectory
            .appendingPathComponent("\(safeName)_appstorectl-decrypted.ipa")
        if FileManager.default.fileExists(atPath: finalURL.path) {
            try? FileManager.default.removeItem(at: finalURL)
        }

        // Write under /var/jb/tmp first — same default the CLI uses in terminal.
        // App-container -o paths often fail when the tool runs outside the sandbox.
        let jbOut = Self.prepareJBExportPath(named: "\(safeName)_appstorectl-decrypted.ipa")

        var args = ["install", request.bundleID, "-o", jbOut, "--accept"]
        if let adam = request.adamID, adam > 0 {
            args += ["--adam", String(adam)]
        }
        if let evid = request.evid?.trimmingCharacters(in: .whitespacesAndNewlines), !evid.isEmpty {
            args += ["--evid", evid]
        }

        isBusy = true
        lastError = nil
        defer { isBusy = false }

        let pretty = "appstorectl \(args.joined(separator: " "))"
        onLine("$ \(pretty)")
        onLine("binary  \(binary)")
        onLine("via     login shell + persona spawn (terminal parity)")
        onLine("host    \(EnvironmentDetector.shared.environmentDescription)")

        let result: ExternalProcess.Result
        do {
            result = try await Task.detached(priority: .userInitiated) {
                try Self.runCLI(arguments: args, binaryHint: binary, onLine: onLine)
            }.value
        } catch let spawn as ExternalProcess.Failure where spawn.isPermissionDenied {
            onLine("hint   Sandbox blocked spawning appstorectl (EPERM).")
            onLine("run    \(pretty)")
            onLine("tip    Paste that command in NewTerm, or reinstall this app via TrollStore.")
            lastError = spawn.localizedDescription
            throw AppStoreCtlError.spawnBlocked(command: pretty, detail: spawn.localizedDescription)
        } catch {
            lastError = error.localizedDescription
            throw error
        }

        if result.status != 0 {
            let detail = [result.stderr, result.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? "exit \(result.status)"
            lastError = detail
            throw AppStoreCtlError.commandFailed(detail)
        }

        let written = Self.resolveWrittenIPA(
            preferred: jbOut,
            stdout: result.stdout,
            stderr: result.stderr
        )
        guard let written else {
            throw AppStoreCtlError.outputMissing
        }

        try Self.copyIntoAppContainer(from: written, to: finalURL, onLine: onLine)
        return finalURL
    }

    /// Export + decrypt an already-installed app (no purchase).
    func exportInstalled(
        bundleID: String,
        outputDirectory: URL,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        let binary = try requireBinary()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let finalURL = outputDirectory.appendingPathComponent("\(bundleID)_appstorectl-decrypted.ipa")
        if FileManager.default.fileExists(atPath: finalURL.path) {
            try? FileManager.default.removeItem(at: finalURL)
        }
        let jbOut = Self.prepareJBExportPath(named: "\(bundleID)_appstorectl-decrypted.ipa")
        let args = ["export", bundleID, "-o", jbOut]
        isBusy = true
        defer { isBusy = false }

        onLine("$ appstorectl \(args.joined(separator: " "))")
        onLine("binary  \(binary)")
        onLine("via     login shell (terminal parity)")

        let result = try await Task.detached(priority: .userInitiated) {
            try Self.runCLI(arguments: args, binaryHint: binary, onLine: onLine)
        }.value
        guard result.status == 0 else {
            throw AppStoreCtlError.commandFailed(result.stderr.isEmpty ? result.stdout : result.stderr)
        }
        let written = Self.resolveWrittenIPA(
            preferred: jbOut,
            stdout: result.stdout,
            stderr: result.stderr
        )
        guard let written else {
            throw AppStoreCtlError.outputMissing
        }
        try Self.copyIntoAppContainer(from: written, to: finalURL, onLine: onLine)
        return finalURL
    }

    // MARK: - Terminal-parity invocation

    /// Run `appstorectl <args>` the way a terminal session would.
    /// Strategy order: login shell with PATH → absolute binary → `sudo` login shell.
    @discardableResult
    nonisolated static func runCLI(
        arguments: [String],
        binaryHint: String? = nil,
        onLine: (@Sendable (String) -> Void)? = nil
    ) throws -> ExternalProcess.Result {
        let env = jailbreakProcessEnvironment()
        let cwd = "/var/jb/tmp"
        // Caller passes binaryHint from MainActor discovery; avoid hopping isolation here.
        let binary = (binaryHint?.isEmpty == false) ? binaryHint! : "appstorectl"
        let argv = arguments.map(shellEscape).joined(separator: " ")
        let directCmd = "\(shellEscape(binary)) \(argv)"
        let pathCmd = "appstorectl \(argv)"

        /// Return a result unless it looks like the binary was missing (try next strategy).
        func accept(_ result: ExternalProcess.Result?) -> ExternalProcess.Result? {
            guard let result else { return nil }
            if looksLikeNotFound(result) { return nil }
            return result
        }

        // 1) Login shell with PATH — matches NewTerm / SSH `appstorectl …`.
        if let result = accept(try? ExternalProcess.runLoginShell(
            pathCmd, environment: env, currentDirectory: cwd, onLine: onLine
        )) {
            return result
        }

        // 2) Absolute path through login shell (PATH may not include the binary).
        if binary.contains("/"),
           let result = accept(try? ExternalProcess.runLoginShell(
            directCmd, environment: env, currentDirectory: cwd, onLine: onLine
           )) {
            return result
        }

        // 3) Direct posix_spawn of the binary (TrollStore / no-container parents).
        if binary.contains("/"),
           let result = accept(try? ExternalProcess.run(
            executable: binary,
            arguments: arguments,
            environment: env,
            currentDirectory: cwd,
            requireExists: false,
            onLine: onLine
           )) {
            return result
        }

        // 4) sudo — many terminal sessions run as root; CLI drops to mobile for prefs.
        if let result = accept(try? ExternalProcess.runLoginShell(
            "sudo -n \(pathCmd)", environment: env, currentDirectory: cwd, onLine: onLine
        )) {
            return result
        }

        // Final attempt — surface the login-shell PATH error to the UI.
        return try ExternalProcess.runLoginShell(
            pathCmd, environment: env, currentDirectory: cwd, onLine: onLine
        )
    }

    private nonisolated static func looksLikeNotFound(_ result: ExternalProcess.Result) -> Bool {
        if result.status == 127 { return true }
        let text = (result.stderr + "\n" + result.stdout).lowercased()
        return text.contains("command not found")
            || text.contains("no such file")
            || text.contains("not found")
    }

    /// Ensure PATH / HOME / TMPDIR match a rootless terminal session, not the app container.
    nonisolated static func jailbreakProcessEnvironment() -> [String: String] {
        var pathParts = [
            "/var/jb/usr/bin",
            "/var/jb/bin",
            "/var/jb/usr/sbin",
            "/var/jb/sbin",
            "/var/jb/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        if let existing = ProcessInfo.processInfo.environment["PATH"], !existing.isEmpty {
            pathParts.append(existing)
        }
        var env: [String: String] = [
            "PATH": pathParts.joined(separator: ":"),
            "HOME": "/var/mobile",
            "TMPDIR": "/var/jb/tmp",
            "TMP": "/var/jb/tmp",
            "TEMP": "/var/jb/tmp",
            "USER": "mobile",
            "LOGNAME": "mobile",
            // Avoid inheriting container-only dyld / sandbox hints that break jb tools.
            "CFFIXED_USER_HOME": "/var/mobile"
        ]
        // Preserve locale so CLI UTF-8 lines parse cleanly.
        if let lang = ProcessInfo.processInfo.environment["LANG"] {
            env["LANG"] = lang
        } else {
            env["LANG"] = "en_US.UTF-8"
        }
        return env
    }

    private nonisolated static func shellEscape(_ value: String) -> String {
        if value.isEmpty { return "''" }
        if value.allSatisfy({ $0.isLetter || $0.isNumber || "/._-:@+".contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private nonisolated static func prepareJBExportPath(named fileName: String) -> String {
        let fm = FileManager.default
        let dir = jbExportDirectory
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // Fallback if /var/jb/tmp is not creatable from the app — still ask the CLI for it;
        // root/shell may succeed where FileManager fails.
        let path = (dir as NSString).appendingPathComponent(fileName)
        try? fm.removeItem(atPath: path)
        return path
    }

    private nonisolated static func resolveWrittenIPA(
        preferred: String,
        stdout: String,
        stderr: String
    ) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: preferred) { return preferred }
        if let written = parseWrotePath(from: stdout + "\n" + stderr),
           fm.fileExists(atPath: written) {
            return written
        }
        // access(2) may see jb paths FileManager cannot.
        if access(preferred, F_OK) == 0 { return preferred }
        return nil
    }

    private nonisolated static func copyIntoAppContainer(
        from sourcePath: String,
        to destination: URL,
        onLine: (@Sendable (String) -> Void)?
    ) throws {
        let fm = FileManager.default
        if sourcePath == destination.path {
            onLine?("output  \(destination.path)")
            return
        }
        try? fm.removeItem(at: destination)
        do {
            try fm.copyItem(at: URL(fileURLWithPath: sourcePath), to: destination)
            onLine?("copied  \(sourcePath) → \(destination.lastPathComponent)")
            return
        } catch {
            // Root-owned file under /var/jb/tmp: copy via shell (cat/cp) into a staging path
            // the app can then move — or read via shell into Documents.
            let destEsc = shellEscape(destination.path)
            let srcEsc = shellEscape(sourcePath)
            let copyCmd = "cp -f \(srcEsc) \(destEsc) && chmod 644 \(destEsc)"
            let result = try ExternalProcess.runLoginShell(
                copyCmd,
                environment: jailbreakProcessEnvironment()
            )
            if result.status == 0, fm.fileExists(atPath: destination.path) {
                onLine?("copied  \(sourcePath) → \(destination.lastPathComponent) (shell)")
                return
            }
            throw AppStoreCtlError.commandFailed(
                "Could not copy IPA into app container: \(error.localizedDescription)"
            )
        }
    }

    private nonisolated static func parseWrotePath(from text: String) -> String? {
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
    /// Host app cannot posix_spawn jailbreak tools — same command works in NewTerm.
    case spawnBlocked(command: String, detail: String)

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
        case .spawnBlocked(let command, let detail):
            return "appstorectl_err_spawn".localized
                + "\n" + detail
                + "\n\n" + "appstorectl_err_spawn_run".localized
                + "\n" + command
        }
    }
}
