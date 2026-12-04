import Foundation
import UIKit

/// Talks to https://unlicense.cc for install census, Apple ID binding, and premium cert sync.
enum UnLAPIClient {
    static let baseURL = URL(string: "https://unlicense.cc")!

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
        let uniqueInstalls: Int?
        let registered: Bool?
        let firstRegistration: Bool?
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

    // MARK: - Register / heartbeat

    /// First-launch registration of a newly minted UnL code (idempotent thereafter).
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
        request.setValue("UNlicense/\(log.version)", forHTTPHeaderField: "User-Agent")
        request.setValue(log.code, forHTTPHeaderField: "X-UnL-Code")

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
            "mintedAt": ISO8601DateFormatter().string(from: log.mintedAt)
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
    static func bindAppleID(code: String, email: String, version: String) async -> AppleIDResponse? {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var request = URLRequest(url: baseURL.appendingPathComponent("v1/appleid"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("UNlicense/\(version)", forHTTPHeaderField: "User-Agent")
        request.setValue(code, forHTTPHeaderField: "X-UnL-Code")

        let body: [String: Any] = [
            "code": code,
            "email": trimmed,
            "version": version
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
        request.setValue("UNlicense/\(version)", forHTTPHeaderField: "User-Agent")
        request.setValue(code, forHTTPHeaderField: "X-UnL-Code")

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
}
