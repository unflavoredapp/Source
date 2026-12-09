import Foundation
import UIKit

/// Talks to the AS License API for install census, Apple ID binding, and premium cert sync.
enum UnLAPIClient {
    static let baseURL = AirShareBrand.apiBaseURL

    struct FeatureFlags: Decodable, Equatable {
        let decrypt: Bool?
        let sign: Bool?
        let inject: Bool?
        let certificates: Bool?
        let updates: Bool?
        let admin: Bool?

        var asDictionary: [String: Bool] {
            var out: [String: Bool] = [:]
            if let decrypt { out["decrypt"] = decrypt }
            if let sign { out["sign"] = sign }
            if let inject { out["inject"] = inject }
            if let certificates { out["certificates"] = certificates }
            if let updates { out["updates"] = updates }
            if let admin { out["admin"] = admin }
            return out
        }

        func value(for key: String) -> Bool? {
            switch key {
            case "decrypt": return decrypt
            case "sign": return sign
            case "inject": return inject
            case "certificates": return certificates
            case "updates": return updates
            case "admin": return admin
            default: return nil
            }
        }
    }

    struct HeartbeatResponse: Decodable {
        let ok: Bool?
        let code: String?
        let role: String?
        let privilege: String?
        let premium: Bool?
        let premiumLifetime: Bool?
        let premiumExpiresAt: String?
        let remainingSeconds: Int?
        let note: String?
        /// Stackable AS Staff flag — independent of VIP / premium / role.
        let staff: Bool?
        let uniqueInstalls: Int?
        let registered: Bool?
        let firstRegistration: Bool?
        let banned: Bool?
        let banReason: String?
        let bannedAt: String?
        let features: FeatureFlags?
        /// Server-authoritative kill-switch locks (`true` = forced off by an active pack).
        let policyLocks: FeatureFlags?
        /// ISO timestamp of this entitlement snapshot (unlocks require a fresh one).
        let entitlementsAt: String?
    }

    struct AppleIDResponse: Decodable {
        let ok: Bool?
        let email: String?
        let code: String?
        let role: String?
        let premium: Bool?
        let premiumLifetime: Bool?
        let premiumExpiresAt: String?
        let remainingSeconds: Int?
        let staff: Bool?
        let banned: Bool?
        let banReason: String?
        let features: FeatureFlags?
        let policyLocks: FeatureFlags?
        let entitlementsAt: String?
    }

    struct RemoteCertificate: Decodable, Identifiable {
        let id: String
        let displayName: String
        let p12Base64: String
        let profileBase64: String?
        let password: String
        let locked: Bool?
        let attachedAt: String?
    }

    struct CertificatesResponse: Decodable {
        let ok: Bool?
        let premium: Bool?
        let count: Int?
        let certificates: [RemoteCertificate]?
        let error: String?
    }

    struct AdminUsersResponse: Decodable {
        let uniqueInstalls: Int?
        let licensedCodes: Int?
        let appleIdBindings: Int?
        let count: Int?
        let items: [AdminUser]?
    }

    struct AdminUser: Decodable, Identifiable {
        var id: String { code }
        let code: String
        let role: String?
        let note: String?
        let premium: Bool?
        let premiumLifetime: Bool?
        let premiumExpiresAt: String?
        let remainingSeconds: Int?
        /// Stackable AS Staff — not a role; can sit on standard/VIP/licensed/etc.
        let staff: Bool?
        let banned: Bool?
        let banReason: String?
        let bannedAt: String?
        let features: FeatureFlags?
        let featureOverrides: FeatureFlags?
        let policyLocks: FeatureFlags?
        let appleIds: [AdminAppleID]?
        let install: AdminInstall?
        let activity: AdminActivity?
        let events: [AdminEvent]?
        let logs: [AdminEvent]?

        var isStaff: Bool { staff == true }

        /// Prefer `events`, fall back to `logs`.
        var timeline: [AdminEvent] {
            if let events, !events.isEmpty { return events }
            return logs ?? []
        }

        /// Prefer dedicated activity payload, then fields flattened onto install.
        var resolvedActivity: AdminActivity {
            if let activity { return activity }
            return AdminActivity(
                active: install?.active,
                status: install?.activityStatus,
                daysInstalled: install?.daysInstalled,
                heartbeatCount: install?.heartbeatCount,
                heartbeatsPerDay: install?.heartbeatsPerDay,
                activityLevel: install?.activityLevel,
                firstSeenAt: install?.firstSeenAt,
                lastSeenAt: install?.lastSeenAt
            )
        }

        var isBanned: Bool { banned == true }

        func isPolicyLocked(_ key: String) -> Bool {
            policyLocks?.value(for: key) == true
        }
    }

    struct RetentionCohort: Decodable, Identifiable {
        var id: String { label ?? "\(windowDays ?? 0)" }
        let label: String?
        let windowDays: Int?
        let eligible: Int?
        let returned: Int?
        let rate: Double?
    }

    struct RetentionMetrics: Decodable {
        let ok: Bool?
        let generatedAt: String?
        let totals: RetentionTotals?
        let activity: RetentionActivity?
        let cohorts: [RetentionCohort]?
    }

    struct RetentionTotals: Decodable {
        let installs: Int?
        let codes: Int?
        let banned: Int?
        let premiumActive: Int?
        let appleBound: Int?
    }

    struct RetentionActivity: Decodable {
        let active24h: Int?
        let idle72h: Int?
        let stale: Int?
    }

    struct AdminActivity: Decodable {
        let active: Bool?
        let status: String?
        let daysInstalled: Int?
        let heartbeatCount: Int?
        let heartbeatsPerDay: Double?
        let activityLevel: String?
        let firstSeenAt: String?
        let lastSeenAt: String?
    }

    struct AdminEvent: Decodable, Hashable {
        let id: String?
        let at: String?
        let kind: String?
        let message: String?
        let ip: String?
        let deviceModel: String?

        var resolvedID: String {
            if let id, !id.isEmpty { return id }
            return "\(at ?? "")|\(kind ?? "")|\(message ?? "")|\(ip ?? "")"
        }
    }

    struct AdminAppleID: Decodable {
        let email: String?
        let name: String?
        let appleName: String?
        let fullName: String?
        let boundAt: String?
        let lastSeenAt: String?

        var displayName: String? {
            [fullName, appleName, name]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
    }

    struct AdminInstall: Decodable {
        let deviceModel: String?
        let systemVersion: String?
        let version: String?
        let firstSeenAt: String?
        let lastSeenAt: String?
        let status: String?
        let heartbeatCount: Int?
        let daysInstalled: Int?
        let active: Bool?
        let activityStatus: String?
        let activityLevel: String?
        let heartbeatsPerDay: Double?
        let lastAppleID: String?
        let lastAppleIDName: String?
        let appleName: String?
        let ip: String?
        let ipAddress: String?
        let lastIP: String?
        let lastIPAddress: String?
        let ips: [String]?
        let ipHistory: [String]?

        var displayAppleName: String? {
            [lastAppleIDName, appleName]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }

        var displayIP: String? {
            [lastIPAddress, lastIP, ipAddress, ip]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }

        var knownIPs: [String] {
            var seen = Set<String>()
            return ([displayIP].compactMap { $0 } + (ips ?? []) + (ipHistory ?? []))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
        }
    }

    struct AdminPremiumResponse: Decodable {
        let ok: Bool?
        let code: String?
        let role: String?
        let staff: Bool?
        let premium: Bool?
        let premiumLifetime: Bool?
        let premiumExpiresAt: String?
        let remainingSeconds: Int?
        let banned: Bool?
        let banReason: String?
        let features: FeatureFlags?
        let featureOverrides: FeatureFlags?
        let error: String?
    }

    enum AdminAPIError: LocalizedError {
        case unauthorized
        case server(String)
        case badResponse

        var errorDescription: String? {
            switch self {
            case .unauthorized: return "Admin token rejected"
            case .server(let message): return message
            case .badResponse: return "Unexpected admin API response"
            }
        }
    }

    // MARK: - Register / heartbeat

    /// First-launch registration of a newly minted AS License code (idempotent thereafter).
    @discardableResult
    static func register(log: InstallFingerprintLog) async -> HeartbeatResponse? {
        await postInstall(path: "v1/register", log: log, extra: ["phase": "register"])
    }

    /// Ongoing census ping after the install is already registered.
    @discardableResult
    static func heartbeat(log: InstallFingerprintLog) async -> HeartbeatResponse? {
        await postInstall(path: "v1/heartbeat", log: log, extra: ["phase": "heartbeat"])
    }

    private static func postInstall(
        path: String,
        log: InstallFingerprintLog,
        extra: [String: Any] = [:]
    ) async -> HeartbeatResponse? {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("\(AirShareBrand.userAgentPrefix)/\(log.version)", forHTTPHeaderField: "User-Agent")
        AirShareBrand.applyLicenseHeaders(to: &request, code: log.code)
        request.setValue(BuildIntegrity.hash, forHTTPHeaderField: "X-AirShare-Integrity")

        var body: [String: Any] = [
            "code": log.code,
            "vendorID": log.vendorID,
            "deviceModel": log.deviceModel,
            "systemVersion": log.systemVersion,
            "locale": log.localeIdentifier,
            "timezone": log.timezone,
            "bundleID": log.bundleID,
            "version": log.version,
            "build": log.build,
            "mintedAt": ISO8601DateFormatter().string(from: log.mintedAt),
            "integrityHash": BuildIntegrity.hash,
            "brand": AirShareBrand.creditLine,
            "maker": AirShareBrand.maker
        ]
        for (key, value) in extra {
            body[key] = value
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return try JSONDecoder().decode(HeartbeatResponse.self, from: data)
        } catch {
            return nil
        }
    }

    // MARK: - Apple ID bind

    @discardableResult
    static func bindAppleID(
        code: String,
        email: String,
        version: String,
        appleName: String? = nil,
        firstName: String? = nil,
        lastName: String? = nil
    ) async -> AppleIDResponse? {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var request = URLRequest(url: baseURL.appendingPathComponent("v1/appleid"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("\(AirShareBrand.userAgentPrefix)/\(version)", forHTTPHeaderField: "User-Agent")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)

        let body: [String: Any] = [
            "code": code,
            "email": trimmed,
            "version": version,
            "appleName": appleName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            "firstName": firstName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            "lastName": lastName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return try JSONDecoder().decode(AppleIDResponse.self, from: data)
        } catch {
            return nil
        }
    }

    // MARK: - Premium certificates

    static func fetchCertificates(code: String, version: String) async -> [RemoteCertificate] {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/certificates"))
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("\(AirShareBrand.userAgentPrefix)/\(version)", forHTTPHeaderField: "User-Agent")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return [] }
            if http.statusCode == 403 { return [] }
            guard (200...299).contains(http.statusCode) else { return [] }
            let payload = try JSONDecoder().decode(CertificatesResponse.self, from: data)
            return payload.certificates ?? []
        } catch {
            return []
        }
    }

    // MARK: - Admin (bearer token)

    static func adminUsers(token: String) async throws -> AdminUsersResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/users"))
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(AdminPremiumResponse.self, from: data))?.error
            throw AdminAPIError.server(message ?? "HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(AdminUsersResponse.self, from: data)
    }

    @discardableResult
    static func adminSetRole(
        token: String,
        code: String,
        role: String,
        note: String? = nil,
        notifyMail: Bool = true,
        notifyPopup: Bool = true
    ) async throws -> AdminPremiumResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/licenses/\(code)"))
        request.httpMethod = "PUT"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = [
            "role": role,
            "notifyMail": notifyMail,
            "notifyPopup": notifyPopup,
            "notify": notifyMail || notifyPopup
        ]
        if let note { body["note"] = note }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let payload = try JSONDecoder().decode(AdminPremiumResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(payload.error ?? "HTTP \(http.statusCode)")
        }
        return payload
    }

    /// Toggle stackable AS Staff flag without changing role / premium.
    @discardableResult
    static func adminSetStaff(
        token: String,
        code: String,
        staff: Bool,
        notifyMail: Bool = true,
        notifyPopup: Bool = true
    ) async throws -> AdminPremiumResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/licenses/\(code)"))
        request.httpMethod = "PUT"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "staff": staff,
            "notifyMail": notifyMail,
            "notifyPopup": notifyPopup,
            "notify": notifyMail || notifyPopup
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let payload = try JSONDecoder().decode(AdminPremiumResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(payload.error ?? "HTTP \(http.statusCode)")
        }
        return payload
    }

    /// Grant timed / lifetime premium by AS License code or bound Apple ID email.
    @discardableResult
    static func adminGrantPremium(
        token: String,
        code: String? = nil,
        email: String? = nil,
        amount: Int? = nil,
        unit: String? = nil,
        lifetime: Bool = false,
        revoke: Bool = false,
        notifyMail: Bool = true,
        notifyPopup: Bool = true
    ) async throws -> AdminPremiumResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/premium"))
        request.httpMethod = "PUT"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        var body: [String: Any] = [
            "notifyMail": notifyMail,
            "notifyPopup": notifyPopup,
            "notify": notifyMail || notifyPopup
        ]
        if let code, !code.isEmpty { body["code"] = code }
        if let email, !email.isEmpty { body["email"] = email }
        if revoke {
            body["premium"] = false
        } else if lifetime {
            body["lifetime"] = true
        } else if let amount, let unit {
            body["amount"] = amount
            body["unit"] = unit
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let payload = try JSONDecoder().decode(AdminPremiumResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(payload.error ?? "HTTP \(http.statusCode)")
        }
        return payload
    }

    @discardableResult
    static func adminSetBan(
        token: String,
        code: String,
        banned: Bool,
        reason: String? = nil
    ) async throws -> AdminPremiumResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/licenses/\(code)/ban"))
        request.httpMethod = "PUT"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = ["banned": banned]
        if let reason, !reason.isEmpty { body["reason"] = reason }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let payload = try JSONDecoder().decode(AdminPremiumResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(payload.error ?? "HTTP \(http.statusCode)")
        }
        return payload
    }

    /// Permanently remove an AS License install from the census (install + role + Apple IDs + certs).
    @discardableResult
    static func adminDeleteAccount(
        token: String,
        code: String
    ) async throws -> AdminPremiumResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/users/\(code)"))
        request.httpMethod = "DELETE"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let payload = (try? JSONDecoder().decode(AdminPremiumResponse.self, from: data))
            ?? AdminPremiumResponse(
                ok: (200...299).contains(http.statusCode),
                code: code,
                role: nil,
                staff: nil,
                premium: nil,
                premiumLifetime: nil,
                premiumExpiresAt: nil,
                remainingSeconds: nil,
                banned: nil,
                banReason: nil,
                features: nil,
                featureOverrides: nil,
                error: nil
            )
        guard (200...299).contains(http.statusCode) else {
            let message = payload.error
                ?? (try? JSONSerialization.jsonObject(with: data) as? [String: Any]).flatMap { $0["message"] as? String }
                ?? "HTTP \(http.statusCode)"
            throw AdminAPIError.server(message)
        }
        return payload
    }

    @discardableResult
    static func adminSetFeatures(
        token: String,
        code: String,
        features: [String: Bool]? = nil,
        reset: Bool = false
    ) async throws -> AdminPremiumResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/licenses/\(code)/features"))
        request.httpMethod = "PUT"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = [:]
        if reset {
            body["reset"] = true
        } else if let features {
            body["features"] = features
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let payload = try JSONDecoder().decode(AdminPremiumResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(payload.error ?? "HTTP \(http.statusCode)")
        }
        return payload
    }

    static func adminRetentionMetrics(token: String) async throws -> RetentionMetrics {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/metrics/retention"))
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(AdminPremiumResponse.self, from: data))?.error
            throw AdminAPIError.server(message ?? "HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(RetentionMetrics.self, from: data)
    }

    // MARK: - Platform (people / policies / grants / jobs / funnel)

    struct FunnelStage: Decodable, Identifiable {
        var id: String { stageID ?? label ?? "\(count ?? 0)" }
        let stageID: String?
        let label: String?
        let count: Int?
        let dropOff: Int?
        let rate: Double?

        enum CodingKeys: String, CodingKey {
            case stageID = "id"
            case label, count, dropOff, rate
        }
    }

    struct FunnelMetrics: Decodable {
        let ok: Bool?
        let generatedAt: String?
        let stages: [FunnelStage]?
    }

    struct PolicyPack: Decodable, Identifiable {
        var id: String { policyID ?? name ?? UUID().uuidString }
        let policyID: String?
        let name: String?
        let active: Bool?
        let live: Bool?
        let expired: Bool?
        let startsAt: String?
        let expiresAt: String?
        let features: FeatureFlags?
        let note: String?

        enum CodingKeys: String, CodingKey {
            case policyID = "id"
            case name, active, live, expired, startsAt, expiresAt, features, note
        }

        var isLive: Bool { live == true || (active == true && expired != true) }
    }

    struct PoliciesResponse: Decodable {
        let ok: Bool?
        let count: Int?
        let items: [PolicyPack]?
        let keys: [String]?
    }

    struct PersonCluster: Decodable, Identifiable {
        var id: String { clusterID ?? key ?? UUID().uuidString }
        let clusterID: String?
        let kind: String?
        let key: String?
        let codeCount: Int?
        let codes: [String]?

        enum CodingKeys: String, CodingKey {
            case clusterID = "id"
            case kind, key, codeCount, codes
        }
    }

    struct PeopleResponse: Decodable {
        let ok: Bool?
        let count: Int?
        let people: [PersonCluster]?
        let ipClusters: [PersonCluster]?
    }

    struct GrantToken: Decodable, Identifiable {
        var id: String { grantID ?? token ?? UUID().uuidString }
        let grantID: String?
        let token: String?
        let amount: Int?
        let unit: String?
        let lifetime: Bool?
        let maxUses: Int?
        let used: Int?
        let expiresAt: String?
        let note: String?

        enum CodingKeys: String, CodingKey {
            case grantID = "id"
            case token, amount, unit, lifetime, maxUses, used, expiresAt, note
        }
    }

    struct GrantCreateResponse: Decodable {
        let ok: Bool?
        let grant: GrantToken?
        let error: String?
    }

    struct JobRecord: Decodable, Identifiable {
        var id: String { jobID ?? UUID().uuidString }
        let jobID: String?
        let code: String?
        let type: String?
        let status: String?
        let phase: String?
        let error: String?
        let createdAt: String?
        let updatedAt: String?

        enum CodingKeys: String, CodingKey {
            case jobID = "id"
            case code, type, status, phase, error, createdAt, updatedAt
        }
    }

    struct JobResponse: Decodable {
        let ok: Bool?
        let job: JobRecord?
        let checkpoint: [String: AnyCodableValue]?
        let error: String?
    }

    /// Minimal Any-compatible JSON leaf for job checkpoints.
    enum AnyCodableValue: Decodable {
        case string(String)
        case int(Int)
        case double(Double)
        case bool(Bool)
        case null

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .null; return }
            if let v = try? c.decode(Bool.self) { self = .bool(v); return }
            if let v = try? c.decode(Int.self) { self = .int(v); return }
            if let v = try? c.decode(Double.self) { self = .double(v); return }
            if let v = try? c.decode(String.self) { self = .string(v); return }
            self = .null
        }
    }

    private static func adminGET<T: Decodable>(_ path: String, token: String, as type: T.Type) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(AdminPremiumResponse.self, from: data))?.error
            throw AdminAPIError.server(message ?? "HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func adminFunnelMetrics(token: String) async throws -> FunnelMetrics {
        try await adminGET("admin/metrics/funnel", token: token, as: FunnelMetrics.self)
    }

    static func adminPeople(token: String) async throws -> PeopleResponse {
        try await adminGET("admin/people", token: token, as: PeopleResponse.self)
    }

    static func adminPolicies(token: String) async throws -> PoliciesResponse {
        try await adminGET("admin/policies", token: token, as: PoliciesResponse.self)
    }

    @discardableResult
    static func adminUpsertPolicy(
        token: String,
        id: String,
        name: String,
        active: Bool,
        features: [String: Bool],
        applyAll: Bool = false,
        roles: [String] = [],
        durationHours: Double? = nil,
        expiresAt: String? = nil,
        clearExpiry: Bool = false
    ) async throws -> AdminPremiumResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/policies/\(id)"))
        request.httpMethod = "PUT"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = [
            "id": id,
            "name": name,
            "active": active,
            "features": features,
            "applyTo": [
                "all": applyAll,
                "roles": roles
            ]
        ]
        if let durationHours {
            body["durationHours"] = durationHours
        } else if clearExpiry {
            body["expiresAt"] = NSNull()
        } else if let expiresAt {
            body["expiresAt"] = expiresAt
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        // Server returns { ok, policy, count } — treat HTTP success as enough.
        if !(200...299).contains(http.statusCode) {
            let message = (try? JSONDecoder().decode(AdminPremiumResponse.self, from: data))?.error
            throw AdminAPIError.server(message ?? "HTTP \(http.statusCode)")
        }
        return AdminPremiumResponse(
            ok: true,
            code: nil,
            role: nil,
            staff: nil,
            premium: nil,
            premiumLifetime: nil,
            premiumExpiresAt: nil,
            remainingSeconds: nil,
            banned: nil,
            banReason: nil,
            features: nil,
            featureOverrides: nil,
            error: nil
        )
    }

    @discardableResult
    static func adminBulkFeatures(
        token: String,
        codes: [String]? = nil,
        all: Bool = false,
        features: [String: Bool]
    ) async throws -> AdminPremiumResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/features/bulk"))
        request.httpMethod = "PUT"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = ["features": features]
        if all { body["all"] = true }
        if let codes { body["codes"] = codes }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let payload = try JSONDecoder().decode(AdminPremiumResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(payload.error ?? "HTTP \(http.statusCode)")
        }
        return payload
    }

    struct AdminMailReply: Codable, Identifiable {
        var id: String
        var code: String?
        var body: String?
        var createdAt: String?
        var vendorID: String?
        var from: String?
        var admin: Bool?
        var isAdmin: Bool { admin == true }
    }

    struct AdminMailMessage: Codable, Identifiable {
        var id: String
        var subject: String?
        var body: String?
        var from: String?
        var createdAt: String?
        var audience: String?
        var codes: [String]?
        var vendorIDs: [String]?
        var roles: [String]?
        var allowReply: Bool?
        var replyCount: Int?
        var replies: [AdminMailReply]?
    }

    struct AdminMailListResponse: Codable {
        var ok: Bool?
        var count: Int?
        var messages: [AdminMailMessage]?
        var error: String?
    }

    struct AdminMailSendResponse: Codable {
        var ok: Bool?
        var message: AdminMailMessage?
        var total: Int?
        var error: String?
    }

    static func adminListMail(token: String) async throws -> AdminMailListResponse {
        try await adminGET("admin/mail", token: token, as: AdminMailListResponse.self)
    }

    @discardableResult
    static func adminReplyMail(
        token: String,
        messageId: String,
        body: String,
        code: String? = nil,
        from: String = "AirShare"
    ) async throws -> AdminMailSendResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/mail/\(messageId)/reply"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var payload: [String: Any] = [
            "body": body,
            "from": from
        ]
        if let code, !code.isEmpty {
            payload["code"] = code.uppercased()
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let decoded = try JSONDecoder().decode(AdminMailSendResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(decoded.error ?? "HTTP \(http.statusCode)")
        }
        return decoded
    }

    @discardableResult
    static func adminSendMail(
        token: String,
        subject: String,
        body: String,
        codes: [String] = [],
        roles: [String] = [],
        vendorIDs: [String] = [],
        allowReply: Bool = true,
        withPopup: Bool = false,
        templateId: String? = nil,
        from: String = "AirShare"
    ) async throws -> AdminMailSendResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/mail"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var payload: [String: Any] = [
            "subject": subject,
            "body": body,
            "from": from,
            "allowReply": allowReply,
            "popup": withPopup
        ]
        if let templateId, !templateId.isEmpty { payload["templateId"] = templateId }
        if !codes.isEmpty { payload["codes"] = codes }
        if !roles.isEmpty { payload["roles"] = roles }
        if !vendorIDs.isEmpty { payload["vendorIDs"] = vendorIDs }
        if codes.isEmpty && roles.isEmpty && vendorIDs.isEmpty {
            payload["audience"] = "all"
        } else {
            payload["audience"] = "targeted"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let decoded = try JSONDecoder().decode(AdminMailSendResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(decoded.error ?? "HTTP \(http.statusCode)")
        }
        return decoded
    }

    static func adminCreateGrant(
        token: String,
        amount: Int?,
        unit: String?,
        lifetime: Bool,
        maxUses: Int = 1,
        note: String? = nil
    ) async throws -> GrantCreateResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/grants"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = ["maxUses": maxUses]
        if lifetime {
            body["lifetime"] = true
        } else if let amount, let unit {
            body["amount"] = amount
            body["unit"] = unit
        }
        if let note { body["note"] = note }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let payload = try JSONDecoder().decode(GrantCreateResponse.self, from: data)
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server(payload.error ?? "HTTP \(http.statusCode)")
        }
        return payload
    }

    static func createJob(
        code: String,
        type: String,
        phase: String = "started",
        checkpoint: [String: Any] = [:],
        meta: [String: Any] = [:]
    ) async -> JobRecord? {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/jobs"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        let body: [String: Any] = [
            "code": code,
            "type": type,
            "phase": phase,
            "checkpoint": checkpoint,
            "meta": meta
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(JobResponse.self, from: data).job
        } catch {
            return nil
        }
    }

    static func fetchJob(id: String) async -> JobRecord? {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/jobs/\(id)"))
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(JobResponse.self, from: data).job
        } catch {
            return nil
        }
    }

    struct PendingDecryptMeta: Decodable {
        var adamId: String?
        var bundleId: String?
        var trackName: String?
        var versionString: String?
        var versionId: String?
        var artworkUrl: String?
    }

    struct PendingDecryptJob: Decodable, Identifiable {
        var id: String
        var type: String?
        var status: String?
        var phase: String?
        var source: String?
        var meta: PendingDecryptMeta?
        var createdAt: String?
        var updatedAt: String?
    }

    struct PendingJobsResponse: Decodable {
        var ok: Bool?
        var items: [PendingDecryptJob]?
    }

    static func fetchPendingJobs(code: String) async -> [PendingDecryptJob]? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/pending"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "code", value: code)]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(PendingJobsResponse.self, from: data).items
        } catch {
            return nil
        }
    }

    // MARK: - Phone worker API

    struct WorkerState: Decodable {
        var online: Bool?
        var armed: Bool?
        var busy: Bool?
        var status: String?
        var link: String?
        var jobId: String?
        var lastBeatAt: String?
        var systemVersion: String?
        var version: String?
        var build: String?
        var beatCount: Int?
    }

    struct WorkerHeartbeatResponse: Decodable {
        var ok: Bool?
        var worker: WorkerState?
        var pendingCount: Int?
        var nextJobId: String?
        var pollHintMs: Int?
        var onlineWindowMs: Int?
    }

    /// Keep the website decrypt worker visible to decrypt.team / admin capacity APIs.
    @discardableResult
    static func workerHeartbeat(
        code: String,
        armed: Bool,
        busy: Bool,
        status: String? = nil,
        link: String? = nil,
        jobId: String? = nil
    ) async -> WorkerHeartbeatResponse? {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/worker/heartbeat"))
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        let info = Bundle.main.infoDictionary
        var body: [String: Any] = [
            "code": code,
            "armed": armed,
            "busy": busy,
            "systemVersion": UIDevice.current.systemVersion,
            "version": info?["CFBundleShortVersionString"] as? String ?? "",
            "build": info?["CFBundleVersion"] as? String ?? ""
        ]
        if let status { body["status"] = status }
        if let link { body["link"] = link }
        if let jobId { body["jobId"] = jobId }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(WorkerHeartbeatResponse.self, from: data)
        } catch {
            return nil
        }
    }

    /// Long-lived SSE wake channel for pending website decrypt jobs.
    /// Calls `onWake` whenever the server pushes a pending snapshot (or keepalive reconnect).
    /// Returns when the stream ends or throws — caller should reconnect.
    static func listenPendingJobWake(
        code: String,
        onWake: @escaping @MainActor (_ items: [PendingDecryptJob]) async -> Void
    ) async {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/pending/stream"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "code", value: code)]
        guard let url = components?.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        // Stay open for hours; URLSession still renews TCP with idle pings from the server.
        request.timeoutInterval = 60 * 60 * 6
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60 * 60 * 6
        config.timeoutIntervalForResource = 60 * 60 * 12
        config.waitsForConnectivity = true
        config.networkServiceType = .responsiveData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return }
            var dataBuf = ""
            for try await line in bytes.lines {
                if Task.isCancelled { return }
                if line.hasPrefix(":") {
                    // comment / keepalive
                    continue
                }
                if line.hasPrefix("data:") {
                    let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    dataBuf = raw
                    // SSE events end at blank line; many servers send one-line events — flush now.
                    if let payload = dataBuf.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                       obj["ok"] as? Bool == true {
                        let count = (obj["count"] as? Int) ?? 0
                        let wake = (obj["wake"] as? Bool) ?? (count > 0)
                        if wake || count > 0 {
                            // Prefer decoding items when present; otherwise just signal a tick.
                            var items: [PendingDecryptJob] = []
                            if let arr = obj["items"],
                               let itemData = try? JSONSerialization.data(withJSONObject: arr),
                               let decoded = try? JSONDecoder().decode([PendingDecryptJob].self, from: itemData) {
                                items = decoded
                            }
                            await onWake(items)
                        }
                    }
                    dataBuf = ""
                }
            }
        } catch {
            // Caller reconnects.
        }
    }

    @discardableResult
    static func claimJob(id: String, code: String) async -> JobRecord? {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/jobs/\(id)/claim"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["code": code])
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(JobResponse.self, from: data).job
        } catch {
            return nil
        }
    }

    @discardableResult
    static func patchJob(
        id: String,
        phase: String? = nil,
        status: String? = nil,
        checkpoint: [String: Any]? = nil,
        error: String? = nil,
        meta: [String: Any]? = nil
    ) async -> JobRecord? {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/jobs/\(id)"))
        request.httpMethod = "PATCH"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = [:]
        if let phase { body["phase"] = phase }
        if let status { body["status"] = status }
        if let checkpoint { body["checkpoint"] = checkpoint }
        if let error { body["error"] = error }
        if let meta { body["meta"] = meta }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(JobResponse.self, from: data).job
        } catch {
            return nil
        }
    }

    /// Dedicated upload session — responsive QoS + parallel host slots for chunk / S3 PUTs.
    private static let artifactUploadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 3600
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        config.networkServiceType = .responsiveData
        config.httpMaximumConnectionsPerHost = 8
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config)
    }()

    private static let artifactOneshotMax = 80 * 1024 * 1024
    private static let artifactChunkBytes = 32 * 1024 * 1024
    private static let artifactParallel = 4

    private struct ArtifactPresignResponse: Decodable {
        var ok: Bool?
        var direct: Bool?
        var uploadUrl: String?
        var method: String?
        var storageKey: String?
        var oneshotMaxBytes: Int?
        var chunkBytes: Int?
        var parallel: Int?
        var s3: Bool?
        var headers: [String: String]?
    }

    /// Upload decrypted IPA: prefer S3/R2 presign when configured, else one-shot (<80 MiB)
    /// or parallel ~32 MiB chunks through the VPS.
    static func uploadJobArtifact(
        id: String,
        code: String,
        fileURL: URL,
        fileName: String
    ) async -> Bool {
        guard
            let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
            let fileSizeNumber = attrs[.size] as? NSNumber
        else { return false }
        let fileSize = fileSizeNumber.intValue
        guard fileSize >= 0 else { return false }

        if await uploadJobArtifactViaS3(
            id: id,
            code: code,
            fileURL: fileURL,
            fileName: fileName,
            fileSize: fileSize
        ) {
            return true
        }

        if fileSize <= artifactOneshotMax {
            return await uploadJobArtifactDirect(
                id: id,
                code: code,
                fileURL: fileURL,
                fileName: fileName,
                chunk: nil,
                index: nil,
                total: nil
            )
        }

        let chunkSize = artifactChunkBytes
        let totalChunks = max(1, Int(ceil(Double(max(fileSize, 1)) / Double(chunkSize))))
        let parallel = max(1, min(artifactParallel, totalChunks))
        guard let reader = FileChunkReader(url: fileURL, chunkSize: chunkSize, fileSize: fileSize) else {
            return false
        }

        var nextIndex = 0
        var failures = 0
        await withTaskGroup(of: Bool.self) { group in
            func enqueue(_ index: Int) {
                group.addTask {
                    guard let slice = reader.chunk(at: index) else { return false }
                    for attempt in 0..<4 {
                        let ok = await uploadJobArtifactDirect(
                            id: id,
                            code: code,
                            fileURL: nil,
                            fileName: fileName,
                            chunk: slice,
                            index: index,
                            total: totalChunks
                        )
                        if ok { return true }
                        let delay = UInt64((attempt + 1) * 800_000_000)
                        try? await Task.sleep(nanoseconds: delay)
                    }
                    return false
                }
            }

            while nextIndex < totalChunks && nextIndex < parallel {
                enqueue(nextIndex)
                nextIndex += 1
            }
            while let ok = await group.next() {
                if !ok {
                    failures += 1
                    group.cancelAll()
                    break
                }
                if failures == 0, nextIndex < totalChunks {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }
        }
        return failures == 0
    }

    /// Thread-safe random-access reader for parallel chunk uploads.
    private final class FileChunkReader: @unchecked Sendable {
        private let handle: FileHandle
        private let chunkSize: Int
        private let fileSize: Int
        private let lock = NSLock()

        init?(url: URL, chunkSize: Int, fileSize: Int) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            self.handle = handle
            self.chunkSize = max(1, chunkSize)
            self.fileSize = max(0, fileSize)
        }

        deinit {
            try? handle.close()
        }

        func chunk(at index: Int) -> Data? {
            lock.lock()
            defer { lock.unlock() }
            let start = UInt64(index) * UInt64(chunkSize)
            if fileSize == 0 {
                return index == 0 ? Data() : nil
            }
            guard start < UInt64(fileSize) else { return nil }
            do {
                try handle.seek(toOffset: start)
                let data = try handle.read(upToCount: chunkSize) ?? Data()
                return data
            } catch {
                return nil
            }
        }
    }

    /// Returns true when S3 upload + complete succeeded; false to fall back to direct.
    private static func uploadJobArtifactViaS3(
        id: String,
        code: String,
        fileURL: URL,
        fileName: String,
        fileSize: Int
    ) async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/jobs/\(id)/artifact/presign"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "code": code,
            "fileName": fileName,
            "fileBytes": fileSize
        ])
        let presign: ArtifactPresignResponse
        do {
            let (data, response) = try await artifactUploadSession.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
            presign = try JSONDecoder().decode(ArtifactPresignResponse.self, from: data)
        } catch {
            return false
        }
        guard presign.direct != true,
              let uploadUrl = presign.uploadUrl.flatMap(URL.init(string:)),
              let storageKey = presign.storageKey,
              !storageKey.isEmpty
        else {
            return false
        }

        var put = URLRequest(url: uploadUrl)
        put.httpMethod = (presign.method ?? "PUT").uppercased()
        put.timeoutInterval = 3600
        put.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        if let headers = presign.headers {
            for (k, v) in headers where k.lowercased() != "content-type" {
                put.setValue(v, forHTTPHeaderField: k)
            }
        }
        do {
            let (_, putResponse) = try await artifactUploadSession.upload(for: put, fromFile: fileURL)
            guard let http = putResponse as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
        } catch {
            return false
        }

        var complete = URLRequest(url: baseURL.appendingPathComponent("v1/jobs/\(id)/artifact/complete"))
        complete.httpMethod = "POST"
        complete.timeoutInterval = 60
        complete.setValue("application/json", forHTTPHeaderField: "Content-Type")
        complete.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &complete, code: code)
        complete.httpBody = try? JSONSerialization.data(withJSONObject: [
            "code": code,
            "storageKey": storageKey,
            "fileName": fileName,
            "fileBytes": fileSize
        ])
        do {
            let (_, response) = try await artifactUploadSession.data(for: complete)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
            return true
        } catch {
            return false
        }
    }

    private static func uploadJobArtifactDirect(
        id: String,
        code: String,
        fileURL: URL?,
        fileName: String,
        chunk: Data?,
        index: Int?,
        total: Int?
    ) async -> Bool {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/\(id)/artifact"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "fileName", value: fileName)
        ]
        guard let url = components?.url else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(fileName, forHTTPHeaderField: "X-AS-Filename")
        if let index, let total {
            request.setValue(String(index), forHTTPHeaderField: "X-AS-Chunk-Index")
            request.setValue(String(total), forHTTPHeaderField: "X-AS-Chunk-Total")
        }
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        do {
            let data: Data
            let response: URLResponse
            if let chunk {
                request.setValue(String(chunk.count), forHTTPHeaderField: "Content-Length")
                (data, response) = try await artifactUploadSession.upload(for: request, from: chunk)
            } else if let fileURL {
                (data, response) = try await artifactUploadSession.upload(for: request, fromFile: fileURL)
            } else {
                return false
            }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                #if DEBUG
                if let body = String(data: data, encoding: .utf8) {
                    print("artifact upload failed: \(body)")
                }
                #endif
                return false
            }
            return true
        } catch {
            return false
        }
    }

    static func resumeJob(id: String) async -> JobResponse? {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/jobs/\(id)/resume"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(JobResponse.self, from: data)
        } catch {
            return nil
        }
    }
}
