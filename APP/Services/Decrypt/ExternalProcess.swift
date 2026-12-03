import Darwin
import Foundation

// TrollStore / Dopamine persona spawn — lets a privileged host escape the app sandbox
// the same way `spawnRoot` does in NewTerm-adjacent tooling.
private let POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE: UInt32 = 1

// Darwin imports posix_spawnattr_t as Optional — &attr is UnsafeMutablePointer<posix_spawnattr_t?>.
@_silgen_name("posix_spawnattr_set_persona_np")
private func posix_spawnattr_set_persona_np(
    _ attr: UnsafeMutablePointer<posix_spawnattr_t?>,
    _ persona: uid_t,
    _ flags: UInt32
) -> Int32

@_silgen_name("posix_spawnattr_set_persona_uid_np")
private func posix_spawnattr_set_persona_uid_np(
    _ attr: UnsafeMutablePointer<posix_spawnattr_t?>,
    _ uid: uid_t
) -> Int32

@_silgen_name("posix_spawnattr_set_persona_gid_np")
private func posix_spawnattr_set_persona_gid_np(
    _ attr: UnsafeMutablePointer<posix_spawnattr_t?>,
    _ gid: uid_t
) -> Int32

/// Minimal posix_spawn runner for calling jailbreak CLI tools from the app.
/// Foundation.Process is unavailable on iOS.
///
/// Important differences from a NewTerm / SSH session that we mirror here:
/// - Prefer invoking through a rootless login shell (`bash -lc`) so PATH / dyld match terminal.
/// - Use a clean jailbreak environment (HOME/TMPDIR/PATH under `/var/jb` + `/var/mobile`).
/// - Try persona spawn (uid 0 / mobile) before a plain spawn — fixes EPERM from sandboxed hosts.
/// - Read stdout and stderr concurrently — sequential reads deadlock when either pipe fills.
enum ExternalProcess {
    struct Result: Sendable {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    enum Failure: LocalizedError {
        case notFound(String)
        case spawn(String)
        case pipe

        var errorDescription: String? {
            switch self {
            case .notFound(let path): return "Executable not found: \(path)"
            case .spawn(let detail): return "Failed to launch: \(detail)"
            case .pipe: return "Failed to open process pipes"
            }
        }

        var isPermissionDenied: Bool {
            guard case .spawn(let detail) = self else { return false }
            let low = detail.lowercased()
            return low.contains("operation not permitted") || low.contains("eperm") || low.contains("permission")
        }
    }

    private enum SpawnMode: String {
        case personaRoot = "persona-root"
        case personaMobile = "persona-mobile"
        case plain = "plain"
    }

    /// Runs `executable` with `arguments`, optionally streaming combined stdout/stderr lines.
    /// - Parameter requireExists: When false, skip FileManager existence checks so jailbreak
    ///   paths hidden from the sandbox can still be probed via posix_spawn (ENOENT → notFound).
    static func run(
        executable: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectory: String? = nil,
        requireExists: Bool = true,
        onLine: ((String) -> Void)? = nil
    ) throws -> Result {
        if requireExists {
            guard FileManager.default.isExecutableFile(atPath: executable)
                    || FileManager.default.fileExists(atPath: executable)
                    || access(executable, X_OK) == 0 else {
                throw Failure.notFound(executable)
            }
        }

        // Dopamine 3.x / iOS 26: sandboxed hosts need jbserver /var/jb exec extensions
        // AND a trust-cache entry before posix_spawn of jailbreak tools. NewTerm gets both
        // via systemhook; we mirror that explicitly so Prefer AppStoreCTL works in-app.
        ensureDopamineJBExec()
        trustExecutableForSpawn(executable)

        // Note: posix_spawn_file_actions_addchdir_np is unavailable on iOS.
        // Cwd is applied in runLoginShell via `cd … &&` (see below). Direct
        // `run` callers should pass absolute paths / TMPDIR instead.
        _ = currentDirectory

        var lastError: Error = Failure.spawn("unknown")
        // Prefer elevated persona-root (NewTerm spawnRoot), then mobile persona, then plain.
        for mode in [SpawnMode.personaRoot, SpawnMode.personaMobile, SpawnMode.plain] {
            do {
                return try runOnce(
                    executable: executable,
                    arguments: arguments,
                    environment: environment,
                    mode: mode,
                    onLine: onLine
                )
            } catch {
                lastError = error
                // Missing binary — no point retrying other spawn modes.
                if case Failure.notFound = error { throw error }
                // On EPERM, re-elevate + refresh checkin/trust and retry remaining modes.
                if let fail = error as? Failure, fail.isPermissionDenied {
                    dopamine_reset_jb_exec_cache()
                    ensureDopamineJBExec()
                    elevateIfPossible()
                    trustExecutableForSpawn(executable)
                }
                continue
            }
        }
        throw lastError
    }

    /// Run a shell command string the way NewTerm / SSH would: `bash -lc '<command>'`.
    /// Tries rootless shells first, then falls back to `/bin/sh`.
    static func runLoginShell(
        _ command: String,
        environment: [String: String]? = nil,
        currentDirectory: String? = nil,
        onLine: ((String) -> Void)? = nil
    ) throws -> Result {
        let shells = [
            "/var/jb/bin/bash",
            "/var/jb/usr/bin/bash",
            "/var/jb/bin/sh",
            "/var/jb/usr/bin/sh",
            "/bin/bash",
            "/bin/sh"
        ]
        // iOS cannot chdir via posix_spawn file actions — prefix the shell command.
        let script: String
        if let currentDirectory, !currentDirectory.isEmpty {
            let escaped = currentDirectory
                .replacingOccurrences(of: "'", with: "'\\''")
            script = "cd '\(escaped)' && \(command)"
        } else {
            script = command
        }

        var lastError: Error?
        for shell in shells {
            do {
                return try run(
                    executable: shell,
                    arguments: ["-lc", script],
                    environment: environment,
                    requireExists: false,
                    onLine: onLine
                )
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? Failure.notFound("bash/sh")
    }

    // MARK: - Internals

    /// Cached Dopamine jbserver checkin status (for decrypt console lines).
    private(set) static var dopamineCheckinNote: String?
    /// Last trust-cache note (path → status) for the decrypt console.
    private(set) static var dopamineTrustNote: String?
    /// Last elevation / PERSONA_FIX note.
    private(set) static var dopamineElevateNote: String?

    /// Explicit preflight for Prefer AppStoreCTL: elevate → checkin → trust CLI/shells.
    @discardableResult
    static func prepareJailbreakSpawn(executable: String) -> Bool {
        ensureDopamineJBExec()
        elevateIfPossible()
        trustExecutableForSpawn(executable)
        // Also trust rootless shells — runLoginShell spawns bash first, then execs the CLI.
        for shell in ["/var/jb/bin/bash", "/var/jb/usr/bin/bash", "/var/jb/bin/sh", "/var/jb/usr/bin/sh"] {
            trustExecutableForSpawn(shell)
        }
        return (dopamineCheckinNote ?? "").contains("ok") || (dopamineElevateNote ?? "").contains("elevated")
    }

    /// Ask Dopamine jbserver to rewrite this process to uid/gid 0 (persona-mgmt entitlement).
    private static func elevateIfPossible() {
        var buf = [CChar](repeating: 0, count: 256)
        let rc = dopamine_elevate_to_root(&buf, buf.count)
        let note = String(cString: buf)
        dopamineElevateNote = note.isEmpty
            ? (rc > 0 ? "elevated uid=0" : "elevate skipped")
            : note
    }

    private static func ensureDopamineJBExec() {
        var buf = [CChar](repeating: 0, count: 256)
        let rc = dopamine_ensure_jb_exec(&buf, buf.count)
        let note = String(cString: buf)
        dopamineCheckinNote = note.isEmpty
            ? (rc > 0 ? "dopamine checkin ok" : "dopamine checkin skipped")
            : note
    }

    /// Ask jbserver to trust-cache `executable` so posix_spawn is not EPERM'd by AMFI.
    private static func trustExecutableForSpawn(_ executable: String) {
        var buf = [CChar](repeating: 0, count: 256)
        let rc = dopamine_trust_file_by_path(executable, &buf, buf.count)
        let note = String(cString: buf)
        // Keep the most recent note; preflight may trust several paths.
        let rendered = note.isEmpty
            ? (rc == 0 ? "trust ok \(executable)" : "trust \(executable) status=\(rc)")
            : note
        if rc == 0 || dopamineTrustNote == nil {
            dopamineTrustNote = rendered
        }
    }

    private static func runOnce(
        executable: String,
        arguments: [String],
        environment: [String: String]?,
        mode: SpawnMode,
        onLine: ((String) -> Void)?
    ) throws -> Result {
        var outPipe: [Int32] = [0, 0]
        var errPipe: [Int32] = [0, 0]
        guard pipe(&outPipe) == 0, pipe(&errPipe) == 0 else { throw Failure.pipe }

        var fileActions = posix_spawn_file_actions_t(bitPattern: 0)
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        posix_spawn_file_actions_adddup2(&fileActions, outPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, errPipe[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&fileActions, outPipe[0])
        posix_spawn_file_actions_addclose(&fileActions, errPipe[0])
        posix_spawn_file_actions_addclose(&fileActions, outPipe[1])
        posix_spawn_file_actions_addclose(&fileActions, errPipe[1])

        var attr = posix_spawnattr_t(bitPattern: 0)
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }

        switch mode {
        case .personaRoot:
            _ = posix_spawnattr_set_persona_np(&attr, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE)
            _ = posix_spawnattr_set_persona_uid_np(&attr, 0)
            _ = posix_spawnattr_set_persona_gid_np(&attr, 0)
        case .personaMobile:
            _ = posix_spawnattr_set_persona_np(&attr, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE)
            _ = posix_spawnattr_set_persona_uid_np(&attr, 501)
            _ = posix_spawnattr_set_persona_gid_np(&attr, 501)
        case .plain:
            break
        }

        let argvOwned = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argvOwned.forEach { free($0) } }

        var envMap = ProcessInfo.processInfo.environment
        if let environment {
            for (k, v) in environment { envMap[k] = v }
        }
        let envOwned = envMap.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { envOwned.forEach { free($0) } }

        var pid: pid_t = 0
        let spawnRC = argvOwned.withUnsafeBufferPointer { argvBuf in
            envOwned.withUnsafeBufferPointer { envBuf in
                posix_spawn(
                    &pid,
                    executable,
                    &fileActions,
                    &attr,
                    UnsafeMutablePointer(mutating: argvBuf.baseAddress),
                    UnsafeMutablePointer(mutating: envBuf.baseAddress)
                )
            }
        }

        close(outPipe[1])
        close(errPipe[1])

        guard spawnRC == 0 else {
            close(outPipe[0])
            close(errPipe[0])
            if spawnRC == ENOENT || spawnRC == EACCES {
                throw Failure.notFound(executable)
            }
            let detail = "\(String(cString: strerror(spawnRC))) [\(mode.rawValue) errno=\(spawnRC)]"
            throw Failure.spawn(detail)
        }

        // Dopamine 3.x: persona posix_spawn alone is not enough — jbserver must rewrite
        // the child's ucred (PERSONA_FIX) when we asked for root/mobile override.
        if mode == .personaRoot || mode == .personaMobile {
            var fixBuf = [CChar](repeating: 0, count: 192)
            let uid: UInt32 = (mode == .personaRoot) ? 0 : 501
            let gid: UInt32 = uid
            _ = dopamine_persona_fix_child(Int32(pid), uid, gid, &fixBuf, fixBuf.count)
            let fixNote = String(cString: fixBuf)
            if !fixNote.isEmpty {
                dopamineElevateNote = fixNote
            }
        }

        // Concurrent reads — sequential drain deadlocks when the unread pipe fills (~64 KB).
        let group = DispatchGroup()
        var outData = Data()
        var errData = Data()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = readFD(outPipe[0], onLine: onLine)
            close(outPipe[0])
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = readFD(errPipe[0], onLine: onLine)
            close(errPipe[0])
            group.leave()
        }
        group.wait()

        var status: Int32 = 0
        waitpid(pid, &status, 0)
        let code: Int32 = ((status & 0o177) == 0) ? ((status >> 8) & 0xff) : status

        return Result(
            status: code,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }

    private static func readFD(_ fd: Int32, onLine: ((String) -> Void)?) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var pending = ""
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            data.append(contentsOf: buffer[0..<n])
            guard let onLine else { continue }
            let chunk = String(bytes: buffer[0..<n], encoding: .utf8) ?? ""
            pending += chunk
            while let range = pending.range(of: "\n") {
                let line = String(pending[..<range.lowerBound])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
                if !line.isEmpty { onLine(line) }
                pending = String(pending[range.upperBound...])
            }
        }
        if let onLine {
            let rest = pending.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { onLine(rest) }
        }
        return data
    }
}
