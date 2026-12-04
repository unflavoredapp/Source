import Foundation
import AppleAuth

/// Hand-rolled Mac App Store package decrypt (AppleAuth StoreAgent unwrap).
/// Mac CDN assets are encrypted `.pkg` / XAR — not FairPlay mremap IPAs.
///
/// Lifecycle rules:
/// - `dpInfo` must be fresh for the pinned version and the same hardware GUID used at download
/// - unwrap hardware MUST match DownloadDispatch `guid` (AppleAuth: "hardware must match
///   the original download metadata")
/// - a failed unwrap never replaces the encrypted source; partial outputs are deleted
nonisolated enum MacPackageDecryptor {
    enum Failure: LocalizedError {
        case missingDPInfo
        case unsupportedDPInfoVersion(UInt32, String)
        case invalidHardware(String)
        case guidMismatch(expected: String, actual: String)
        case notMacPackage(String)
        case unwrap(String)
        case incompleteOutput(String)
        case noAccount
        case resolve(String)

        var errorDescription: String? {
            switch self {
            case .missingDPInfo:
                return "Mac download is missing dpInfo (cannot unwrap .pkg)"
            case .unsupportedDPInfoVersion(let version, let prefix):
                return "Unsupported Mac transport dpInfo version \(version) (need 3); prefix \(prefix)"
            case .invalidHardware(let detail):
                return "Mac unwrap needs a hardware GUID: \(detail)"
            case .guidMismatch(let expected, let actual):
                return "Mac unwrap GUID changed since download (\(expected.prefix(4))… → \(actual.prefix(4))…). Re-download the Mac package."
            case .notMacPackage(let detail):
                return detail
            case .unwrap(let detail):
                return "Mac package decrypt failed: \(detail)"
            case .incompleteOutput(let detail):
                return "Mac unwrap produced an incomplete package: \(detail)"
            case .noAccount:
                return "Sign in to an App Store account to unwrap Mac packages."
            case .resolve(let detail):
                return detail
            }
        }
    }

    /// Sidecar recording the GUID used when the package was downloaded / last unwrapped.
    static func guidSidecarURL(for package: URL) -> URL {
        URL(fileURLWithPath: package.path + ".un-mac-guid")
    }

    static func readBoundGUID(for package: URL) -> String? {
        let url = guidSidecarURL(for: package)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let guid = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return MachineIdentityProvider.isValidGUID(guid) ? guid : nil
    }

    static func writeBoundGUID(_ guid: String, for package: URL) {
        let url = guidSidecarURL(for: package)
        try? guid.uppercased().write(to: url, atomically: true, encoding: .utf8)
    }

    static func removeGuidSidecar(for package: URL) {
        try? FileManager.default.removeItem(at: guidSidecarURL(for: package))
    }

    /// XAR archive magic (`xar!`).
    static func isXARPackage(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let head = try? handle.read(upToCount: 4),
              head.count == 4 else { return false }
        try? handle.close()
        return head[0] == 0x78 && head[1] == 0x61 && head[2] == 0x72 && head[3] == 0x21
    }

    /// Filename / extension heuristics for Mac Store packages (incl. misnamed `.ipa`).
    static func looksLikeMacPackage(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "pkg" { return true }
        let name = url.lastPathComponent.lowercased()
        return name.contains("-mac")
            || name.contains("_mac")
            || name.contains(".mac.")
            || name.hasSuffix("-mac.ipa")
            || name.contains("-mac_")
            || name.contains("_mac_")
    }

    /// True when decrypt should prefer StoreAgent unwrap over FairPlay zip extract.
    static func shouldUseStoreAgentUnwrap(
        url: URL,
        deviceFamily: DeviceFamily? = nil
    ) -> Bool {
        if deviceFamily == .mac { return true }
        if url.pathExtension.lowercased() == "pkg" { return true }
        if isXARPackage(url) { return true }
        if looksLikeMacPackage(url), !hasZipLocalHeader(url) { return true }
        return false
    }

    static func hasZipLocalHeader(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let head = try? handle.read(upToCount: 4),
              head.count == 4 else { return false }
        try? handle.close()
        return head[0] == 0x50 && head[1] == 0x4b
    }

    static func decodeDPInfo(_ raw: Any?) -> Data? {
        if let data = raw as? Data, data.count == 88 { return data }
        if let text = raw as? String {
            if let data = Data(base64Encoded: text), data.count == 88 { return data }
            let hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if hex.count == 176 {
                var bytes = [UInt8]()
                bytes.reserveCapacity(88)
                var idx = hex.startIndex
                while idx < hex.endIndex {
                    let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
                    guard next > idx, let b = UInt8(hex[idx..<next], radix: 16) else { break }
                    bytes.append(b)
                    idx = next
                }
                if bytes.count == 88 { return Data(bytes) }
            }
        }
        return nil
    }

    static func validateDPInfo(_ dpInfo: Data) throws {
        guard dpInfo.count == 88 else { throw Failure.missingDPInfo }
        let versionWord = UInt32(dpInfo[0]) << 24
            | UInt32(dpInfo[1]) << 16
            | UInt32(dpInfo[2]) << 8
            | UInt32(dpInfo[3])
        if versionWord != 3 {
            let prefix = dpInfo.prefix(4).map { String(format: "%02X", $0) }.joined(separator: " ")
            throw Failure.unsupportedDPInfoVersion(versionWord, prefix)
        }
    }

    /// Pull the 88-byte Mac transport blob from a raw Store `songList` entry.
    static func dpInfo(fromSongDict dict: [String: Any]) -> Data? {
        var seen: Data?
        if let sinfsArray = dict["sinfs"] as? [[String: Any]] {
            for sinfDict in sinfsArray {
                guard let decoded = decodeDPInfo(sinfDict["dpInfo"]) else { continue }
                if let seen, seen != decoded { return nil }
                seen = decoded
            }
        }
        if let decoded = decodeDPInfo(dict["dpInfo"]) {
            if let seen, seen != decoded { return nil }
            return decoded
        }
        return seen
    }

    static func dpInfo(fromRawSongList songs: [[String: Any]]) -> Data? {
        for song in songs {
            if let info = dpInfo(fromSongDict: song) { return info }
        }
        return nil
    }

    /// Expected CDN md5 from the song that supplied `dpInfo` (best-effort freshness check).
    static func md5(fromRawSongList songs: [[String: Any]]) -> String? {
        for song in songs {
            if dpInfo(fromSongDict: song) == nil { continue }
            if let md5 = song["md5"] as? String, !md5.isEmpty { return md5.lowercased() }
            if let md5 = song["md5Sum"] as? String, !md5.isEmpty { return md5.lowercased() }
        }
        return nil
    }

    static func softwareVersionExternalIdentifier(fromRawSongList songs: [[String: Any]]) -> String? {
        for song in songs {
            guard let meta = song["metadata"] as? [String: Any] else { continue }
            let raw = meta["softwareVersionExternalIdentifier"]
            if let n = raw as? Int { return String(n) }
            if let n = raw as? Int64 { return String(n) }
            if let n = raw as? NSNumber { return n.stringValue }
            if let s = raw as? String, !s.isEmpty { return s }
        }
        return nil
    }

    private static func stagingURL(adjacentTo source: URL) -> URL {
        source
            .deletingLastPathComponent()
            .appendingPathComponent(".\(source.deletingPathExtension().lastPathComponent).unwrapping-\(UUID().uuidString).pkg")
    }

    private static func finalPackageURL(for source: URL) -> URL {
        source.pathExtension.lowercased() == "pkg"
            ? source
            : source.deletingPathExtension().appendingPathExtension("pkg")
    }

    private static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? -1
    }

    /// Refuse to treat a tiny/truncated staging file as a successful unwrap.
    private static func validateUnwrappedOutput(
        staging: URL,
        sourceSize: Int64
    ) throws {
        let size = fileSize(staging)
        guard size > 64 else {
            throw Failure.incompleteOutput("staging file missing or empty (\(size) bytes)")
        }
        // StoreAgent unwrap is roughly size-preserving; a collapse to a tiny stub is a failure.
        if sourceSize > 1_024,
           size < max(1_024, sourceSize / 20) {
            throw Failure.incompleteOutput(
                "staging too small (\(size) bytes vs source \(sourceSize))"
            )
        }
        // Successful Mac unwrap still yields an XAR/pkg container.
        guard isXARPackage(staging) else {
            throw Failure.incompleteOutput("staging is not a valid XAR/pkg")
        }
    }

    /// Unwrap an encrypted Mac Store package with the hand-rolled StoreAgent path.
    /// Never replaces `source` unless the staging output validates; partial files are removed.
    static func unwrap(
        source: URL,
        dpInfo: Data,
        expectedGUID: String? = nil
    ) throws -> URL {
        try validateDPInfo(dpInfo)

        let identity: MachineIdentity
        do {
            identity = try MachineIdentityProvider.resolve()
        } catch {
            throw Failure.invalidHardware(error.localizedDescription)
        }
        let hardware = identity.machineID
        guard hardware.count == 6, MachineIdentityProvider.isValidGUID(identity.guid) else {
            throw Failure.invalidHardware("need a valid 6-byte hardware GUID")
        }

        // Bound GUID from a prior download must still match — AppleAuth requires it.
        let bound = expectedGUID ?? readBoundGUID(for: source)
        if let bound, bound != identity.guid {
            throw Failure.guidMismatch(expected: bound, actual: identity.guid)
        }

        let fm = FileManager.default
        let sourceSize = fileSize(source)
        guard sourceSize > 64 else {
            throw Failure.notMacPackage("source package missing or empty")
        }

        let staging = stagingURL(adjacentTo: source)
        let finalURL = finalPackageURL(for: source)
        // Backup only when we will replace the encrypted source in place.
        let backupURL: URL? = (finalURL.path == source.path)
            ? source.appendingPathExtension("encrypted-backup")
            : nil

        func cleanupPartials() {
            try? fm.removeItem(at: staging)
            if let backupURL, fm.fileExists(atPath: backupURL.path),
               !fm.fileExists(atPath: source.path) {
                try? fm.moveItem(at: backupURL, to: source)
            } else if let backupURL {
                try? fm.removeItem(at: backupURL)
            }
        }

        try? fm.removeItem(at: staging)

        do {
            _ = try StoreSupport.unwrapMacPackage(
                source: source,
                destination: staging,
                hardware6: hardware,
                dpInfo88: dpInfo
            )
            try validateUnwrappedOutput(staging: staging, sourceSize: sourceSize)

            if let backupURL {
                // Replace encrypted source atomically: park original, move staging into place.
                if fm.fileExists(atPath: backupURL.path) {
                    try fm.removeItem(at: backupURL)
                }
                try fm.moveItem(at: source, to: backupURL)
                do {
                    try fm.moveItem(at: staging, to: finalURL)
                } catch {
                    // Restore encrypted original — never leave a missing package as "success".
                    try? fm.removeItem(at: finalURL)
                    try? fm.moveItem(at: backupURL, to: source)
                    throw error
                }
                try? fm.removeItem(at: backupURL)
            } else {
                if fm.fileExists(atPath: finalURL.path) {
                    try fm.removeItem(at: finalURL)
                }
                try fm.moveItem(at: staging, to: finalURL)
                // Only delete the misnamed encrypted source after final is committed.
                if source.path != finalURL.path, fm.fileExists(atPath: source.path) {
                    try? fm.removeItem(at: source)
                    removeGuidSidecar(for: source)
                }
            }

            writeBoundGUID(identity.guid, for: finalURL)
            return finalURL
        } catch let failure as Failure {
            cleanupPartials()
            throw failure
        } catch {
            cleanupPartials()
            throw Failure.unwrap(error.localizedDescription)
        }
    }

    static func unwrap(source: URL, storeItem: DownloadStoreItem) throws -> URL {
        guard let dpInfo = storeItem.dpInfo else { throw Failure.missingDPInfo }
        return try unwrap(source: source, dpInfo: dpInfo)
    }

    /// Copy an unwrapped `.pkg` into Documents/Decrypted as `-decrypted.pkg` for Library export.
    static func archiveUnwrappedPackage(_ source: URL) -> URL? {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("Decrypted", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let stem = source.deletingPathExtension().lastPathComponent
        let destination = folder.appendingPathComponent("\(stem)-decrypted.pkg")
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
            if let guid = readBoundGUID(for: source) {
                writeBoundGUID(guid, for: destination)
            }
            return destination
        } catch {
            return nil
        }
    }
}

@MainActor
enum MacPackageDecryptJobs {
    /// Re-acquire fresh Mac `dpInfo` from Store (pinned version), then unwrap.
    /// Retries the Store bag once on unwrap failure so a stale songList cannot leave a half-written pkg.
    static func unwrapLocalPackage(
        at url: URL,
        adamId: Int,
        versionId: String?,
        onEvent: (@Sendable (DecryptEvent) -> Void)? = nil
    ) async throws -> URL {
        let emit: @Sendable (DecryptEvent) -> Void = { onEvent?($0) }
        emit(.phase("MAC UNWRAP"))
        emit(.line("source  \(url.lastPathComponent)", .info))
        emit(.line("engine  hand-rolled StoreAgent unwrap (dpInfo + hardware GUID)", .info))

        guard adamId > 0 else {
            throw MacPackageDecryptor.Failure.resolve("Mac unwrap needs a Store track id")
        }
        guard let account = AppStore.this.selectedAccount else {
            throw MacPackageDecryptor.Failure.noAccount
        }

        let identity: MachineIdentity
        do {
            identity = try MachineIdentityProvider.resolve()
        } catch {
            throw MacPackageDecryptor.Failure.invalidHardware(error.localizedDescription)
        }
        // Keep DownloadDispatch GUID cache aligned with unwrap hardware.
        GUIDCache.shared.invalidate()
        let dispatchGUID = GUIDCache.shared.get()
        if dispatchGUID != identity.guid {
            emit(.line("guid cache desync — refusing unwrap", .failure))
            throw MacPackageDecryptor.Failure.guidMismatch(
                expected: identity.guid,
                actual: dispatchGUID.isEmpty ? "(empty)" : dispatchGUID
            )
        }
        emit(.line("guid    \(identity.guid.prefix(4))…\(identity.guid.suffix(4)) (device-bound)", .info))

        if let bound = MacPackageDecryptor.readBoundGUID(for: url), bound != identity.guid {
            emit(.line("guid mismatch vs download binding", .failure))
            throw MacPackageDecryptor.Failure.guidMismatch(expected: bound, actual: identity.guid)
        }

        var lastError: Error?
        for attempt in 1...2 {
            emit(.line(
                "store   fetching Mac dpInfo for \(adamId)"
                    + (versionId.map { " evid \($0)" } ?? "")
                    + (attempt > 1 ? " (retry \(attempt))" : ""),
                .info
            ))
            do {
                let (_, rawSongs) = try await StoreRequest.shared.downloadWithRawSongList(
                    appIdentifier: String(adamId),
                    account: account,
                    appVersion: versionId,
                    deviceFamily: .mac
                )
                guard let dpInfo = MacPackageDecryptor.dpInfo(fromRawSongList: rawSongs) else {
                    emit(.line("missing dpInfo in Mac songList", .failure))
                    throw MacPackageDecryptor.Failure.missingDPInfo
                }
                try MacPackageDecryptor.validateDPInfo(dpInfo)
                let versionWord = UInt32(dpInfo[0]) << 24
                    | UInt32(dpInfo[1]) << 16
                    | UInt32(dpInfo[2]) << 8
                    | UInt32(dpInfo[3])
                emit(.line("dpInfo  \(dpInfo.count) bytes  version \(versionWord)  fresh", .info))

                if let pinned = versionId?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !pinned.isEmpty,
                   let bagEvid = MacPackageDecryptor.softwareVersionExternalIdentifier(fromRawSongList: rawSongs),
                   bagEvid != pinned {
                    emit(
                        .line(
                            "warning bag evid \(bagEvid) ≠ pinned \(pinned) — unwrap may fail; re-download if it does",
                            .warning
                        )
                    )
                }

                let expectedGUID = MacPackageDecryptor.readBoundGUID(for: url) ?? identity.guid
                let result = try await Task.detached(priority: .userInitiated) {
                    try MacPackageDecryptor.unwrap(
                        source: url,
                        dpInfo: dpInfo,
                        expectedGUID: expectedGUID
                    )
                }.value

                let size = (try? FileManager.default.attributesOfItem(atPath: result.path)[.size] as? Int64) ?? 0
                emit(.line(
                    "unwrapped  \(result.lastPathComponent)  \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))",
                    .success
                ))
                // Mirror FairPlay's Decrypted/ folder so Library › Decrypted lists Mac pkgs.
                if let archived = MacPackageDecryptor.archiveUnwrappedPackage(result) {
                    emit(.line("archived \(archived.lastPathComponent)", .info))
                }
                return result
            } catch let failure as MacPackageDecryptor.Failure {
                lastError = failure
                emit(.line(failure.localizedDescription, .failure))
                // Retry only for bag/transport flakiness — not GUID mismatch or corrupt output policy.
                switch failure {
                case .unwrap, .missingDPInfo:
                    if attempt < 2 {
                        emit(.line("retrying with a fresh Store songList", .warning))
                        continue
                    }
                default:
                    break
                }
                throw failure
            } catch {
                lastError = error
                emit(.line(error.localizedDescription, .failure))
                if attempt < 2 {
                    emit(.line("retrying with a fresh Store songList", .warning))
                    continue
                }
                throw error
            }
        }
        throw lastError ?? MacPackageDecryptor.Failure.unwrap("unknown Mac unwrap failure")
    }
}
