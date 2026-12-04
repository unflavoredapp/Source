import Foundation
import SystemConfiguration
#if canImport(IOKit)
import IOKit
#endif

struct MachineIdentity: Equatable, Sendable {
    let guid: String
    let machineID: Data
}

enum MachineIdentityError: LocalizedError {
    case corruptCachedGUID(String)
    case unresolved

    var errorDescription: String? {
        switch self {
        case .corruptCachedGUID(let raw):
            return "Cached Mac unwrap GUID is corrupt (\(raw)); refusing to rotate mid-session"
        case .unresolved:
            return "Could not resolve a stable 6-byte hardware GUID"
        }
    }
}

/// Stable device binding for Store download + Mac StoreAgent unwrap.
/// AppleAuth requires unwrap hardware to match the GUID used at download time —
/// never silently rotate a persisted identity.
enum MachineIdentityProvider {

    static let defaultsKey = "sap_mac_address_v2"

    private static let invalidGUIDs: Set<String> = [
        "000000000000",
        "020000000000",
        "FFFFFFFFFFFF"
    ]

    private static let lock = NSLock()

    static func isValidGUID(_ guid: String) -> Bool {
        guard guid.count == 12, !invalidGUIDs.contains(guid) else { return false }
        guard let firstByte = UInt8(guid.prefix(2), radix: 16) else { return false }
        // Unicast locally-administered bit clear on high nibble of first octet pair.
        return firstByte & 1 == 0
    }

    /// Resolve the process-stable identity used for DownloadDispatch `guid` and Mac unwrap.
    static func resolve() throws -> MachineIdentity {
        lock.lock()
        defer { lock.unlock() }

        if let cached = UserDefaults.standard.string(forKey: defaultsKey) {
            guard let bytes = parseMAC(cached) else {
                throw MachineIdentityError.corruptCachedGUID(cached)
            }
            let machineID = Data(bytes)
            let guid = machineID.map { String(format: "%02X", $0) }.joined()
            guard isValidGUID(guid) else {
                throw MachineIdentityError.corruptCachedGUID(cached)
            }
            return MachineIdentity(guid: guid, machineID: machineID)
        }

        #if targetEnvironment(simulator) || os(iOS)
        let mac = fallbackRandomMAC()
        #else
        let mac = try primaryMACAddress() ?? fallbackRandomMAC()
        #endif
        let machineID = Data(mac)
        let guid = machineID.map { String(format: "%02X", $0) }.joined()
        guard isValidGUID(guid) else {
            throw MachineIdentityError.unresolved
        }
        let persisted = mac.map { String(format: "%02X", $0) }.joined(separator: ":")
        UserDefaults.standard.set(persisted, forKey: defaultsKey)
        return MachineIdentity(guid: guid, machineID: machineID)
    }

    #if os(macOS)
    private static func primaryMACAddress() throws -> [UInt8]? {
        for target in ["en0", "en1"] {
            var ifaddr: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { continue }
            defer { freeifaddrs(first) }
            for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
                let name = String(cString: ptr.pointee.ifa_name)
                guard name == target else { continue }
                guard let sa = ptr.pointee.ifa_addr,
                      sa.pointee.sa_family == UInt8(AF_LINK) else { continue }
                let sdl = unsafeBitCast(sa, to: UnsafeMutablePointer<sockaddr_dl>.self)
                let lladdr = UnsafeRawBufferPointer(
                    start: UnsafeRawPointer(sdl) + 8 + Int(sdl.pointee.sdl_nlen),
                    count: Int(sdl.pointee.sdl_alen)
                )
                let bytes = Array(lladdr)
                guard bytes.count == 6 else { continue }
                let hex = bytes.map { String(format: "%02X", $0) }.joined()
                if isValidGUID(hex) {
                    return bytes
                }
            }
        }
        return nil
    }
    #endif

    private static func fallbackRandomMAC() -> [UInt8] {
        var addr: [UInt8] = Array(repeating: 0, count: 6)
        for i in 0..<6 {
            addr[i] = UInt8.random(in: 0...255)
        }
        // Locally administered, unicast.
        addr[0] &= 0xFC
        addr[0] |= 0x02
        return addr
    }

    private static func parseMAC(_ s: String) -> [UInt8]? {
        let parts = s.components(separatedBy: ":")
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        for p in parts {
            guard let v = UInt8(p, radix: 16) else { return nil }
            bytes.append(v)
        }
        return bytes
    }
}
