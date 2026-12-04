import Foundation
import AppleAuth

/// Hand-rolled Mac App Store package decrypt (AppleAuth StoreAgent unwrap).
/// Mac CDN assets are encrypted `.pkg` / XAR — not FairPlay mremap IPAs.
nonisolated enum MacPackageDecryptor {
    enum Failure: LocalizedError {
        case missingDPInfo
        case unsupportedDPInfoVersion(UInt32, String)
        case invalidHardware(String)
        case notMacPackage(String)
        case unwrap(String)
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
            case .notMacPackage(let detail):
                return detail
            case .unwrap(let detail):
                return "Mac package decrypt failed: \(detail)"
            case .noAccount:
                return "Sign in to an App Store account to unwrap Mac packages."
            case .resolve(let detail):
                return detail
            }
        }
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
        // Misnamed Mac CDN blobs often keep the Mac title and are not zip IPAs.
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

    /// Unwrap an encrypted Mac Store package with the hand-rolled StoreAgent path.
    static func unwrap(
        source: URL,
        dpInfo: Data
    ) throws -> URL {
        guard dpInfo.count == 88 else { throw Failure.missingDPInfo }
        if dpInfo.count >= 4 {
            let versionWord = UInt32(dpInfo[0]) << 24
                | UInt32(dpInfo[1]) << 16
                | UInt32(dpInfo[2]) << 8
                | UInt32(dpInfo[3])
            if versionWord != 3 {
                let prefix = dpInfo.prefix(4).map { String(format: "%02X", $0) }.joined(separator: " ")
                throw Failure.unsupportedDPInfoVersion(versionWord, prefix)
            }
        }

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

        let decryptedURL = source
            .deletingPathExtension()
            .appendingPathExtension("decrypted")
            .appendingPathExtension("pkg")
        try? FileManager.default.removeItem(at: decryptedURL)

        do {
            _ = try StoreSupport.unwrapMacPackage(
                source: source,
                destination: decryptedURL,
                hardware6: hardware,
                dpInfo88: dpInfo
            )
        } catch {
            throw Failure.unwrap(error.localizedDescription)
        }

        let finalURL = source.pathExtension.lowercased() == "pkg"
            ? source
            : source.deletingPathExtension().appendingPathExtension("pkg")
        if finalURL.path != decryptedURL.path {
            if FileManager.default.fileExists(atPath: finalURL.path) {
                try FileManager.default.removeItem(at: finalURL)
            }
            try FileManager.default.moveItem(at: decryptedURL, to: finalURL)
        }
        if source.path != finalURL.path,
           FileManager.default.fileExists(atPath: source.path) {
            try? FileManager.default.removeItem(at: source)
        }
        return finalURL
    }

    static func unwrap(source: URL, storeItem: DownloadStoreItem) throws -> URL {
        guard let dpInfo = storeItem.dpInfo else { throw Failure.missingDPInfo }
        return try unwrap(source: source, dpInfo: dpInfo)
    }
}

@MainActor
enum MacPackageDecryptJobs {
    /// Re-acquire Mac `dpInfo` from Store, then unwrap a local encrypted package.
    static func unwrapLocalPackage(
        at url: URL,
        adamId: Int,
        versionId: String?,
        onEvent: (@Sendable (DecryptEvent) -> Void)? = nil
    ) async throws -> URL {
        let emit: @Sendable (DecryptEvent) -> Void = { onEvent?($0) }
        emit(.phase("MAC UNWRAP"))
        emit(.line("source  \(url.lastPathComponent)", .info))
        emit(.line("FairPlay profile: Mac — hand-rolled StoreAgent unwrap (dpInfo)", .info))

        guard adamId > 0 else {
            throw MacPackageDecryptor.Failure.resolve("Mac unwrap needs a Store track id")
        }
        guard let account = AppStore.this.selectedAccount else {
            throw MacPackageDecryptor.Failure.noAccount
        }

        emit(.line("store   fetching Mac dpInfo for \(adamId)", .info))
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
        let versionWord = UInt32(dpInfo[0]) << 24
            | UInt32(dpInfo[1]) << 16
            | UInt32(dpInfo[2]) << 8
            | UInt32(dpInfo[3])
        emit(.line("dpInfo  \(dpInfo.count) bytes  version \(versionWord)", .info))

        let result = try await Task.detached(priority: .userInitiated) {
            try MacPackageDecryptor.unwrap(source: url, dpInfo: dpInfo)
        }.value

        let size = (try? FileManager.default.attributesOfItem(atPath: result.path)[.size] as? Int64) ?? 0
        emit(.line("unwrapped  \(result.lastPathComponent)  \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))", .success))
        return result
    }
}
