import Foundation
import UIKit
import SwiftUI
import CryptoKit
import Security

/// Privileges that can be granted against a minted AS License install code.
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

    /// Accent for role chips — Administrator renders in red.
    var titleColor: Color {
        switch self {
        case .operatorRole: return .red
        case .vip: return Color(red: 1.0, green: 0.84, blue: 0.0)
        case .licensed: return .cyan
        case .standard: return .secondary
        }
    }
}

/// Local install fingerprint + license code minted once per sideload.
/// Never includes Apple ID or password.
struct InstallFingerprintLog: Codable, Equatable {
    /// Public license / tracking code — `DB-XXXXXX-XX` (e.g. `DB-3BXVVV-TY`; legacy `MS-…` / `AS-…` / `UnL-…` still valid).
    let code: String
    /// Same as `code` (kept for older payloads that stored a separate core).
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
    /// Internal sealed hex (not shown in the public DB License code).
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
            ("Timezone", timezone)
        ]
    }

    /// Collapse any longer minted form down to `DB-XXXXXX-XX` (or legacy `AS-…` / `UnL-…`).
    func normalized() -> InstallFingerprintLog {
        let short = Self.shortCode(from: code) ?? code
        guard short != code || short != core else { return self }
        return InstallFingerprintLog(
            code: short,
            core: short,
            mintedAt: mintedAt,
            bundleID: bundleID,
            version: version,
            build: build,
            vendorID: vendorID,
            deviceModel: deviceModel,
            systemVersion: systemVersion,
            localeIdentifier: localeIdentifier,
            timezone: timezone,
            seedA: seedA,
            seedB: seedB,
            sealA: sealA,
            sealB: sealB
        )
    }

    /// Update mutable device/app fields without reminting the DEVICE PASS code.
    func refreshingRuntimeFields() -> InstallFingerprintLog {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? version
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? build
        let bundleID = Bundle.main.bundleIdentifier ?? bundleID
        let systemVersion = UIDevice.current.systemVersion
        if version == self.version,
           build == self.build,
           bundleID == self.bundleID,
           systemVersion == self.systemVersion {
            return self
        }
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
            localeIdentifier: localeIdentifier,
            timezone: timezone,
            seedA: seedA,
            seedB: seedB,
            sealA: sealA,
            sealB: sealB
        )
    }

    static func shortCode(from value: String) -> String? {
        let parts = value.split(separator: "-").map(String.init)
        guard parts.count >= 3 else { return nil }
        switch parts[0].uppercased() {
        case "DB", "MS":
            // Current DB-XXXXXX-XX (exactly 12 chars); legacy MS-… remaps to DB-.
            let body = String(parts[1].prefix(6)).uppercased()
            let tail = String(parts[2].prefix(2)).uppercased()
            guard body.count == 6, tail.count == 2,
                  body.unicodeScalars.allSatisfy(isLicenseCodeScalar),
                  tail.unicodeScalars.allSatisfy(isLicenseCodeScalar)
            else { return nil }
            let code = "\(AirShareBrand.licenseCodePrefix)-\(body)-\(tail)"
            guard code.count == AirShareBrand.licenseCodeLength else { return nil }
            return code
        case "AS":
            // Legacy AS-XXXXX-XXX-XX — keep prefix so server census matches.
            guard parts.count >= 4 else { return nil }
            let a = String(parts[1].prefix(5)).uppercased()
            let b = String(parts[2].prefix(3)).uppercased()
            let c = String(parts[3].prefix(2)).uppercased()
            guard a.count == 5, b.count == 3, c.count == 2 else { return nil }
            return "AS-\(a)-\(b)-\(c)"
        case "UNL":
            // Legacy UnL-XXXXX-XXX-XX
            guard parts.count >= 4 else { return nil }
            let a = String(parts[1].prefix(5)).uppercased()
            let b = String(parts[2].prefix(3)).uppercased()
            let c = String(parts[3].prefix(2)).uppercased()
            guard a.count == 5, b.count == 3, c.count == 2 else { return nil }
            return "UnL-\(a)-\(b)-\(c)"
        default:
            return nil
        }
    }

    /// A–Z / 0–9 for the compact DB code body (matches `DB-3BXVVV-TY`).
    private static func isLicenseCodeScalar(_ scalar: UnicodeScalar) -> Bool {
        (scalar >= "0" && scalar <= "9") || (scalar >= "A" && scalar <= "Z")
    }
}

@MainActor
final class InstallFingerprintStore: ObservableObject {
    static let shared = InstallFingerprintStore()

    @Published private(set) var log: InstallFingerprintLog
    @Published private(set) var privilege: UnLPrivilege
    @Published private(set) var privilegeNote: String?
    @Published private(set) var premiumEnabled: Bool
    /// ISO-8601 expiry from the API when premium is timed (nil = lifetime / role / none).
    @Published private(set) var premiumExpiresAt: Date?
    /// Stackable AS Staff flag from the API — not VIP / premium; sits on top of the current role.
    @Published private(set) var isStaff: Bool
    /// Server-side ban — kills premium and feature entitlements for this install.
    @Published private(set) var isBanned: Bool
    @Published private(set) var banReason: String?
    /// Resolved feature flags from the license API (role defaults + overrides; all false when banned).
    @Published private(set) var featureFlags: [String: Bool]
    /// Server-authoritative kill-switch locks (`true` = forced off). Client flags cannot clear these.
    @Published private(set) var policyLocks: [String: Bool]

    private let privilegeKey = "UnL.privilege.v1"
    private let privilegeNoteKey = "UnL.privilege.note.v1"
    private let premiumKey = "UnL.premium.v1"
    private let premiumExpiresKey = "UnL.premiumExpiresAt.v1"
    private let staffKey = "UnL.staff.v1"
    private let bannedKey = "UnL.banned.v1"
    private let banReasonKey = "UnL.banReason.v1"
    private let featuresKey = "UnL.features.v1"
    private let policyLocksKey = "UnL.policyLocks.v1"

    /// Capabilities that kill-switch packs may lock; stay off until the server affirms them.
    private static let killSwitchKeys: Set<String> = ["inject", "sign"]
    private let syncedCertIDsKey = "UnL.syncedRemoteCertIDs.v1"
    private let registeredKey = "UnL.registeredWithAPI.v1"
    private let boundAppleIDKey = "UnL.boundAppleID.v1"
    private let licenseEndpoint = AirShareBrand.licenseURL

    /// True after a successful `/v1/register` (or equivalent) for this install.
    @Published private(set) var isRegisteredWithAPI: Bool
    /// Last Apple ID email successfully bound to this AS License code (local cache).
    @Published private(set) var boundAppleIDEmail: String?

    /// App-local seal key — not a user secret; binds the code to this build family.
    private static let sealMaterial = AirShareBrand.sealMaterial

    private init() {
        if let existing = Self.loadLog() {
            var normalized = existing.normalized()
            // Keep DEVICE PASS code stable, but refresh version/build from the running binary
            // so UI (welcome boot, etc.) does not stay stuck on an old mint like 0.1.0.
            normalized = normalized.refreshingRuntimeFields()
            if normalized != existing {
                Self.saveLog(normalized)
            }
            self.log = normalized
        } else {
            let minted = Self.mint()
            Self.saveLog(minted)
            self.log = minted
        }
        let privilegeValue: UnLPrivilege
        if let raw = UserDefaults.standard.string(forKey: privilegeKey),
           let parsed = UnLPrivilege(rawValue: raw) {
            privilegeValue = parsed
        } else {
            privilegeValue = .standard
        }
        self.privilege = privilegeValue
        self.privilegeNote = UserDefaults.standard.string(forKey: privilegeNoteKey)
        let expiresAt: Date?
        if let expiryString = UserDefaults.standard.string(forKey: premiumExpiresKey) {
            expiresAt = Self.parseISO8601(expiryString)
        } else {
            expiresAt = nil
        }
        self.premiumExpiresAt = expiresAt
        let storedPremium = UserDefaults.standard.bool(forKey: premiumKey)
        // Use locals — Swift forbids reading `self` until every stored property is initialized.
        self.isStaff = UserDefaults.standard.bool(forKey: staffKey)
        let bannedValue = UserDefaults.standard.bool(forKey: bannedKey)
        self.isBanned = bannedValue
        self.banReason = UserDefaults.standard.string(forKey: banReasonKey)
        if let data = UserDefaults.standard.data(forKey: featuresKey),
           let decoded = try? JSONDecoder().decode([String: Bool].self, from: data) {
            self.featureFlags = decoded
        } else {
            self.featureFlags = [:]
        }
        if let lockData = UserDefaults.standard.data(forKey: policyLocksKey),
           let locks = try? JSONDecoder().decode([String: Bool].self, from: lockData) {
            self.policyLocks = locks
        } else {
            self.policyLocks = [:]
        }
        self.premiumEnabled = bannedValue
            ? false
            : Self.isPremiumActive(
                flag: storedPremium,
                expiresAt: expiresAt,
                privilege: privilegeValue
            )
        self.isRegisteredWithAPI = UserDefaults.standard.bool(forKey: registeredKey)
        self.boundAppleIDEmail = UserDefaults.standard.string(forKey: boundAppleIDKey)
    }

    /// Server-resolved entitlement check. Policy locks and bans always win over local cache/defaults.
    /// A previously locked feature stays off until a fresh server snapshot clears the lock
    /// and authorizes the feature in the same response (stale heartbeats cannot unlock).
    func featureEnabled(_ key: String, default defaultValue: Bool = true) -> Bool {
        if isBanned { return false }
        if policyLocks[key] == true { return false }
        if let explicit = featureFlags[key] {
            return explicit
        }
        // inject/sign stay off until the server explicitly enables them.
        if Self.killSwitchKeys.contains(key) { return false }
        return defaultValue
    }

    func isPolicyLocked(_ key: String) -> Bool {
        isBanned || policyLocks[key] == true
    }

    var code: String { log.code }

    func copyCode() {
        UIPasteboard.general.string = log.code
        SoundEffects.play(.copy)
    }

    func copyFullLog() {
        let text = log.displayLines.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        UIPasteboard.general.string = DiagnosticRedactor.sanitize(
            text,
            secrets: [log.code].filter { !$0.isEmpty }
        )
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

    /// Ask the AS License API to map this code → role / timed premium / ban / features.
    /// Expected JSON: `{ "role": "vip", "note": "...", "premium": true, "staff": true, "banned": false, "features": {…} }`.
    func refreshPrivilegeFromServer() async {
        struct Payload: Decodable {
            let role: String?
            let privilege: String?
            let note: String?
            let premium: Bool?
            let premiumLifetime: Bool?
            let premiumExpiresAt: String?
            let staff: Bool?
            let banned: Bool?
            let banReason: String?
            let features: UnLAPIClient.FeatureFlags?
            let policyLocks: UnLAPIClient.FeatureFlags?
        }

        var request = URLRequest(url: licenseEndpoint.appendingPathComponent(log.code))
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("\(AirShareBrand.userAgentPrefix)/\(log.version)", forHTTPHeaderField: "User-Agent")
        AirShareBrand.applyLicenseHeaders(to: &request, code: log.code)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return
            }
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            let raw = (payload.role ?? payload.privilege ?? "").lowercased()
            let mapped: UnLPrivilege?
            switch raw {
            case "vip": mapped = .vip
            case "operator", "ops", "admin", "administration", "administrator": mapped = .operatorRole
            case "mod", "moderator": mapped = .operatorRole
            case "licensed", "license": mapped = .licensed
            case "standard", "user", "": mapped = raw.isEmpty ? nil : .standard
            default: mapped = UnLPrivilege(rawValue: raw)
            }
            if let mapped {
                setPrivilege(mapped, note: payload.note)
            }
            applyServerRole(
                role: nil,
                note: nil,
                premium: payload.premium,
                premiumLifetime: payload.premiumLifetime,
                premiumExpiresAt: payload.premiumExpiresAt,
                staff: payload.staff,
                banned: payload.banned,
                banReason: payload.banReason,
                features: payload.features?.asDictionary,
                policyLocks: payload.policyLocks?.asDictionary
            )
        } catch {
            // Offline / feed not ready — keep local privilege + last known locks.
        }
    }

    /// Right after mint / cold launch: push the AS License code to the API as a registered install.
    /// Does **not** wait for Apple ID — that binds later on login.
    @discardableResult
    func registerWithServerIfNeeded() async -> Bool {
        let response = await UnLAPIClient.register(log: log)
        guard let response else { return false }
        markRegistered()
        applyServerRole(
            role: response.role ?? response.privilege,
            note: response.note,
            premium: response.premium,
            premiumLifetime: response.premiumLifetime,
            premiumExpiresAt: response.premiumExpiresAt,
            staff: response.staff,
            banned: response.banned,
            banReason: response.banReason,
            features: response.features?.asDictionary,
            policyLocks: response.policyLocks?.asDictionary
        )
        return true
    }

    /// Ongoing census ping after registration (also registers if the first call never landed).
    @discardableResult
    func reportHeartbeat() async -> Bool {
        let response: UnLAPIClient.HeartbeatResponse?
        if isRegisteredWithAPI {
            response = await UnLAPIClient.heartbeat(log: log)
        } else {
            response = await UnLAPIClient.register(log: log)
        }
        guard let response else { return false }
        markRegistered()
        applyServerRole(
            role: response.role ?? response.privilege,
            note: response.note,
            premium: response.premium,
            premiumLifetime: response.premiumLifetime,
            premiumExpiresAt: response.premiumExpiresAt,
            staff: response.staff,
            banned: response.banned,
            banReason: response.banReason,
            features: response.features?.asDictionary,
            policyLocks: response.policyLocks?.asDictionary
        )
        return true
    }

    /// Attach the signed-in Apple ID email to this AS License code (no password).
    /// Call only after the user completes Apple ID login.
    @discardableResult
    func bindAppleID(
        _ email: String,
        appleName: String? = nil,
        firstName: String? = nil,
        lastName: String? = nil
    ) async -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        // Ensure the install row exists before linking the Apple ID.
        if !isRegisteredWithAPI {
            _ = await registerWithServerIfNeeded()
        }
        let response = await UnLAPIClient.bindAppleID(
            code: log.code,
            email: trimmed,
            version: log.version,
            appleName: appleName,
            firstName: firstName,
            lastName: lastName
        )
        guard let response else { return false }
        boundAppleIDEmail = trimmed
        UserDefaults.standard.set(trimmed, forKey: boundAppleIDKey)
        applyServerRole(
            role: response.role,
            note: nil,
            premium: response.premium,
            premiumLifetime: response.premiumLifetime,
            premiumExpiresAt: response.premiumExpiresAt,
            staff: response.staff,
            banned: response.banned,
            banReason: response.banReason,
            features: response.features?.asDictionary,
            policyLocks: response.policyLocks?.asDictionary
        )
        _ = await syncPremiumCertificates()
        return true
    }

    /// Pull admin-attached certificates when premium / vip / licensed / operator.
    @discardableResult
    func syncPremiumCertificates() async -> Int {
        guard !isBanned else { return 0 }
        guard featureEnabled("certificates", default: false)
                || premiumEnabled
                || privilege == .vip
                || privilege == .licensed
                || privilege == .operatorRole else {
            return 0
        }
        let remote = await UnLAPIClient.fetchCertificates(code: log.code, version: log.version)
        guard !remote.isEmpty else { return 0 }

        var synced = Set(UserDefaults.standard.stringArray(forKey: syncedCertIDsKey) ?? [])
        var imported = 0
        for cert in remote {
            if synced.contains(cert.id) { continue }
            guard let p12 = Data(base64Encoded: cert.p12Base64), !p12.isEmpty else { continue }
            do {
                _ = try SigningStore.shared.importCertificate(
                    data: p12,
                    originalFileName: "\(cert.displayName).p12",
                    password: cert.password,
                    displayName: cert.displayName
                )
                if let profileB64 = cert.profileBase64,
                   let profileData = Data(base64Encoded: profileB64),
                   !profileData.isEmpty {
                    _ = try? SigningStore.shared.importProfile(
                        data: profileData,
                        originalFileName: "\(cert.displayName).mobileprovision"
                    )
                }
                synced.insert(cert.id)
                imported += 1
            } catch {
                continue
            }
        }
        UserDefaults.standard.set(Array(synced), forKey: syncedCertIDsKey)
        return imported
    }

    /// Launch orchestration: register / heartbeat + privilege + certs.
    /// Pass `appleIDEmail` only when the user has an active Store session to link.
    func syncWithServer(appleIDEmail: String? = nil) async {
        _ = await reportHeartbeat()
        await refreshPrivilegeFromServer()
        if let email = appleIDEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            _ = await bindAppleID(email)
        } else {
            _ = await syncPremiumCertificates()
        }
    }

    private func markRegistered() {
        isRegisteredWithAPI = true
        UserDefaults.standard.set(true, forKey: registeredKey)
    }

    private func setPremiumEnabled(_ enabled: Bool, expiresAt: Date?) {
        premiumExpiresAt = expiresAt
        if let expiresAt {
            UserDefaults.standard.set(Self.formatISO8601(expiresAt), forKey: premiumExpiresKey)
        } else {
            UserDefaults.standard.removeObject(forKey: premiumExpiresKey)
        }
        let active = Self.isPremiumActive(flag: enabled, expiresAt: expiresAt, privilege: privilege)
        premiumEnabled = active
        UserDefaults.standard.set(active, forKey: premiumKey)
    }

    private func persistPolicyLocks() {
        if let data = try? JSONEncoder().encode(policyLocks) {
            UserDefaults.standard.set(data, forKey: policyLocksKey)
        }
    }

    private func persistFeatureFlags() {
        if let data = try? JSONEncoder().encode(featureFlags) {
            UserDefaults.standard.set(data, forKey: featuresKey)
        }
    }

    private func applyServerRole(
        role: String?,
        note: String?,
        premium: Bool?,
        premiumLifetime: Bool? = nil,
        premiumExpiresAt: String? = nil,
        staff: Bool? = nil,
        banned: Bool? = nil,
        banReason: String? = nil,
        features: [String: Bool]? = nil,
        policyLocks locksFromServer: [String: Bool]? = nil
    ) {
        if let staff {
            isStaff = staff
            UserDefaults.standard.set(staff, forKey: staffKey)
        }
        if let banned {
            isBanned = banned
            UserDefaults.standard.set(banned, forKey: bannedKey)
            if banned {
                let reason = banReason?.trimmingCharacters(in: .whitespacesAndNewlines)
                self.banReason = (reason?.isEmpty == false) ? reason : nil
                if let reason = self.banReason {
                    UserDefaults.standard.set(reason, forKey: banReasonKey)
                } else {
                    UserDefaults.standard.removeObject(forKey: banReasonKey)
                }
            } else {
                self.banReason = nil
                UserDefaults.standard.removeObject(forKey: banReasonKey)
            }
        }
        // Kill-switch locks are sticky: adopt new locks immediately, but only clear a
        // previous lock when the same fresh entitlement payload also carries `features`.
        // Policy removal / expiry alone must not re-enable inject/sign from stale cache.
        if let locksFromServer {
            let activeLocks = locksFromServer.filter { $0.value }
            var nextLocks = policyLocks
            for (key, locked) in activeLocks where locked {
                nextLocks[key] = true
            }

            if let features {
                // Fresh authorization snapshot — drop locks the server no longer asserts.
                for key in Array(nextLocks.keys) where activeLocks[key] != true {
                    nextLocks.removeValue(forKey: key)
                }
                policyLocks = nextLocks
                persistPolicyLocks()

                var resolved = features
                for (key, locked) in policyLocks where locked {
                    resolved[key] = false
                }
                // Never resurrect a stale local `true` for kill-switch keys unless the
                // fresh server features map explicitly includes that key.
                for key in Self.killSwitchKeys {
                    if policyLocks[key] == true {
                        resolved[key] = false
                    } else if features[key] == nil, featureFlags[key] == true {
                        resolved[key] = false
                    }
                }
                featureFlags = resolved
                persistFeatureFlags()
            } else {
                // Partial update: can tighten locks, never loosen them.
                policyLocks = nextLocks
                persistPolicyLocks()
                var resolved = featureFlags
                for (key, locked) in policyLocks where locked {
                    resolved[key] = false
                }
                featureFlags = resolved
                persistFeatureFlags()
            }
        } else if let features {
            // Features without an explicit locks field — still force current locks off.
            var resolved = features
            for (key, locked) in policyLocks where locked {
                resolved[key] = false
            }
            featureFlags = resolved
            persistFeatureFlags()
        }

        let raw = (role ?? "").lowercased()
        let mapped: UnLPrivilege?
        switch raw {
        case "vip": mapped = .vip
        case "operator", "ops", "admin", "administration", "administrator": mapped = .operatorRole
        case "mod", "moderator": mapped = .operatorRole
        case "licensed", "license": mapped = .licensed
        case "standard", "user": mapped = .standard
        case "": mapped = nil
        default: mapped = UnLPrivilege(rawValue: raw)
        }
        if let mapped {
            setPrivilege(mapped, note: note ?? privilegeNote)
        }

        if isBanned {
            setPremiumEnabled(false, expiresAt: nil)
            return
        }

        guard let premium else { return }
        let expiry: Date?
        if premiumLifetime == true {
            expiry = nil
        } else if let premiumExpiresAt, let parsed = Self.parseISO8601(premiumExpiresAt) {
            expiry = parsed
        } else {
            expiry = nil
        }
        let enabled = premium
            || privilege == .vip
            || privilege == .licensed
            || privilege == .operatorRole
        setPremiumEnabled(enabled, expiresAt: premium ? expiry : nil)
    }

    private static func isPremiumActive(flag: Bool, expiresAt: Date?, privilege: UnLPrivilege) -> Bool {
        if privilege == .vip || privilege == .licensed || privilege == .operatorRole {
            return true
        }
        guard flag else { return false }
        if let expiresAt {
            return expiresAt > Date()
        }
        return true // lifetime / legacy boolean
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }

    private static func formatISO8601(_ date: Date) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.string(from: date)
    }

    // MARK: - Mint

    private static func mint() -> InstallFingerprintLog {
        // Two random seeds → sealed into DB-XXXXXX-XX (exactly 12 chars, e.g. DB-3BXVVV-TY).
        let seedA = randomHex(bytes: 4)
        let seedB = randomHex(bytes: 4)

        let bundleID = Bundle.main.bundleIdentifier ?? AirShareBrand.bundleID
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

        let sealBytes = sealedBytes(material: material, seedA: seedA, seedB: seedB)
        let sealA = sealBytes.prefix(4).map { String(format: "%02X", $0) }.joined()
        let sealB = sealBytes.dropFirst(4).prefix(4).map { String(format: "%02X", $0) }.joined()
        let body = base36Segment(from: sealBytes, offset: 0, length: 6)
        let tail = base36Segment(from: sealBytes, offset: 6, length: 2)
        let code = "\(AirShareBrand.licenseCodePrefix)-\(body)-\(tail)"
        precondition(code.count == AirShareBrand.licenseCodeLength)

        return InstallFingerprintLog(
            code: code,
            core: code,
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

    /// Encrypt/HMAC the two random seeds into seal bytes for the public MS segments.
    private static func sealedBytes(material: String, seedA: String, seedB: String) -> [UInt8] {
        let key = SymmetricKey(data: SHA256.hash(data: sealMaterial))
        var payload = Data(material.utf8)
        payload.append(Data(seedA.utf8))
        payload.append(Data(seedB.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: payload, using: key)
        return Array(mac)
    }

    private static let licenseAlphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")

    /// Map seal bytes into A–Z0–9 segments (`DB-3BXVVV-TY` shape).
    private static func base36Segment(from bytes: [UInt8], offset: Int, length: Int) -> String {
        guard !bytes.isEmpty, length > 0 else { return String(repeating: "0", count: length) }
        return String((0..<length).map { i in
            let b = bytes[(offset + i) % bytes.count]
            return licenseAlphabet[Int(b) % licenseAlphabet.count]
        })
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
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? AirShareBrand.bundleID) + ".airshare-install",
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
