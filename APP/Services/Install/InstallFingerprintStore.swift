import Foundation
import UIKit
import CryptoKit
import Security

/// Privileges that can be granted against a minted UnL install code.
enum UnLPrivilege: String, Codable, CaseIterable, Identifiable {
    case standard
    case vip
    case operatorRole = "operator"
    case licensed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "unl_role_standard".localized
        case .vip: return "unl_role_vip".localized
        case .operatorRole: return "unl_role_operator".localized
        case .licensed: return "unl_role_licensed".localized
        }
    }
}

/// Local install fingerprint + license code minted once per sideload.
/// Never includes Apple ID or password.
struct InstallFingerprintLog: Codable, Equatable {
    /// Public license / tracking code, e.g. `UnL-A3F21-7C1-9E-1A2B3C4D-5E6F7890`
    let code: String
    /// Human core without seal: `UnL-A3F21-7C1-9E`
    let core: String
    let mintedAt: Date
    let bundleID: String
    let version: String
    let build: String
    let vendorID: String
    let deviceModel: String
    let systemVersion: String
    let localeIdentifier: String
    let timezone: String
    let seedA: String
    let seedB: String
    /// HMAC seal hex pair used in the public code.
    let sealA: String
    let sealB: String

    var displayLines: [(String, String)] {
        [
            ("Code", code),
            ("Minted", ISO8601DateFormatter().string(from: mintedAt)),
            ("Bundle", bundleID),
            ("Version", "\(version) (\(build))"),
            ("Vendor ID", vendorID),
            ("Device", deviceModel),
            ("iOS", systemVersion),
            ("Locale", localeIdentifier),
            ("Timezone", timezone),
            ("Seed A", seedA),
            ("Seed B", seedB),
            ("Seal A", sealA),
            ("Seal B", sealB)
        ]
    }
}

@MainActor
final class InstallFingerprintStore: ObservableObject {
    static let shared = InstallFingerprintStore()

    @Published private(set) var log: InstallFingerprintLog
    @Published private(set) var privilege: UnLPrivilege
    @Published private(set) var privilegeNote: String?

    private let privilegeKey = "UnL.privilege.v1"
    private let privilegeNoteKey = "UnL.privilege.note.v1"
    private let licenseEndpoint = URL(string: "https://unlicense.cc/license")!

    /// App-local seal key — not a user secret; binds the code to this build family.
    private static let sealMaterial = Data("UNlicense.cc/UnL-seal/v1".utf8)

    private init() {
        if let existing = Self.loadLog() {
            self.log = existing
        } else {
            let minted = Self.mint()
            Self.saveLog(minted)
            self.log = minted
        }
        if let raw = UserDefaults.standard.string(forKey: privilegeKey),
           let parsed = UnLPrivilege(rawValue: raw) {
            self.privilege = parsed
        } else {
            self.privilege = .standard
        }
        self.privilegeNote = UserDefaults.standard.string(forKey: privilegeNoteKey)
    }

    var code: String { log.code }

    func copyCode() {
        UIPasteboard.general.string = log.code
        SoundEffects.play(.copy)
    }

    func copyFullLog() {
        let text = log.displayLines.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        UIPasteboard.general.string = text
        SoundEffects.play(.copy)
    }

    func setPrivilege(_ role: UnLPrivilege, note: String? = nil) {
        privilege = role
        privilegeNote = note
        UserDefaults.standard.set(role.rawValue, forKey: privilegeKey)
        if let note {
            UserDefaults.standard.set(note, forKey: privilegeNoteKey)
        } else {
            UserDefaults.standard.removeObject(forKey: privilegeNoteKey)
        }
    }

    /// Ask unlicense.cc to map this UnL code → role (JSON: `{ "role": "vip", "note": "..." }`).
    func refreshPrivilegeFromServer() async {
        var request = URLRequest(url: licenseEndpoint.appendingPathComponent(log.code))
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("UNlicense/\(log.version)", forHTTPHeaderField: "User-Agent")
        request.setValue(log.code, forHTTPHeaderField: "X-UnL-Code")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return
            }
            struct Payload: Decodable {
                let role: String?
                let privilege: String?
                let note: String?
            }
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            let raw = (payload.role ?? payload.privilege ?? "").lowercased()
            let mapped: UnLPrivilege?
            switch raw {
            case "vip": mapped = .vip
            case "operator", "ops", "admin": mapped = .operatorRole
            case "licensed", "license": mapped = .licensed
            case "standard", "user", "": mapped = raw.isEmpty ? nil : .standard
            default: mapped = UnLPrivilege(rawValue: raw)
            }
            if let mapped {
                setPrivilege(mapped, note: payload.note)
            }
        } catch {
            // Offline / feed not ready — keep local privilege.
        }
    }

    // MARK: - Mint

    private static func mint() -> InstallFingerprintLog {
        let seedA = randomHex(bytes: 4) // 8 hex chars
        let seedB = randomHex(bytes: 4)
        let coreSeg5 = String(randomHex(bytes: 3).prefix(5)) // UnL-xxxxx
        let coreSeg3 = String(randomHex(bytes: 2).prefix(3)) // xxx
        let coreSeg2 = randomHex(bytes: 1)                   // xx
        let core = "UnL-\(coreSeg5)-\(coreSeg3)-\(coreSeg2)"

        let bundleID = Bundle.main.bundleIdentifier ?? "cc.unlicense.app"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let vendorID = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
        let deviceModel = deviceModelIdentifier()
        let systemVersion = UIDevice.current.systemVersion
        let locale = Locale.current.identifier
        let tz = TimeZone.current.identifier
        let mintedAt = Date()

        // Payload used for the seal — never Apple ID / password.
        let material = [
            core,
            seedA,
            seedB,
            bundleID,
            version,
            build,
            vendorID,
            deviceModel,
            systemVersion,
            locale,
            tz,
            String(Int(mintedAt.timeIntervalSince1970))
        ].joined(separator: "|")

        let (sealA, sealB) = sealedHexPair(material: material, seedA: seedA, seedB: seedB)
        let code = "\(core)-\(sealA)-\(sealB)"

        return InstallFingerprintLog(
            code: code,
            core: core,
            mintedAt: mintedAt,
            bundleID: bundleID,
            version: version,
            build: build,
            vendorID: vendorID,
            deviceModel: deviceModel,
            systemVersion: systemVersion,
            localeIdentifier: locale,
            timezone: tz,
            seedA: seedA,
            seedB: seedB,
            sealA: sealA,
            sealB: sealB
        )
    }

    /// Encrypt/HMAC the two random seeds into the trailing seal hex pair.
    private static func sealedHexPair(material: String, seedA: String, seedB: String) -> (String, String) {
        let key = SymmetricKey(data: SHA256.hash(data: sealMaterial))
        var payload = Data(material.utf8)
        payload.append(Data(seedA.utf8))
        payload.append(Data(seedB.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: payload, using: key)
        let bytes = Array(mac)
        let a = bytes.prefix(4).map { String(format: "%02X", $0) }.joined()
        let b = bytes.dropFirst(4).prefix(4).map { String(format: "%02X", $0) }.joined()
        return (a, b)
    }

    private static func randomHex(bytes: Int) -> String {
        var buffer = [UInt8](repeating: 0, count: bytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes, &buffer)
        return buffer.map { String(format: "%02X", $0) }.joined()
    }

    private static func deviceModelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }
    }

    // MARK: - Persistence (Keychain + UserDefaults fallback)

    private static var keychainQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "cc.unlicense.app") + ".unl-install",
            kSecAttrAccount as String: "install-fingerprint-v1"
        ]
    }

    private static func loadLog() -> InstallFingerprintLog? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data,
           let log = try? JSONDecoder().decode(InstallFingerprintLog.self, from: data) {
            return log
        }
        if let data = UserDefaults.standard.data(forKey: "UnL.installLog.v1"),
           let log = try? JSONDecoder().decode(InstallFingerprintLog.self, from: data) {
            return log
        }
        return nil
    }

    private static func saveLog(_ log: InstallFingerprintLog) {
        guard let data = try? JSONEncoder().encode(log) else { return }
        UserDefaults.standard.set(data, forKey: "UnL.installLog.v1")
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updated = SecItemUpdate(keychainQuery as CFDictionary, values as CFDictionary)
        if updated == errSecItemNotFound {
            _ = SecItemAdd(keychainQuery.merging(values) { _, new in new } as CFDictionary, nil)
        }
    }
}
