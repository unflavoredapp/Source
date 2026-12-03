import Darwin
import Foundation
import UIKit

/// Bridge to the on-device [appstorectl](https://github.com/appknox/appstorectl) CLI.
/// Jailbreak / Dopamine / TrollStore hosts only — needs `/var/jb` tools and (on Dopamine)
/// persona-mgmt entitlements from a TrollStore/ldid install. Not for plain App Store /
/// sideload installs. Uses Apple's purchase pipeline to install a free App Store app,
/// then exports a decrypted IPA.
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

    /// Prefer / spawn AppStoreCTL only on jailbreak (incl. Dopamine) or TrollStore hosts.
    static var isSupportedHost: Bool {
        let env = EnvironmentDetector.shared
        return env.isJailbroken || env.isTrollStore
    }

    @Published private(set) var binaryPath: String?
    @Published private(set) var versionText: String?
    @Published private(set) var isBusy = false
    @Published var lastError: String?

    /// When true on a supported host, free-app pull/decrypt must use AppStoreCTL.
    /// Always reads false off jailbreak/TrollStore so sideload/App Store builds never Prefer CTL.
    var isPreferred: Bool {
        get {
            guard Self.isSupportedHost else { return false }
            return UserDefaults.standard.bool(forKey: Self.preferredKey)
        }
        set {
            let enabled = newValue && Self.isSupportedHost
            UserDefaults.standard.set(enabled, forKey: Self.preferredKey)
            objectWillChange.send()
        }
    }

    var isAvailable: Bool { Self.isSupportedHost && binaryPath != nil }

    /// Preference alone — callers refresh/resolve before running; do not gate UI routing on discovery.
    var wantsPreferredPath: Bool { isPreferred }

    /// Ready to run CTL for a free app (supported host + preference + binary present).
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
    /// - Parameter onSpawnBlocked: Invoked when the host cannot posix_spawn jailbreak tools
    ///   (sandbox EPERM). Callers should surface the NewTerm command (Copy button) while we
    ///   wait for / import an export written outside the app.
    func installAndExport(
        _ request: InstallRequest,
        onLine: @escaping @Sendable (String) -> Void,
        onSpawnBlocked: (@Sendable (String) -> Void)? = nil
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
        // Do not delete an existing export yet — sandboxed Dopamine hosts may need to
        // import a NewTerm IPA already sitting there when spawn fails (EPERM).
        let jbOut = Self.prepareJBExportPath(named: "\(safeName)_appstorectl-decrypted.ipa", clearExisting: false)

        var evid = request.evid?.trimmingCharacters(in: .whitespacesAndNewlines)
        if evid?.isEmpty == true { evid = nil }

        var args = ["install", request.bundleID, "-o", jbOut, "--accept"]
        if let adam = request.adamID, adam > 0 {
            args += ["--adam", String(adam)]
        }
        if let evid {
            args += ["--evid", evid]
        }

        isBusy = true
        lastError = nil
        defer { isBusy = false }

        let pretty = "appstorectl \(args.joined(separator: " "))"
        onLine("$ \(pretty)")
        onLine("binary  \(binary)")
        onLine("via     background worker · login shell + dopamine jb exec")
        onLine("host    \(EnvironmentDetector.shared.environmentDescription)")

        // (8) Deps + spawn preflight. Dopamine checkin runs inside ExternalProcess
        // so /var/jb tools can posix_spawn from a sandboxed host (terminal parity).
        do {
            try await Task.detached(priority: .userInitiated) {
                try Self.runPreflight(
                    binaryHint: binary,
                    spawnFailCommand: pretty,
                    onLine: onLine
                )
            }.value
        } catch let blocked as AppStoreCtlError where blocked.terminalCommand != nil {
            // Last resort: import an IPA NewTerm already wrote — do not sit in a wait loop.
            onSpawnBlocked?(blocked.terminalCommand ?? pretty)
            if let imported = try? Self.importExistingExportIfPresent(
                bundleID: request.bundleID,
                preferredJBPath: jbOut,
                destination: finalURL,
                onLine: onLine
            ) {
                return imported
            }
            throw blocked
        }

        // Spawn works — clear the deterministic -o path so CTL can rewrite it.
        try? FileManager.default.removeItem(atPath: jbOut)

        // (3) Device App Store account / storefront vs in-app session.
        await Task.detached(priority: .utility) {
            Self.logDeviceStoreContext(binaryHint: binary, onLine: onLine)
        }.value

        // (7) When no evid pinned, surface CTL's current catalog build id.
        if evid == nil {
            await Task.detached(priority: .utility) {
                Self.logCatalogVersions(bundleID: request.bundleID, binaryHint: binary, onLine: onLine)
            }.value
        }

        onLine("gate   Authorize Face ID / password if prompted — or run: authpref free never")

        // (9) Already on device → export path (same as terminal `export`).
        let alreadyOnDevice = AppInstallationManager.shared.isAppInstalled(
            bundleIdentifier: request.bundleID
        )
        if alreadyOnDevice {
            onLine("note   \(request.bundleID) already installed — trying export first")
            do {
                return try await exportInstalled(
                    bundleID: request.bundleID,
                    outputDirectory: request.outputDirectory,
                    onLine: onLine,
                    skipBusyFlag: true
                )
            } catch {
                onLine("warn   export-installed failed; falling through to install — \(error.localizedDescription)")
            }
        }

        let result: ExternalProcess.Result
        do {
            result = try await Task.detached(priority: .userInitiated) {
                try Self.runCLI(arguments: args, binaryHint: binary, onLine: onLine)
            }.value
        } catch let spawn as ExternalProcess.Failure where spawn.isPermissionDenied {
            onLine("hint   Sandbox blocked spawning appstorectl (EPERM) after dopamine checkin.")
            onLine("run    \(pretty)")
            onLine("tip    \(Self.spawnBlockedTip())")
            lastError = spawn.localizedDescription
            onSpawnBlocked?(pretty)
            if let imported = try? Self.importExistingExportIfPresent(
                bundleID: request.bundleID,
                preferredJBPath: jbOut,
                destination: finalURL,
                onLine: onLine
            ) {
                return imported
            }
            throw AppStoreCtlError.spawnBlocked(command: pretty, detail: spawn.localizedDescription)
        } catch {
            lastError = error.localizedDescription
            throw error
        }

        let combined = result.stdout + "\n" + result.stderr
        Self.emitGateHints(from: combined, onLine: onLine)

        if result.status != 0 {
            let detail = [result.stderr, result.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? "exit \(result.status)"

            // (6) Paid rejection from CLI.
            if Self.looksLikePaid(detail) {
                lastError = detail
                throw AppStoreCtlError.paidApp
            }

            // (9) Install said already owned/installed → export.
            if Self.looksLikeAlreadyInstalled(detail)
                || AppInstallationManager.shared.isAppInstalled(bundleIdentifier: request.bundleID) {
                onLine("note   install reported existing app — retrying export")
                do {
                    return try await exportInstalled(
                        bundleID: request.bundleID,
                        outputDirectory: request.outputDirectory,
                        onLine: onLine,
                        skipBusyFlag: true
                    )
                } catch {
                    onLine("warn   export after install-fail also failed")
                }
            }

            // (4) Dump/launch failed after install — open target, then export.
            if Self.looksLikeLaunchOrDecryptFailure(detail) {
                onLine("note   decrypt/launch failed — opening app then exporting")
                await Task.detached(priority: .userInitiated) {
                    Self.openTargetApp(bundleID: request.bundleID, onLine: onLine)
                }.value
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                do {
                    return try await exportInstalled(
                        bundleID: request.bundleID,
                        outputDirectory: request.outputDirectory,
                        onLine: onLine,
                        skipBusyFlag: true
                    )
                } catch {
                    onLine("warn   export after launch-assist failed — \(error.localizedDescription)")
                }
            }

            lastError = detail
            throw AppStoreCtlError.commandFailed(Self.augmentFailureDetail(detail))
        }

        if let written = Self.resolveWrittenIPA(
            preferred: jbOut,
            stdout: result.stdout,
            stderr: result.stderr
        ) {
            try Self.copyIntoAppContainer(from: written, to: finalURL, onLine: onLine)
            return finalURL
        }

        // Install succeeded but IPA missing — often decrypt helper didn't write; try export.
        onLine("note   install finished without IPA path — trying export")
        await Task.detached(priority: .userInitiated) {
            Self.openTargetApp(bundleID: request.bundleID, onLine: onLine)
        }.value
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return try await exportInstalled(
            bundleID: request.bundleID,
            outputDirectory: request.outputDirectory,
            onLine: onLine,
            skipBusyFlag: true
        )
    }

    /// Export + decrypt an already-installed app (no purchase).
    func exportInstalled(
        bundleID: String,
        outputDirectory: URL,
        onLine: @escaping @Sendable (String) -> Void,
        skipBusyFlag: Bool = false
    ) async throws -> URL {
        let binary = try requireBinary()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let finalURL = outputDirectory.appendingPathComponent("\(bundleID)_appstorectl-decrypted.ipa")
        if FileManager.default.fileExists(atPath: finalURL.path) {
            try? FileManager.default.removeItem(at: finalURL)
        }
        let jbOut = Self.prepareJBExportPath(named: "\(bundleID)_appstorectl-decrypted.ipa")
        let args = ["export", bundleID, "-o", jbOut]
        if !skipBusyFlag {
            isBusy = true
        }
        defer { if !skipBusyFlag { isBusy = false } }

        onLine("$ appstorectl \(args.joined(separator: " "))")
        onLine("binary  \(binary)")
        onLine("via     login shell + persona spawn (terminal parity)")

        let result: ExternalProcess.Result
        do {
            result = try await Task.detached(priority: .userInitiated) {
                try Self.runCLI(arguments: args, binaryHint: binary, onLine: onLine)
            }.value
        } catch let spawn as ExternalProcess.Failure where spawn.isPermissionDenied {
            let pretty = "appstorectl \(args.joined(separator: " "))"
            onLine("run    \(pretty)")
            throw AppStoreCtlError.spawnBlocked(command: pretty, detail: spawn.localizedDescription)
        }

        let combined = result.stdout + "\n" + result.stderr
        Self.emitGateHints(from: combined, onLine: onLine)

        if result.status != 0 {
            let detail = result.stderr.isEmpty ? result.stdout : result.stderr
            if Self.looksLikeLaunchOrDecryptFailure(detail) {
                onLine("note   export decrypt failed — opening app and retrying once")
                await Task.detached(priority: .userInitiated) {
                    Self.openTargetApp(bundleID: bundleID, onLine: onLine)
                }.value
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                let retry = try await Task.detached(priority: .userInitiated) {
                    try Self.runCLI(arguments: args, binaryHint: binary, onLine: onLine)
                }.value
                if retry.status == 0,
                   let written = Self.resolveWrittenIPA(
                    preferred: jbOut, stdout: retry.stdout, stderr: retry.stderr
                   ) {
                    try Self.copyIntoAppContainer(from: written, to: finalURL, onLine: onLine)
                    return finalURL
                }
            }
            throw AppStoreCtlError.commandFailed(Self.augmentFailureDetail(detail))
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

    // MARK: - Preflight / recovery helpers

    /// (8) zip + decrypt helper + tmp + spawn smoke test.
    /// - Parameter spawnFailCommand: NewTerm command to copy when spawn is blocked (full install line).
    nonisolated private static func runPreflight(
        binaryHint: String,
        spawnFailCommand: String? = nil,
        onLine: @escaping @Sendable (String) -> Void
    ) throws {
        onLine("▸ PREFLIGHT")
        let env = jailbreakProcessEnvironment()

        // Dopamine 3.x / iOS 26: checkin + trust-cache the CLI (and its shell) before smoke.
        // Without TRUST_FILE, posix_spawn of ad-hoc /var/jb binaries returns EPERM even when
        // sandbox extensions are present — NewTerm avoids this via systemhook's spawn hook.
        _ = ExternalProcess.prepareJailbreakSpawn(executable: binaryHint)
        if let elevate = ExternalProcess.dopamineElevateNote {
            onLine("priv   \(elevate)")
        }
        if let note = ExternalProcess.dopamineCheckinNote {
            onLine("jb     \(note)")
        }
        if let trust = ExternalProcess.dopamineTrustNote {
            onLine("trust  \(trust)")
        }

        // Spawn smoke — same failure mode as install EPERM, caught early.
        do {
            let smoke = try ExternalProcess.runLoginShell(
                "command -v appstorectl && appstorectl version",
                environment: env,
                currentDirectory: "/var/jb/tmp"
            )
            if smoke.status != 0, looksLikeNotFound(smoke) {
                throw AppStoreCtlError.notInstalled
            }
            let ver = smoke.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !ver.isEmpty {
                let first = ver.split(whereSeparator: \.isNewline).first.map(String.init) ?? ver
                onLine("cli    \(first)")
            }
        } catch let spawn as ExternalProcess.Failure where spawn.isPermissionDenied {
            if let note = ExternalProcess.dopamineCheckinNote {
                onLine("jb     \(note)")
            }
            if let trust = ExternalProcess.dopamineTrustNote {
                onLine("trust  \(trust)")
            }
            onLine("hint   spawn smoke failed (EPERM) — Dopamine jbserver did not grant exec/trust for /var/jb tools")
            onLine("tip    \(Self.spawnBlockedTip())")
            let cmd = (spawnFailCommand?.isEmpty == false)
                ? spawnFailCommand!
                : "appstorectl install <bundleId> --accept"
            throw AppStoreCtlError.spawnBlocked(command: cmd, detail: spawn.localizedDescription)
        }
        if let note = ExternalProcess.dopamineCheckinNote {
            onLine("jb     \(note)")
        }
        if let trust = ExternalProcess.dopamineTrustNote {
            onLine("trust  \(trust)")
        }

        // zip
        let zipProbe = try? ExternalProcess.runLoginShell(
            "command -v zip", environment: env, currentDirectory: "/var/jb/tmp"
        )
        let zipOK = (zipProbe?.status == 0)
            && !(zipProbe?.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if zipOK {
            onLine("zip    \(zipProbe!.stdout.trimmingCharacters(in: .whitespacesAndNewlines))")
        } else {
            onLine("hint   zip missing — apt install zip")
            throw AppStoreCtlError.missingDependency("zip")
        }

        // appstorectl-decrypt helper (separate binary)
        let decryptCandidates = [
            "/var/jb/usr/bin/appstorectl-decrypt",
            "/var/jb/bin/appstorectl-decrypt",
            "/usr/bin/appstorectl-decrypt"
        ]
        var decryptFound = decryptCandidates.first {
            FileManager.default.fileExists(atPath: $0) || access($0, X_OK) == 0
        }
        if decryptFound == nil {
            let probe = try? ExternalProcess.runLoginShell(
                "command -v appstorectl-decrypt", environment: env
            )
            let path = probe?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if probe?.status == 0, !path.isEmpty {
                decryptFound = path
            }
        }
        if let decryptFound {
            onLine("helper \(decryptFound)")
        } else {
            onLine("hint   appstorectl-decrypt missing — reinstall the appstorectl .deb")
            throw AppStoreCtlError.missingDependency("appstorectl-decrypt")
        }

        // /var/jb/tmp space (best-effort)
        try? FileManager.default.createDirectory(
            atPath: "/var/jb/tmp", withIntermediateDirectories: true
        )
        if let vals = try? URL(fileURLWithPath: "/var/jb/tmp")
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let free = vals.volumeAvailableCapacityForImportantUsage {
            onLine(String(format: "tmp    %lld MB free under /var/jb/tmp", free / (1024 * 1024)))
            if free < 200 * 1024 * 1024 {
                onLine("hint   low free space under /var/jb/tmp — export may fail")
            }
        } else {
            onLine("tmp    /var/jb/tmp (capacity unknown)")
        }

        _ = binaryHint
    }

    /// (3) Log device storefront / accounts next to in-app Apple ID.
    nonisolated private static func logDeviceStoreContext(
        binaryHint: String,
        onLine: @escaping @Sendable (String) -> Void
    ) {
        if let sf = try? runCLI(arguments: ["storefront"], binaryHint: binaryHint),
           sf.status == 0 {
            let line = sf.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isNewline).first.map(String.init) ?? sf.stdout
            if !line.isEmpty { onLine("store  \(line)") }
        }
        if let ac = try? runCLI(arguments: ["accounts"], binaryHint: binaryHint),
           ac.status == 0 {
            for raw in ac.stdout.split(whereSeparator: \.isNewline).prefix(4) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if !line.isEmpty { onLine("acct   \(line)") }
            }
        }
    }

    /// MainActor helper so callers can pass the in-app email into logs.
    @MainActor
    func logInAppAccount(onLine: @escaping @Sendable (String) -> Void) {
        if let email = AppStore.this.selectedAccount?.email, !email.isEmpty {
            onLine("appid  \(email) (in-app session — CTL uses device App Store login)")
        } else {
            onLine("appid  (none signed in in-app — CTL still uses device App Store)")
        }
    }

    /// (7) Surface current catalog build when caller did not pin --evid.
    nonisolated private static func logCatalogVersions(
        bundleID: String,
        binaryHint: String,
        onLine: @escaping @Sendable (String) -> Void
    ) {
        guard let result = try? runCLI(
            arguments: ["versions", bundleID], binaryHint: binaryHint
        ), result.status == 0 else { return }
        let lines = result.stdout
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for line in lines.prefix(6) {
            onLine("ver    \(line)")
        }
        if lines.count > 6 {
            onLine("ver    … \(lines.count - 6) more — pick a version in Search to pass --evid")
        }
    }

    /// (4) Best-effort launch so FairPlay pages map for dump.
    nonisolated private static func openTargetApp(
        bundleID: String,
        onLine: @escaping @Sendable (String) -> Void
    ) {
        let env = jailbreakProcessEnvironment()
        let escaped = shellEscape(bundleID)
        let scripts = [
            "uiopen \(escaped)",
            "open \(escaped)",
            "sblaunch \(escaped)",
            "launchctl kickstart -k system/\(escaped) 2>/dev/null || true"
        ]
        for script in scripts {
            if let result = try? ExternalProcess.runLoginShell(script, environment: env),
               result.status == 0 {
                onLine("open   \(script)")
                return
            }
        }
        // LaunchServices private API (works on many JB / TrollStore hosts).
        let opened: Bool = {
            guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
                  let workspace = workspaceClass.value(forKey: "defaultWorkspace") as? NSObject
            else { return false }
            let sel = Selector(("openApplicationWithBundleID:"))
            guard workspace.responds(to: sel) else { return false }
            _ = workspace.perform(sel, with: bundleID)
            return true
        }()
        onLine(opened ? "open   LSApplicationWorkspace \(bundleID)" : "open   (no uiopen/LS launch available)")
    }

    /// (2) Surface authorization / dialog hints from CTL output.
    nonisolated private static func emitGateHints(
        from text: String,
        onLine: @escaping @Sendable (String) -> Void
    ) {
        let low = text.lowercased()
        if low.contains("dialogid") || low.contains("dialog id") {
            onLine("hint   Store dialog — authorize on SpringBoard, or authpref free never")
        }
        if low.contains("face id") || low.contains("touch id") || low.contains("biometric") {
            onLine("hint   Biometric purchase gate — Settings › Face ID › iTunes & App Store off, or authpref free never")
        }
        if low.contains("password") && (low.contains("required") || low.contains("ask") || low.contains("gate")) {
            onLine("hint   Password gate — authpref free never")
        }
        if low.contains("ask to buy") || low.contains("asktobuy") {
            onLine("hint   Ask to Buy — approve on the family organizer device")
        }
        if low.contains("verification") || low.contains("two-factor") || low.contains("2fa") {
            onLine("hint   First-login verification — complete 2FA for the device App Store account")
        }
    }

    nonisolated private static func looksLikeAlreadyInstalled(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("already installed")
            || low.contains("already in this account")
            || low.contains("already owned")
            || (low.contains("redownload") && low.contains("installed"))
    }

    nonisolated private static func looksLikeLaunchOrDecryptFailure(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("did not launch")
            || low.contains("sbs launch")
            || low.contains("launch failed")
            || low.contains("decryption failed")
            || low.contains("cryptid 1")
            || low.contains("still encrypted")
            || low.contains("target.failed")
            || low.contains("launch.sbs_failed")
    }

    nonisolated private static func looksLikePaid(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("paid app")
            || low.contains("not free")
            || low.contains("price > 0")
            || (low.contains("usd") && low.contains("reject"))
    }

    nonisolated private static func augmentFailureDetail(_ detail: String) -> String {
        var parts = [detail.trimmingCharacters(in: .whitespacesAndNewlines)]
        let low = detail.lowercased()
        if low.contains("dialog") || low.contains("face id") || low.contains("password") {
            parts.append("tip: authpref free never")
        }
        if looksLikeLaunchOrDecryptFailure(detail) {
            parts.append("tip: open the app once, then: appstorectl export <bundle>")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n")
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

    private nonisolated static func prepareJBExportPath(
        named fileName: String,
        clearExisting: Bool = true
    ) -> String {
        let fm = FileManager.default
        let dir = jbExportDirectory
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // Fallback if /var/jb/tmp is not creatable from the app — still ask the CLI for it;
        // root/shell may succeed where FileManager fails.
        let path = (dir as NSString).appendingPathComponent(fileName)
        if clearExisting {
            try? fm.removeItem(atPath: path)
        }
        return path
    }

    nonisolated static func spawnBlockedTip() -> String {
        "Install with TrollStore/ldid so persona-mgmt entitlements elevate this app (uid 0), keep Dopamine active, then retry Decrypt"
    }

    /// Newest `bundleID*.ipa` under the CTL export directory (NewTerm / prior runs).
    nonisolated static func findNewestExport(
        bundleID: String,
        preferredPath: String? = nil
    ) -> String? {
        let fm = FileManager.default
        var candidates: [(path: String, mtime: Date)] = []

        func consider(_ path: String) {
            guard !path.isEmpty else { return }
            var st = stat()
            let ok = path.withCString { stat($0, &st) == 0 }
            guard ok || fm.fileExists(atPath: path) || access(path, F_OK) == 0 else { return }
            let mtime: Date
            if ok {
                mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
            } else if let attrs = try? fm.attributesOfItem(atPath: path),
                      let date = attrs[.modificationDate] as? Date {
                mtime = date
            } else {
                mtime = .distantPast
            }
            // Ignore empty / partial writes.
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
                ?? Int64(st.st_size)
            guard size > 64_000 else { return }
            candidates.append((path, mtime))
        }

        if let preferredPath { consider(preferredPath) }

        let dir = jbExportDirectory
        if let names = try? fm.contentsOfDirectory(atPath: dir) {
            for name in names where name.hasPrefix(bundleID) && name.lowercased().hasSuffix(".ipa") {
                consider((dir as NSString).appendingPathComponent(name))
            }
        } else {
            // Sandbox may block readdir — probe deterministic -o name + common CTL default names.
            consider((dir as NSString).appendingPathComponent("\(bundleID)_appstorectl-decrypted.ipa"))
            // Darwin readdir may still work when FileManager cannot.
            if let dirp = opendir(dir) {
                defer { closedir(dirp) }
                while let ent = readdir(dirp) {
                    let name: String = withUnsafeBytes(of: ent.pointee.d_name) { raw in
                        raw.bindMemory(to: CChar.self).baseAddress.map { String(cString: $0) } ?? ""
                    }
                    guard name.hasPrefix(bundleID), name.lowercased().hasSuffix(".ipa") else { continue }
                    consider((dir as NSString).appendingPathComponent(name))
                }
            }
        }

        return candidates.max(by: { $0.mtime < $1.mtime })?.path
    }

    /// Import a decrypted IPA already on disk (e.g. prior NewTerm run). No wait loop.
    nonisolated private static func importExistingExportIfPresent(
        bundleID: String,
        preferredJBPath: String,
        destination: URL,
        onLine: @escaping @Sendable (String) -> Void
    ) throws -> URL? {
        guard let existing = findNewestExport(bundleID: bundleID, preferredPath: preferredJBPath) else {
            return nil
        }
        onLine("note   importing existing export — \(existing)")
        try copyIntoAppContainer(from: existing, to: destination, onLine: onLine)
        return destination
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
            // Prefer a plain read/write — works when spawn is blocked (Dopamine sandboxed host)
            // but the export IPA is world-readable under /var/jb/tmp.
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: sourcePath), options: [.mappedIfSafe])
                try data.write(to: destination, options: .atomic)
                onLine?("copied  \(sourcePath) → \(destination.lastPathComponent) (read)")
                return
            } catch {
                // Last resort: shell cp (needs spawn — only for unsandboxed hosts).
                do {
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
                } catch {
                    // fall through
                }
                throw AppStoreCtlError.commandFailed(
                    "Could not copy IPA into app container: \(error.localizedDescription)"
                )
            }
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
    case missingDependency(String)
    /// Host app cannot posix_spawn jailbreak tools — same command works in NewTerm.
    case spawnBlocked(command: String, detail: String)

    /// Soft FairPlay fallback only off-jailbreak. On Dopamine, Prefer AppStoreCTL must
    /// spawn via jbserver checkin + trust — FairPlay ENOMEM is worse than a NewTerm tip.
    var allowsFairPlayFallback: Bool {
        switch self {
        case .spawnBlocked, .notInstalled, .missingDependency:
            return !EnvironmentDetector.shared.isJailbroken
        default:
            return false
        }
    }

    static func looksLikeFairPlayENOMEM(_ message: String?) -> Bool {
        guard let message else { return false }
        let low = message.lowercased()
        return low.contains("enomem")
            || low.contains("errno 12")
            || low.contains("cannot allocate memory")
            || low.contains("refused to create the decryption mapping")
            || low.contains("解密映射")
    }

    /// Copyable NewTerm command when available.
    var terminalCommand: String? {
        if case .spawnBlocked(let command, _) = self { return command }
        return nil
    }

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
        case .missingDependency(let name):
            return String(format: "appstorectl_err_missing_dep".localized, name)
        case .spawnBlocked(let command, let detail):
            return "appstorectl_err_spawn".localized
                + "\n" + detail
                + "\n\n" + "appstorectl_err_spawn_run".localized
                + "\n" + command
                + "\n\n" + AppStoreCtl.spawnBlockedTip()
        }
    }
}
