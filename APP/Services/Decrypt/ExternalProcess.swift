import Darwin
import Foundation

/// Minimal posix_spawn runner for calling jailbreak CLI tools from the app.
/// Foundation.Process is unavailable on iOS.
///
/// Important differences from a NewTerm / SSH session that we mirror here:
/// - Prefer invoking through a rootless login shell (`bash -lc`) so PATH / dyld match terminal.
/// - Use a clean jailbreak environment (HOME/TMPDIR/PATH under `/var/jb` + `/var/mobile`).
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

        // Note: posix_spawn_file_actions_addchdir_np is unavailable on iOS.
        // Cwd is applied in runLoginShell via `cd … &&` (see below). Direct
        // `run` callers should pass absolute paths / TMPDIR instead.
        _ = currentDirectory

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
                    nil,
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
            throw Failure.spawn(String(cString: strerror(spawnRC)))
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
