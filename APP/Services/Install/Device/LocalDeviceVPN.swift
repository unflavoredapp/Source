import Darwin
import Foundation
import NetworkExtension

@MainActor
final class LocalDeviceVPN {
    private var manager: NETunnelProviderManager?
    private var startedByAPP = false
    // Keep this through failure/cancellation cleanup so the final handoff can
    // still restore the user's VPN after an unsuccessful installation.
    private var restorationNeeded = false
    private let extensionIdentifier: @MainActor () -> String?

    init(extensionIdentifier: @escaping @MainActor () -> String? = { LocalDeviceVPN.extensionBundleIdentifier }) {
        self.extensionIdentifier = extensionIdentifier
    }

    static var extensionBundleIdentifier: String? {
        guard let plugins = Bundle.main.builtInPlugInsURL,
              let urls = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil) else { return nil }
        return urls.compactMap { Bundle(url: $0) }.first {
            $0.object(forInfoDictionaryKey: "APPLocalDeviceTunnel") as? Bool == true
        }?.bundleIdentifier
    }

    /// Whether this process carries `packet-tunnel-provider`. Calling Network
    /// Extension APIs without it can terminate the app (not a catchable error).
    static var hasPacketTunnelEntitlement: Bool {
        switch packetTunnelEntitlement {
        case .present: return true
        case .absent: return false
        case .unknown: return true // don't block when we can't probe; NE may still work
        }
    }

    private enum EntitlementProbe { case present, absent, unknown }

    private static var packetTunnelEntitlement: EntitlementProbe {
        let key = "com.apple.developer.networking.networkextension"
        // SecTask returns nil both when the key is missing and when the API fails.
        // If we can read *any* entitlement, a missing NE key means absent.
        if let value = secTaskCopy(key) {
            return allowsPacketTunnel(value) ? .present : .absent
        }
        if secTaskCopy("application-identifier") != nil
            || secTaskCopy("com.apple.developer.team-identifier") != nil {
            return .absent
        }
        if let entitlements = codeSignatureEntitlements() {
            if let value = entitlements[key] {
                return allowsPacketTunnel(value) ? .present : .absent
            }
            // Code signature readable but NE key not present.
            return .absent
        }
        return .unknown
    }

    private static func allowsPacketTunnel(_ value: Any) -> Bool {
        if let list = value as? [String] { return list.contains("packet-tunnel-provider") }
        if let list = value as? [Any] {
            return list.contains { ($0 as? String) == "packet-tunnel-provider" }
        }
        if let text = value as? String { return text.contains("packet-tunnel-provider") }
        return false
    }

    private static func secTaskCopy(_ key: String) -> Any? {
        typealias CreateFn = @convention(c) (CFAllocator?) -> CFTypeRef?
        typealias CopyFn = @convention(c) (CFTypeRef?, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> CFTypeRef?
        let path = "/System/Library/Frameworks/Security.framework/Security"
        guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        guard let createPtr = dlsym(handle, "SecTaskCreateFromSelf"),
              let copyPtr = dlsym(handle, "SecTaskCopyValueForEntitlement") else { return nil }
        let create = unsafeBitCast(createPtr, to: CreateFn.self)
        let copy = unsafeBitCast(copyPtr, to: CopyFn.self)
        guard let task = create(nil) else { return nil }
        guard let value = copy(task, key as CFString, nil) else { return nil }
        return value as Any
    }

    /// Read the code-signature entitlements blob from the main executable
    /// (same approach as AppGroupDiagnostics) when SecTask is unavailable.
    private static func codeSignatureEntitlements() -> [String: Any]? {
        guard let exec = Bundle.main.executableURL,
              let handle = try? FileHandle(forReadingFrom: exec) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 32), header.count >= 8 else { return nil }
        let magic = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
        var sliceOffset: UInt64 = 0
        if magic == 0xBEBAFECA { // FAT_MAGIC (BE)
            let nfat = header.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) }
            guard nfat > 0, nfat < 64 else { return nil }
            let archSize = 20
            guard let arches = try? handle.read(upToCount: Int(nfat) * archSize),
                  arches.count == Int(nfat) * archSize else { return nil }
            // Prefer the first arm64 slice.
            for i in 0..<Int(nfat) {
                let base = i * archSize
                let cputype = UInt32(bigEndian: arches.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: base, as: UInt32.self) })
                let offset = UInt32(bigEndian: arches.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: base + 8, as: UInt32.self) })
                if cputype == 0x0100000C || cputype == 12 { // CPU_TYPE_ARM64
                    sliceOffset = UInt64(offset)
                    break
                }
                if i == 0 { sliceOffset = UInt64(offset) }
            }
        } else if magic == 0xFEEDFACF || magic == 0xCFFAEDFE {
            sliceOffset = 0
        } else {
            return nil
        }
        try? handle.seek(toOffset: sliceOffset)
        guard let mh = try? handle.read(upToCount: 32), mh.count >= 28 else { return nil }
        let mhMagic = mh.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
        let little = mhMagic == 0xFEEDFACF
        func u32(_ data: Data, _ off: Int) -> UInt32 {
            let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: off, as: UInt32.self) }
            return little ? v : UInt32(bigEndian: v)
        }
        guard mhMagic == 0xFEEDFACF || mhMagic == 0xCFFAEDFE else { return nil }
        let ncmds = Int(u32(mh, 16))
        let sizeofcmds = Int(u32(mh, 20))
        guard ncmds > 0, ncmds < 8192, sizeofcmds > 0, sizeofcmds < 4 << 20 else { return nil }
        guard let cmds = try? handle.read(upToCount: sizeofcmds), cmds.count == sizeofcmds else { return nil }
        var dataOffset: UInt32 = 0
        var dataSize: UInt32 = 0
        var cursor = 0
        let bytes = [UInt8](cmds)
        func le32(_ o: Int) -> UInt32 {
            guard o + 4 <= bytes.count else { return 0 }
            return UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
        }
        func be32(_ o: Int) -> UInt32 {
            guard o + 4 <= bytes.count else { return 0 }
            return UInt32(bytes[o]) << 24 | UInt32(bytes[o + 1]) << 16 | UInt32(bytes[o + 2]) << 8 | UInt32(bytes[o + 3])
        }
        for _ in 0..<ncmds {
            guard cursor + 8 <= bytes.count else { break }
            let cmd = little ? le32(cursor) : be32(cursor)
            let size = Int(little ? le32(cursor + 4) : be32(cursor + 4))
            guard size >= 8, cursor + size <= bytes.count else { break }
            if cmd == 0x1D, size >= 16 { // LC_CODE_SIGNATURE
                dataOffset = little ? le32(cursor + 8) : be32(cursor + 8)
                dataSize = little ? le32(cursor + 12) : be32(cursor + 12)
            }
            cursor += size
        }
        guard dataOffset > 0, dataSize > 0 else { return nil }
        try? handle.seek(toOffset: sliceOffset + UInt64(dataOffset))
        guard let blob = try? handle.read(upToCount: Int(dataSize)), blob.count == Int(dataSize) else { return nil }
        let b = [UInt8](blob)
        func blobBE(_ o: Int) -> UInt32 {
            guard o + 4 <= b.count else { return 0 }
            return UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
        }
        guard b.count >= 12, blobBE(0) == 0xFADE0CC0 else { return nil }
        let count = Int(blobBE(8))
        guard count > 0, count < 64, 12 + count * 8 <= b.count else { return nil }
        for index in 0..<count {
            let base = 12 + index * 8
            let type = blobBE(base)
            let offset = Int(blobBE(base + 4))
            guard type == 5, offset >= 0, offset + 8 <= b.count else { continue }
            guard blobBE(offset) == 0xFADE7171 else { continue }
            let length = Int(blobBE(offset + 4))
            guard length > 8, offset + length <= b.count else { continue }
            let plistData = Data(b[(offset + 8)..<(offset + length)])
            guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
                  let dict = plist as? [String: Any] else { return nil }
            return dict
        }
        return nil
    }

    var isConnected: Bool { manager?.connection.status == .connected }

    func connect(restarting: Bool = false) async throws {
        try Task.checkCancellation()
        guard let extensionID = extensionIdentifier() else {
            throw DeviceSetupError("This UNlicense build does not include the local VPN extension. Update UNlicense, or select Manual Setup.")
        }
        // Missing NE entitlement → iOS may SIGKILL on saveToPreferences / startVPNTunnel.
        // Fail soft with a clear message instead of letting Setup close the app.
        if Self.packetTunnelEntitlement == .absent {
            throw DeviceSetupError("This install of UNlicense is missing the Network Extension entitlement (packet-tunnel-provider). Re-sign with a profile that allows Network Extensions, or install a build that keeps the tunnel entitlement (TrollStore / matching team). Use OTA installs until then.")
        }
        do {
            let configurations: [NETunnelProviderManager] = try await withCheckedThrowingContinuation { continuation in
                NETunnelProviderManager.loadAllFromPreferences { managers, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: managers ?? []) }
                }
            }
            try Task.checkCancellation()
            let manager = configurations.first {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == extensionID
            } ?? NETunnelProviderManager()
            self.manager = manager
            let existing = manager.protocolConfiguration as? NETunnelProviderProtocol
            let needsConfiguration = existing?.providerBundleIdentifier != extensionID ||
                existing?.serverAddress != "On this device" || existing?.disconnectOnSleep != false ||
                !manager.isEnabled || manager.isOnDemandEnabled
            if restarting || needsConfiguration {
                // An app update can leave the previous extension running. Only
                // stop the configuration matched to this build's extension ID.
                manager.connection.stopVPNTunnel()
                let deadline = Date().addingTimeInterval(20)
                while manager.connection.status != .disconnected && manager.connection.status != .invalid {
                    try Task.checkCancellation()
                    guard Date() < deadline else {
                        throw DeviceSetupError("The previous local VPN did not disconnect. Turn off UNlicense Local Installation in VPN settings and retry setup.")
                    }
                    try await Task.sleep(nanoseconds: 200_000_000)
                }
                try Task.checkCancellation()
                let config = NETunnelProviderProtocol()
                config.providerBundleIdentifier = extensionID
                config.serverAddress = "On this device"
                config.disconnectOnSleep = false
                manager.protocolConfiguration = config
                manager.localizedDescription = "UNlicense Local Installation"
                manager.isEnabled = true
                manager.isOnDemandEnabled = false
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    manager.saveToPreferences { error in
                        if let error { continuation.resume(throwing: error) }
                        else { continuation.resume() }
                    }
                }
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    manager.loadFromPreferences { error in
                        if let error { continuation.resume(throwing: error) }
                        else { continuation.resume() }
                    }
                }
            }
            if manager.connection.status == .connected { return }
            try Task.checkCancellation()
            let deadline = Date().addingTimeInterval(20)
            while manager.connection.status == .disconnecting {
                try Task.checkCancellation()
                guard Date() < deadline else { throw DeviceSetupError("The previous VPN connection is still disconnecting. Try again in a moment.") }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            // If a previously started connection is still settling, wait for it.
            if manager.connection.status != .connecting && manager.connection.status != .reasserting {
                try manager.connection.startVPNTunnel()
                startedByAPP = true
                restorationNeeded = true
            }
            while manager.connection.status != .connected {
                try Task.checkCancellation()
                guard Date() < deadline else { throw DeviceSetupError("The local VPN did not connect. Check VPN permission and this build's signing profiles, then try again.") }
                if manager.connection.status == .invalid {
                    throw DeviceSetupError("The local VPN configuration is invalid. Reinstall UNlicense with profiles that authorize Network Extensions.")
                }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
        } catch is CancellationError {
            disconnectIfOwned()
            throw CancellationError()
        } catch {
            disconnectIfOwned()
            throw DeviceSetupError("Cannot start UNlicense's local VPN. Allow the VPN configuration when asked. UNlicense and its VPN extension must both be signed with profiles authorizing packet-tunnel-provider.\n\n\(error.localizedDescription)")
        }
    }

    func disconnectIfOwned() {
        if startedByAPP { manager?.connection.stopVPNTunnel() }
        startedByAPP = false
    }

    /// True only when this session started a tunnel and it has now stopped.
    func finishSession() async -> Bool {
        let shouldRestore = restorationNeeded
        restorationNeeded = false
        disconnectIfOwned()
        guard shouldRestore, let manager else { return false }
        let deadline = Date().addingTimeInterval(20)
        while manager.connection.status != .disconnected && manager.connection.status != .invalid {
            guard Date() < deadline else { return false }
            do { try await Task.sleep(nanoseconds: 100_000_000) }
            catch { return false }
        }
        return true
    }
}
