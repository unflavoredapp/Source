import Foundation
import Network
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

    struct DeviceAction: Decodable, Identifiable, Equatable {
        let id: String
        let type: String?
        let title: String?
        let body: String?
        let url: String?
        let jobId: String?
        let createdAt: String?
        let ackedAt: String?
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
        /// Admin-queued device actions (force_update / popup / retry_job).
        let actions: [DeviceAction]?
        let actionCount: Int?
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
        let worker: WorkerState?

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
        notifyMail: Bool = false,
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
        notifyMail: Bool = false,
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
        notifyMail: Bool = false,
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

    // MARK: - XIP (Telegram store bot)

    struct XipBotInfo: Decodable {
        var id: Int64?
        var username: String?
        var firstName: String?
        var startedAt: String?
        var lastPollAt: String?
        var lastActivityAt: String?
        var active: Bool?
    }

    struct XipTotals: Decodable {
        var messages: Int?
        var downloads: Int?
        var successes: Int?
        var failures: Int?
        var users: Int?
    }

    struct XipChat: Decodable, Identifiable {
        var chatId: Int64?
        var username: String?
        var firstName: String?
        var lastName: String?
        var uses: Int?
        var downloads: Int?
        var successes: Int?
        var failures: Int?
        var firstSeenAt: String?
        var lastSeenAt: String?
        var lastText: String?

        var id: String {
            if let chatId { return String(chatId) }
            if let username, !username.isEmpty { return username }
            return "unknown"
        }

        var displayName: String {
            if let username, !username.isEmpty { return "@\(username)" }
            let name = [firstName, lastName].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            if !name.isEmpty { return name }
            if let chatId { return "chat \(chatId)" }
            return "Unknown"
        }
    }

    struct XipEvent: Decodable, Identifiable {
        var at: String?
        var kind: String?
        var chatId: Int64?
        var username: String?
        var adam: String?
        var text: String?

        var id: String {
            "\(at ?? "")|\(kind ?? "")|\(chatId.map(String.init) ?? "")|\(text ?? "")"
        }
    }

    struct XipStatsResponse: Decodable {
        var ok: Bool?
        var updatedAt: String?
        var bot: XipBotInfo?
        var totals: XipTotals?
        var chats: [XipChat]?
        var events: [XipEvent]?
    }

    static func adminXipStats(token: String) async throws -> XipStatsResponse {
        try await adminGET("admin/xip", token: token, as: XipStatsResponse.self)
    }

    // MARK: - Telegram Premium connect

    struct TelegramConnectStatus: Decodable {
        var ok: Bool?
        var authorized: Bool?
        var status: String?
        var apiIdSet: Bool?
        var apiHashSet: Bool?
        var channel: String?
        var phoneMasked: String?
        var premium: Bool?
        var username: String?
        var userId: Int64?
        var pendingCode: Bool?
        var error: String?
    }

    struct TelegramConnectResponse: Decodable {
        var ok: Bool?
        var status: String?
        var phoneMasked: String?
        var username: String?
        var premium: Bool?
        var userId: Int64?
        var error: String?
        var message: String?
    }

    static func adminTelegramStatus(token: String) async throws -> TelegramConnectStatus {
        try await adminGET("admin/telegram/status", token: token, as: TelegramConnectStatus.self)
    }

    @discardableResult
    static func adminTelegramConnect(
        token: String,
        apiId: Int,
        apiHash: String,
        phone: String,
        channel: String
    ) async throws -> TelegramConnectResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/telegram/connect"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "apiId": apiId,
            "apiHash": apiHash,
            "phone": phone,
            "channel": channel
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let decoded = try JSONDecoder().decode(TelegramConnectResponse.self, from: data)
        if !(200...299).contains(http.statusCode), decoded.ok != true {
            throw AdminAPIError.server(decoded.error ?? decoded.message ?? "HTTP \(http.statusCode)")
        }
        return decoded
    }

    @discardableResult
    static func adminTelegramCode(
        token: String,
        code: String,
        password: String = ""
    ) async throws -> TelegramConnectResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/telegram/code"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = [:]
        if !code.isEmpty { body["code"] = code }
        if !password.isEmpty { body["password"] = password }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        let decoded = try JSONDecoder().decode(TelegramConnectResponse.self, from: data)
        if !(200...299).contains(http.statusCode), decoded.ok != true {
            throw AdminAPIError.server(decoded.error ?? decoded.message ?? "HTTP \(http.statusCode)")
        }
        return decoded
    }

    @discardableResult
    static func adminTelegramDisconnect(token: String) async throws -> TelegramConnectResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent("admin/telegram/disconnect"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = Data("{}".utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AdminAPIError.badResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw AdminAPIError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            throw AdminAPIError.server("HTTP \(http.statusCode)")
        }
        return (try? JSONDecoder().decode(TelegramConnectResponse.self, from: data))
            ?? TelegramConnectResponse(ok: true, status: "disconnected", phoneMasked: nil, username: nil, premium: nil, userId: nil, error: nil, message: nil)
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
        var platform: String?
        var artworkUrl: String?
        /// Absolute URL for a VPS-hosted encrypted IPA (phone decrypt-only).
        var encryptedIpaUrl: String?
        /// Relative API path such as `/v1/jobs/<id>/encrypted`.
        var encryptedPath: String?
        var encryptedReady: Bool?
        var vpsOwned: Bool?
        /// ``appstorectl`` → jailbreak install+export; VPS Library pull (no VPS encrypted IPA).
        var decryptVia: String?
        var testflightInvite: String?
        var libraryPath: String?
        var fileName: String?
        var fileBytes: Int?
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

    static func fetchDeviceActions(code: String) async -> [DeviceAction]? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/actions"),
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
            struct ActionsResponse: Decodable {
                let items: [DeviceAction]?
            }
            return try JSONDecoder().decode(ActionsResponse.self, from: data).items
        } catch {
            return nil
        }
    }

    @discardableResult
    static func ackDeviceAction(id: String, code: String) async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/actions/\(id)/ack"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["code": code])
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200...299).contains(http.statusCode)
        } catch {
            return false
        }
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
        var battery: Int?
        var lowPower: Bool?
        var appState: String?
        var freeDiskMB: Int?
    }

    struct WorkerHeartbeatResponse: Decodable {
        var ok: Bool?
        var worker: WorkerState?
        var pendingCount: Int?
        var nextJobId: String?
        var pollHintMs: Int?
        var onlineWindowMs: Int?
        var actions: [DeviceAction]?
        var actionCount: Int?
    }

    private static func appStateLabel() -> String {
        switch UIApplication.shared.applicationState {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }

    private static func freeDiskMegabytes() -> Int? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let bytes = values.volumeAvailableCapacityForImportantUsage else {
            return nil
        }
        return Int(bytes / 1_048_576)
    }

    /// Keep the website decrypt worker visible to fairdump.com capacity APIs.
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
        UIDevice.current.isBatteryMonitoringEnabled = true
        let battery = UIDevice.current.batteryLevel
        var body: [String: Any] = [
            "code": code,
            "armed": armed,
            "busy": busy,
            "systemVersion": UIDevice.current.systemVersion,
            "version": info?["CFBundleShortVersionString"] as? String ?? "",
            "build": info?["CFBundleVersion"] as? String ?? "",
            "lowPower": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "appState": appStateLabel()
        ]
        if battery >= 0 {
            body["battery"] = Int((battery * 100).rounded())
        }
        if let freeMB = freeDiskMegabytes() {
            body["freeDiskMB"] = freeMB
        }
        if let status { body["status"] = status }
        if let link { body["link"] = link }
        // Always send jobId so idle beats clear a finished job (omit → stale Active job on /worker).
        body["jobId"] = jobId ?? ""
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return try JSONDecoder().decode(WorkerHeartbeatResponse.self, from: data)
        } catch {
            return nil
        }
    }

    /// Long-lived SSE wake channel for pending website decrypt jobs + admin device actions.
    /// Calls `onWake` whenever the server pushes a pending snapshot (or keepalive reconnect).
    /// Returns when the stream ends or throws — caller should reconnect.
    static func listenPendingJobWake(
        code: String,
        onWake: @escaping @MainActor (_ items: [PendingDecryptJob]) async -> Void,
        onActions: (@MainActor (_ actions: [DeviceAction]) async -> Void)? = nil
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
                        if let onActions,
                           let arr = obj["actions"] as? [Any],
                           JSONSerialization.isValidJSONObject(arr),
                           let actionData = try? JSONSerialization.data(withJSONObject: arr),
                           let decoded = try? JSONDecoder().decode([DeviceAction].self, from: actionData),
                           !decoded.isEmpty {
                            await onActions(decoded)
                        } else if let onActions,
                                  let single = obj["action"] as? [String: Any],
                                  JSONSerialization.isValidJSONObject(single),
                                  let actionData = try? JSONSerialization.data(withJSONObject: single),
                                  let decoded = try? JSONDecoder().decode(DeviceAction.self, from: actionData) {
                            await onActions([decoded])
                        }
                        let count = (obj["count"] as? Int) ?? 0
                        let wake = (obj["wake"] as? Bool) ?? (count > 0)
                        let reason = (obj["reason"] as? String) ?? ""
                        if wake || count > 0 || reason == "device_action" {
                            // Prefer decoding items when present; otherwise just signal a tick.
                            var items: [PendingDecryptJob] = []
                            if let arr = obj["items"] as? [Any],
                               JSONSerialization.isValidJSONObject(arr),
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
    /// Arm the VPS Library pull gate (`action=stream`). Idempotent with the bot's request-pull.
    static func requestPull(id: String, code: String) async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/jobs/\(id)/request-pull"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        request.httpBody = Data("{}".utf8)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if (obj?["action"] as? String) == "stream" { return true }
            return (obj?["ok"] as? Bool) == true
        } catch {
            return false
        }
    }

    struct LibraryPullCommand {
        let action: String
        let offset: Int
        let length: Int
        let fileBytes: Int
    }

    /// Offer the decrypted Library IPA. The VPS then asks for byte ranges.
    static func offerLibraryIPA(
        id: String,
        code: String,
        libraryPath: String,
        fileName: String,
        fileBytes: Int64
    ) async -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/jobs/\(id)/library-offer"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        let offer: [String: Any] = [
            "code": code,
            "libraryPath": libraryPath,
            "fileName": fileName,
            "fileBytes": NSNumber(value: fileBytes)
        ]
        guard JSONSerialization.isValidJSONObject(offer) else { return false }
        request.httpBody = try? JSONSerialization.data(withJSONObject: offer)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return false }
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            return (obj?["ok"] as? Bool) == true
        } catch {
            return false
        }
    }

    static func nextLibraryPull(id: String, code: String) async -> LibraryPullCommand? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/\(id)/library-pull"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "code", value: code)]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let action = (obj?["action"] as? String) ?? ""
            return LibraryPullCommand(
                action: action,
                offset: (obj?["offset"] as? Int) ?? Int((obj?["offset"] as? Double) ?? 0),
                length: (obj?["length"] as? Int) ?? Int((obj?["length"] as? Double) ?? 0),
                fileBytes: (obj?["fileBytes"] as? Int) ?? Int((obj?["fileBytes"] as? Double) ?? 0)
            )
        } catch {
            return nil
        }
    }

    static func sendLibraryChunk(
        id: String,
        code: String,
        fileURL: URL,
        offset: Int,
        length: Int
    ) async -> LibraryPullCommand? {
        guard length > 0, offset >= 0 else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
        } catch {
            return nil
        }
        let data = handle.readData(ofLength: length)
        guard data.count == length else { return nil }
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/\(id)/library-chunk"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "code", value: code)]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 180
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(offset), forHTTPHeaderField: "X-AS-File-Offset")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        do {
            let (body, response) = try await artifactUploadSession.upload(for: request, from: data)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            return LibraryPullCommand(
                action: (obj?["action"] as? String) ?? "",
                offset: (obj?["offset"] as? Int) ?? 0,
                length: (obj?["length"] as? Int) ?? 0,
                fileBytes: (obj?["fileBytes"] as? Int) ?? 0
            )
        } catch {
            return nil
        }
    }

    static func fetchLibraryServeJobs(code: String) async -> [PendingDecryptJob]? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/library-serve"),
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

    @discardableResult
    /// Long-poll until the VPS requests the decrypted IPA (`action=stream`).
    static func awaitVPSPull(id: String, code: String, timeoutMs: Int = 50_000) async -> String? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/\(id)/await-pull"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "timeoutMs", value: String(timeoutMs))
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = TimeInterval(timeoutMs) / 1000.0 + 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            return obj?["action"] as? String
        } catch {
            return nil
        }
    }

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

    /// Dedicated upload session — responsive QoS + enough parallel host slots for chunk posts.
    private static let artifactUploadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 180
        config.timeoutIntervalForResource = 3600
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        config.networkServiceType = .responsiveData
        // Headroom for adaptive concurrency up to 8 workers.
        config.httpMaximumConnectionsPerHost = 8
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config)
    }()

    private static let lastUploadMbpsKey = "APP.artifactUpload.lastMbps"

    private struct ArtifactByteHole: Decodable, Sendable {
        let start: Int
        let end: Int

        init(start: Int, end: Int) {
            self.start = start
            self.end = end
        }

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            start = try container.decode(Int.self)
            end = try container.decode(Int.self)
        }
    }

    private struct ArtifactChunkAck: Decodable {
        let ok: Bool?
        let already: Bool?
        let assembling: Bool?
        let downloadPath: String?
        let mode: String?
        let supportsSparse: Bool?
        let chunk: Int?
        let received: Int?
        let receivedIndexes: [Int]?
        let missing: [Int]?
        let total: Int?
        let bytes: Int?
        let ackBytes: Int?
        let uploadId: String?
        let chunkSize: Int?
        let segmentSize: Int?
        let fileSize: Int?
        let duplicate: Bool?
        let holes: [ArtifactByteHole]?
    }

    private struct ChunkUploadOutcome: Sendable {
        let index: Int
        let ok: Bool
        let elapsed: TimeInterval
        let byteCount: Int
        let ackBytes: Int
        let finished: Bool
    }

    private struct SparseSegmentOutcome: Sendable {
        let offset: Int
        let ok: Bool
        let elapsed: TimeInterval
        let byteCount: Int
        let ackBytes: Int
        let finished: Bool
    }

    /// Shared transfer selector — sparse or indexed; server verification/completion is identical.
    private enum ArtifactTransport: String {
        case sparse
        case chunked

        static func select(resume: ArtifactChunkAck?) -> ArtifactTransport {
            if resume?.mode == "chunked", resume?.receivedIndexes?.isEmpty == false {
                return .chunked
            }
            if resume?.mode == "sparse"
                || resume?.supportsSparse == true
                || resume?.mode == nil {
                return .sparse
            }
            return .chunked
        }
    }

    /// Upload decrypted IPA via one shared entry point.
    /// Transport (sparse/chunked) is selected here; VPS assemble+verify stays the same.
    /// Progress uses server-acknowledged bytes (`ackBytes`), not local send progress.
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
        let fileSize64 = fileSizeNumber.int64Value
        guard fileSize64 >= 0, fileSize64 <= Int64(Int.max) else { return false }
        let fileSize = Int(fileSize64)

        let resume = await fetchArtifactUploadStatus(id: id, code: code, totalHint: nil, fileSizeHint: fileSize)
        if resume?.already == true { return true }

        switch ArtifactTransport.select(resume: resume) {
        case .sparse:
            let sparseOK = await uploadJobArtifactSparse(
                id: id,
                code: code,
                fileURL: fileURL,
                fileName: fileName,
                fileSize: fileSize,
                resume: resume
            )
            if sparseOK { return true }
            // Fall back to indexed chunks on sparse transport failure.
            return await uploadJobArtifactChunked(
                id: id,
                code: code,
                fileURL: fileURL,
                fileName: fileName,
                fileSize: fileSize,
                resume: resume
            )
        case .chunked:
            return await uploadJobArtifactChunked(
                id: id,
                code: code,
                fileURL: fileURL,
                fileName: fileName,
                fileSize: fileSize,
                resume: resume
            )
        }
    }

    /// Offset-based segments (`X-AS-File-Offset`) — fewer round trips than index chunks.
    private static func uploadJobArtifactSparse(
        id: String,
        code: String,
        fileURL: URL,
        fileName: String,
        fileSize: Int,
        resume: ArtifactChunkAck?
    ) async -> Bool {
        var segmentSize = initialSparseSegmentSizeBytes(fileSize: fileSize)
        if let prior = resume?.segmentSize ?? resume?.chunkSize, prior > 0,
           resume?.mode == "sparse",
           resume?.fileSize == fileSize {
            segmentSize = prior
        }

        var holes: [(Int, Int)] = []
        if let remoteHoles = resume?.holes, resume?.mode == "sparse", resume?.fileSize == fileSize {
            holes = remoteHoles.map { ($0.start, $0.end) }.filter { $0.1 > $0.0 }
        }
        if holes.isEmpty {
            let ack = max(0, resume?.ackBytes ?? resume?.bytes ?? 0)
            if resume?.mode == "sparse", ack >= fileSize {
                let again = await fetchArtifactUploadStatus(id: id, code: code, totalHint: nil, fileSizeHint: fileSize)
                return again?.already == true
            }
            // Fresh sparse session (or unknown prior): upload the whole file.
            if ack > 0, ack < fileSize, resume?.mode == "sparse" {
                holes = [(ack, fileSize)]
            } else {
                holes = [(0, fileSize)]
            }
        }

        var queue: [(offset: Int, length: Int)] = []
        for (start, end) in holes.sorted(by: { $0.0 < $1.0 }) {
            var cursor = start
            while cursor < end {
                let length = min(segmentSize, end - cursor)
                queue.append((cursor, length))
                cursor += length
            }
        }
        if queue.isEmpty { return true }

        let maxConcurrency = 8
        let path = currentNetworkPath()
        let cellular = path?.isExpensive == true
            || path?.isConstrained == true
            || path?.usesInterfaceType(.cellular) == true
        let minConcurrency = cellular ? 2 : 4
        // Start wide — large segments used to never raise concurrency (wall time >10s).
        var concurrency = min(maxConcurrency, max(minConcurrency, queue.count))
        var ackBytes = max(0, resume?.ackBytes ?? resume?.bytes ?? 0)
        var recentMbps: [Double] = []
        if let stored = UserDefaults.standard.object(forKey: lastUploadMbpsKey) as? Double, stored > 0 {
            recentMbps.append(stored)
        }

        return await withTaskGroup(of: SparseSegmentOutcome.self) { group in
            var inFlight = 0
            var failed = false
            var pending = queue

            func enqueueNext() {
                guard !failed, !pending.isEmpty, inFlight < concurrency else { return }
                let next = pending.removeFirst()
                inFlight += 1
                let capturedSegment = segmentSize
                group.addTask {
                    await uploadJobArtifactSparseSegment(
                        id: id,
                        code: code,
                        fileName: fileName,
                        fileURL: fileURL,
                        fileSize: fileSize,
                        offset: next.offset,
                        length: next.length,
                        segmentSize: capturedSegment
                    )
                }
            }

            while inFlight < concurrency && !pending.isEmpty {
                enqueueNext()
            }

            for await outcome in group {
                inFlight -= 1
                if !outcome.ok {
                    failed = true
                    group.cancelAll()
                    continue
                }
                ackBytes = max(ackBytes, outcome.ackBytes)
                if outcome.elapsed > 0.05, outcome.byteCount > 0 {
                    let mbps = Double(outcome.byteCount) / outcome.elapsed / (1024.0 * 1024.0)
                    recentMbps.append(mbps)
                    if recentMbps.count > 8 { recentMbps.removeFirst(recentMbps.count - 8) }
                    let avg = recentMbps.reduce(0, +) / Double(recentMbps.count)
                    UserDefaults.standard.set(avg, forKey: lastUploadMbpsKey)
                    // Adapt on aggregate throughput only — a 64 MiB segment often
                    // takes >10s even on a healthy link and must not throttle streams.
                    if avg >= 3.5 {
                        concurrency = min(maxConcurrency, concurrency + 1)
                    } else if avg < 0.85 {
                        concurrency = max(minConcurrency, concurrency - 1)
                    }
                    concurrency = min(concurrency, max(1, pending.count + inFlight))
                }
                if outcome.finished {
                    group.cancelAll()
                    return true
                }
                enqueueNext()
            }
            if failed { return false }
            if ackBytes < fileSize {
                let finalStatus = await fetchArtifactUploadStatus(
                    id: id, code: code, totalHint: nil, fileSizeHint: fileSize
                )
                if finalStatus?.already == true { return true }
                if let holes = finalStatus?.holes, !holes.isEmpty { return false }
            }
            return true
        }
    }

    /// Legacy indexed chunks — fallback when sparse is unavailable.
    private static func uploadJobArtifactChunked(
        id: String,
        code: String,
        fileURL: URL,
        fileName: String,
        fileSize: Int,
        resume: ArtifactChunkAck?
    ) async -> Bool {
        var chunkSize = initialChunkSizeBytes(fileSize: fileSize)
        if let priorSize = resume?.chunkSize, priorSize > 0,
           let priorFile = resume?.fileSize, priorFile == fileSize,
           resume?.mode != "sparse" {
            chunkSize = priorSize
        } else if let total = resume?.total, total > 0, (resume?.receivedIndexes?.isEmpty == false) {
            chunkSize = Int(ceil(Double(max(fileSize, 1)) / Double(total)))
            chunkSize = min(32 * 1024 * 1024, max(4 * 1024 * 1024, chunkSize))
        }

        let totalChunks = max(1, Int(ceil(Double(max(fileSize, 1)) / Double(chunkSize))))
        let uploadId = "\(id):\(fileSize):\(totalChunks)"

        var pending = IndexSet(integersIn: 0..<totalChunks)
        if let received = resume?.receivedIndexes {
            for idx in received where pending.contains(idx) {
                pending.remove(idx)
            }
        } else if let missing = resume?.missing, !(resume?.receivedIndexes == nil && missing.isEmpty) {
            if resume?.total == totalChunks {
                pending = IndexSet(missing.filter { $0 >= 0 && $0 < totalChunks })
            }
        }
        if pending.isEmpty {
            let again = await fetchArtifactUploadStatus(id: id, code: code, totalHint: totalChunks, fileSizeHint: fileSize)
            return again?.already == true || again?.missing?.isEmpty == true
        }

        var concurrency = min(4, max(1, pending.count))
        let minConcurrency = 2
        let maxConcurrency = 8
        var ackBytes = max(0, resume?.ackBytes ?? resume?.bytes ?? 0)
        var recentMbps: [Double] = []
        if let stored = UserDefaults.standard.object(forKey: lastUploadMbpsKey) as? Double, stored > 0 {
            recentMbps.append(stored)
        }

        return await withTaskGroup(of: ChunkUploadOutcome.self) { group in
            var inFlight = 0
            var failed = false
            var queue = Array(pending).sorted()

            func enqueueNext() {
                guard !failed, !queue.isEmpty, inFlight < concurrency else { return }
                let index = queue.removeFirst()
                inFlight += 1
                let capturedChunkSize = chunkSize
                let capturedUploadId = uploadId
                group.addTask {
                    await uploadJobArtifactChunkAtOffset(
                        id: id,
                        code: code,
                        fileName: fileName,
                        fileURL: fileURL,
                        fileSize: fileSize,
                        chunkSize: capturedChunkSize,
                        index: index,
                        total: totalChunks,
                        uploadId: capturedUploadId
                    )
                }
            }

            while inFlight < concurrency && !queue.isEmpty {
                enqueueNext()
            }

            for await outcome in group {
                inFlight -= 1
                if outcome.ok {
                    ackBytes = max(ackBytes, outcome.ackBytes)
                    if outcome.elapsed > 0.05, outcome.byteCount > 0 {
                        let mbps = Double(outcome.byteCount) / outcome.elapsed / (1024.0 * 1024.0)
                        recentMbps.append(mbps)
                        if recentMbps.count > 8 { recentMbps.removeFirst(recentMbps.count - 8) }
                        let avg = recentMbps.reduce(0, +) / Double(recentMbps.count)
                        UserDefaults.standard.set(avg, forKey: lastUploadMbpsKey)
                        if outcome.elapsed < 1.8 && avg >= 3.5 {
                            concurrency = min(maxConcurrency, concurrency + 1)
                        } else if outcome.elapsed > 8.0 || avg < 0.85 {
                            concurrency = max(minConcurrency, concurrency - 1)
                        }
                        concurrency = min(concurrency, max(1, queue.count + inFlight))
                    }
                    if outcome.finished {
                        group.cancelAll()
                        return true
                    }
                } else {
                    failed = true
                    group.cancelAll()
                    continue
                }
                enqueueNext()
            }
            if failed { return false }
            if ackBytes < fileSize {
                let finalStatus = await fetchArtifactUploadStatus(id: id, code: code, totalHint: totalChunks, fileSizeHint: fileSize)
                if finalStatus?.already == true { return true }
                if let missing = finalStatus?.missing, !missing.isEmpty { return false }
            }
            return true
        }
    }

    private static func initialSparseSegmentSizeBytes(fileSize: Int) -> Int {
        // Fewer POSTs = faster Library → VPS grab. Cap at 64 MiB for proxy safety.
        let lastMbps = UserDefaults.standard.object(forKey: lastUploadMbpsKey) as? Double ?? 0
        if lastMbps >= 8 { return 64 * 1024 * 1024 }
        if lastMbps >= 4 { return 48 * 1024 * 1024 }
        if lastMbps >= 2 { return 32 * 1024 * 1024 }
        if lastMbps >= 1 { return 16 * 1024 * 1024 }
        if lastMbps > 0 { return 8 * 1024 * 1024 }

        let path = currentNetworkPath()
        if let path {
            if path.isExpensive || path.isConstrained || path.usesInterfaceType(.cellular) {
                return 8 * 1024 * 1024
            }
            if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
                // Prefer max segment on Wi‑Fi so the VPS grab fills the pipe quickly.
                return fileSize >= 80 * 1024 * 1024 ? 64 * 1024 * 1024 : 48 * 1024 * 1024
            }
        }
        return 48 * 1024 * 1024
    }

    private static func initialChunkSizeBytes(fileSize: Int) -> Int {
        // Session-locked size. Prefer last measured Mbps, then path class.
        let lastMbps = UserDefaults.standard.object(forKey: lastUploadMbpsKey) as? Double ?? 0
        if lastMbps >= 8 { return 24 * 1024 * 1024 }
        if lastMbps >= 3 { return 16 * 1024 * 1024 }
        if lastMbps >= 1 { return 8 * 1024 * 1024 }
        if lastMbps > 0 { return 4 * 1024 * 1024 }

        let path = currentNetworkPath()
        if let path {
            if path.isExpensive || path.isConstrained || path.usesInterfaceType(.cellular) {
                return 4 * 1024 * 1024
            }
            if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
                return fileSize >= 400 * 1024 * 1024 ? 24 * 1024 * 1024 : 16 * 1024 * 1024
            }
        }
        return 16 * 1024 * 1024
    }

    private static func currentNetworkPath() -> NWPath? {
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "app.artifact.upload.path")
        let semaphore = DispatchSemaphore(value: 0)
        var path: NWPath?
        monitor.pathUpdateHandler = { value in
            path = value
            semaphore.signal()
        }
        monitor.start(queue: queue)
        _ = semaphore.wait(timeout: .now() + 0.35)
        monitor.cancel()
        return path
    }

    private static func fetchArtifactUploadStatus(
        id: String,
        code: String,
        totalHint: Int?,
        fileSizeHint: Int? = nil
    ) async -> ArtifactChunkAck? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/\(id)/artifact"),
            resolvingAgainstBaseURL: false
        )
        var items = [URLQueryItem(name: "code", value: code)]
        if let totalHint, totalHint > 0 {
            items.append(URLQueryItem(name: "total", value: String(totalHint)))
        }
        if let fileSizeHint, fileSizeHint > 0 {
            items.append(URLQueryItem(name: "fileSize", value: String(fileSizeHint)))
        }
        components?.queryItems = items
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        do {
            let (data, response) = try await artifactUploadSession.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return try JSONDecoder().decode(ArtifactChunkAck.self, from: data)
        } catch {
            return nil
        }
    }

    private static func uploadJobArtifactSparseSegment(
        id: String,
        code: String,
        fileName: String,
        fileURL: URL,
        fileSize: Int,
        offset: Int,
        length: Int,
        segmentSize: Int
    ) async -> SparseSegmentOutcome {
        let started = Date()
        guard length > 0, offset >= 0, offset + length <= fileSize else {
            return SparseSegmentOutcome(offset: offset, ok: false, elapsed: 0, byteCount: 0, ackBytes: 0, finished: false)
        }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return SparseSegmentOutcome(offset: offset, ok: false, elapsed: 0, byteCount: 0, ackBytes: 0, finished: false)
        }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
        } catch {
            return SparseSegmentOutcome(offset: offset, ok: false, elapsed: 0, byteCount: 0, ackBytes: 0, finished: false)
        }
        let data = handle.readData(ofLength: length)
        if data.count != length {
            return SparseSegmentOutcome(offset: offset, ok: false, elapsed: 0, byteCount: 0, ackBytes: 0, finished: false)
        }

        let uploadId = "\(id):sparse:\(fileSize)"
        for attempt in 0..<3 {
            if Task.isCancelled {
                return SparseSegmentOutcome(
                    offset: offset,
                    ok: false,
                    elapsed: Date().timeIntervalSince(started),
                    byteCount: data.count,
                    ackBytes: 0,
                    finished: false
                )
            }
            let attemptStarted = Date()
            if let ack = await uploadJobArtifactSparsePOST(
                id: id,
                code: code,
                fileName: fileName,
                chunk: data,
                offset: offset,
                fileSize: fileSize,
                segmentSize: segmentSize,
                uploadId: uploadId
            ) {
                // Sparse rejected → signal failure so caller can fall back to chunked.
                if ack.mode == "chunked" && ack.ok != true {
                    return SparseSegmentOutcome(
                        offset: offset,
                        ok: false,
                        elapsed: Date().timeIntervalSince(attemptStarted),
                        byteCount: data.count,
                        ackBytes: 0,
                        finished: false
                    )
                }
                let elapsed = Date().timeIntervalSince(attemptStarted)
                let ackBytes = max(ack.ackBytes ?? 0, ack.bytes ?? 0)
                let finished = ack.already == true || ack.downloadPath != nil
                return SparseSegmentOutcome(
                    offset: offset,
                    ok: true,
                    elapsed: elapsed,
                    byteCount: data.count,
                    ackBytes: ackBytes,
                    finished: finished
                )
            }
            let delay = UInt64((attempt + 1) * 700_000_000)
            try? await Task.sleep(nanoseconds: delay)
        }
        return SparseSegmentOutcome(
            offset: offset,
            ok: false,
            elapsed: Date().timeIntervalSince(started),
            byteCount: data.count,
            ackBytes: 0,
            finished: false
        )
    }

    private static func uploadJobArtifactSparsePOST(
        id: String,
        code: String,
        fileName: String,
        chunk: Data,
        offset: Int,
        fileSize: Int,
        segmentSize: Int,
        uploadId: String
    ) async -> ArtifactChunkAck? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/\(id)/artifact"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "fileName", value: fileName)
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(fileName, forHTTPHeaderField: "X-AS-Filename")
        request.setValue(String(offset), forHTTPHeaderField: "X-AS-File-Offset")
        request.setValue(String(fileSize), forHTTPHeaderField: "X-AS-File-Size")
        request.setValue(String(segmentSize), forHTTPHeaderField: "X-AS-Chunk-Size")
        request.setValue(uploadId, forHTTPHeaderField: "X-AS-Upload-Id")
        request.setValue("bytes \(offset)-\(offset + chunk.count - 1)/\(fileSize)", forHTTPHeaderField: "Content-Range")
        request.setValue(String(chunk.count), forHTTPHeaderField: "Content-Length")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        do {
            let (data, response) = try await artifactUploadSession.upload(for: request, from: chunk)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                #if DEBUG
                if let body = String(data: data, encoding: .utf8) {
                    print("artifact sparse \(offset)+\(chunk.count) failed: \(body)")
                }
                #endif
                return nil
            }
            return try? JSONDecoder().decode(ArtifactChunkAck.self, from: data)
        } catch {
            return nil
        }
    }

    private static func uploadJobArtifactChunkAtOffset(
        id: String,
        code: String,
        fileName: String,
        fileURL: URL,
        fileSize: Int,
        chunkSize: Int,
        index: Int,
        total: Int,
        uploadId: String
    ) async -> ChunkUploadOutcome {
        let offset = Int64(index) * Int64(chunkSize)
        let remaining = max(0, Int64(fileSize) - offset)
        let length = Int(min(Int64(chunkSize), remaining))
        let started = Date()
        guard length > 0 || (fileSize == 0 && index == 0) else {
            return ChunkUploadOutcome(index: index, ok: false, elapsed: 0, byteCount: 0, ackBytes: 0, finished: false)
        }

        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return ChunkUploadOutcome(index: index, ok: false, elapsed: 0, byteCount: 0, ackBytes: 0, finished: false)
        }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
        } catch {
            return ChunkUploadOutcome(index: index, ok: false, elapsed: 0, byteCount: 0, ackBytes: 0, finished: false)
        }
        let data = length == 0 ? Data() : handle.readData(ofLength: length)
        if data.count != length {
            return ChunkUploadOutcome(index: index, ok: false, elapsed: 0, byteCount: 0, ackBytes: 0, finished: false)
        }

        // Retry only this failed chunk (3 attempts).
        for attempt in 0..<3 {
            if Task.isCancelled {
                return ChunkUploadOutcome(index: index, ok: false, elapsed: Date().timeIntervalSince(started), byteCount: data.count, ackBytes: 0, finished: false)
            }
            let attemptStarted = Date()
            if let ack = await uploadJobArtifactChunk(
                id: id,
                code: code,
                fileName: fileName,
                chunk: data,
                index: index,
                total: total,
                chunkSize: chunkSize,
                fileSize: fileSize,
                uploadId: uploadId
            ) {
                let elapsed = Date().timeIntervalSince(attemptStarted)
                let ackBytes = max(ack.ackBytes ?? 0, ack.bytes ?? 0)
                // Only treat as fully done when the server finalized (not merely assembling).
                let finished = ack.already == true || ack.downloadPath != nil
                return ChunkUploadOutcome(
                    index: index,
                    ok: true,
                    elapsed: elapsed,
                    byteCount: data.count,
                    ackBytes: ackBytes,
                    finished: finished
                )
            }
            let delay = UInt64((attempt + 1) * 700_000_000)
            try? await Task.sleep(nanoseconds: delay)
        }
        return ChunkUploadOutcome(
            index: index,
            ok: false,
            elapsed: Date().timeIntervalSince(started),
            byteCount: data.count,
            ackBytes: 0,
            finished: false
        )
    }

    private static func uploadJobArtifactChunk(
        id: String,
        code: String,
        fileName: String,
        chunk: Data,
        index: Int,
        total: Int,
        chunkSize: Int,
        fileSize: Int,
        uploadId: String
    ) async -> ArtifactChunkAck? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/jobs/\(id)/artifact"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "fileName", value: fileName)
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(fileName, forHTTPHeaderField: "X-AS-Filename")
        request.setValue(String(index), forHTTPHeaderField: "X-AS-Chunk-Index")
        request.setValue(String(total), forHTTPHeaderField: "X-AS-Chunk-Total")
        request.setValue(String(chunkSize), forHTTPHeaderField: "X-AS-Chunk-Size")
        request.setValue(String(fileSize), forHTTPHeaderField: "X-AS-File-Size")
        request.setValue(uploadId, forHTTPHeaderField: "X-AS-Upload-Id")
        request.setValue(String(chunk.count), forHTTPHeaderField: "Content-Length")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        do {
            let (data, response) = try await artifactUploadSession.upload(for: request, from: chunk)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                #if DEBUG
                if let body = String(data: data, encoding: .utf8) {
                    print("artifact chunk \(index)/\(total) failed: \(body)")
                }
                #endif
                return nil
            }
            return try? JSONDecoder().decode(ArtifactChunkAck.self, from: data)
        } catch {
            return nil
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
