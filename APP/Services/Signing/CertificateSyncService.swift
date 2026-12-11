//
//  CertificateSyncService.swift
//  SIPA / msign
//
//  Talks to /certificates.php?action=api_* on the DELvEK web origin.
//  All endpoints are DBID-authenticated via the X-DBID header — the DB License
//  code from InstallFingerprintStore is the device DBID.
//
//  Server-side stores encrypted P12 + mobileprovision blobs keyed by the
//  forum/account linked to that DBID. This service is stateless — call sites
//  (SigningStore / Settings certificates) own the local mirror logic.
//

import Foundation

final class CertificateSyncService {

    static let shared = CertificateSyncService()

    private let session: URLSession
    private let decoder: JSONDecoder = JSONDecoder()

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest  = 60
        cfg.timeoutIntervalForResource = 600
        cfg.waitsForConnectivity       = true
        self.session = URLSession(configuration: cfg)
    }

    /// Always points to /certificates.php on the DELvEK site origin.
    private var endpointBase: String {
        AirShareBrand.siteURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            + "/certificates.php"
    }

    // MARK: - Public types

    struct ServerCertMeta: Equatable {
        let certID:    Int
        let name:      String
        let cn:        String
        let teamID:    String
        let expiresAt: Date?
        let isDefault: Bool
    }

    struct ServerCertBlob {
        let certID:              Int
        let name:                String
        let cn:                  String
        let teamID:              String
        let expiresAt:           Date?
        let isDefault:           Bool
        let p12Data:             Data
        let mobileprovisionData: Data
        let password:            String
    }

    enum SyncError: Error, LocalizedError {
        case notLinked
        case noMDID
        case http(Int, String)
        case decode(Error)
        case network(Error)
        case server(String)

        var errorDescription: String? {
            switch self {
            case .notLinked:           return "Forum account not linked to this device."
            case .noMDID:              return "Device not initialised — restart the app."
            case .http(let c, let m):  return "HTTP \(c)\(m.isEmpty ? "" : ": \(m)")"
            case .decode(let e):       return "Decode error: \(e.localizedDescription)"
            case .network(let e):      return e.localizedDescription
            case .server(let m):       return m
            }
        }
    }

    // MARK: - Public API

    /// List all server-side certs for the linked forum account
    /// (metadata only — no blobs, cheap call).
    func fetchList() async throws -> [ServerCertMeta] {
        let data = try await get("?action=api_list")
        return try decodeList(data)
    }

    /// Download a single cert's full blobs (decrypted P12 + mobileprovision +
    /// password). Use sparingly — prefer fetchList() to enumerate.
    func fetchBlob(certID: Int) async throws -> ServerCertBlob {
        let data = try await get("?action=api_fetch_blob&cert_id=\(certID)")
        return try decodeBlob(data)
    }

    /// Upload a P12 + mobileprovision pair. Server validates the password,
    /// extracts metadata (CN / team / expiry) and stores everything encrypted.
    /// Returns the new server-side cert_id on success.
    func uploadCert(name: String,
                    p12: Data,
                    mobileprovision: Data,
                    password: String) async throws -> ServerCertMeta {
        let data = try await uploadMultipart(
            path: "?action=api_upload",
            fields: ["name": name, "p12_password": password],
            files: [
                ("p12_file", "cert.p12",                 "application/x-pkcs12",         p12),
                ("mp_file",  "embedded.mobileprovision", "application/x-mobileprovision", mobileprovision),
            ]
        )
        return try decodeUpload(data)
    }

    /// Delete a server-side cert. No-op if the cert_id isn't owned by the
    /// linked uid (server-side check).
    @discardableResult
    func deleteCert(certID: Int) async throws -> Int {
        let data = try await post("?action=api_delete&cert_id=\(certID)")
        return try decodeDelete(data)
    }

    /// Mark a cert as the user's default. The previous default is cleared
    /// atomically server-side.
    func setDefault(certID: Int) async throws {
        _ = try await post("?action=api_set_default&cert_id=\(certID)")
    }

    /// Pull every server blob and import into SigningStore (skipping duplicates by CN).
    @MainActor
    @discardableResult
    func mirrorIntoSigningStore(_ store: SigningStore = .shared) async throws -> Int {
        let list = try await fetchList()
        var imported = 0
        let existingCNs = Set(store.certificates.flatMap { [$0.commonName, $0.displayName] })
        for meta in list {
            if existingCNs.contains(meta.cn) || existingCNs.contains(meta.name) { continue }
            let blob = try await fetchBlob(certID: meta.certID)
            _ = try store.importCertificate(
                data: blob.p12Data,
                originalFileName: "\(blob.name).p12",
                password: blob.password,
                displayName: blob.name
            )
            _ = try? store.importProfile(
                data: blob.mobileprovisionData,
                originalFileName: "\(blob.name).mobileprovision"
            )
            imported += 1
        }
        return imported
    }

    // MARK: - HTTP plumbing

    private func resolveMDID() async throws -> String {
        let id = await MainActor.run { InstallFingerprintStore.shared.code }
        guard !id.isEmpty else {
            print("[CertSync] ⚠️ noMDID — InstallFingerprintStore.code empty")
            throw SyncError.noMDID
        }
        return id
    }

    private func get(_ path: String) async throws -> Data {
        let mdid = try await resolveMDID()
        var req = try makeRequest(path: path)
        req.httpMethod = "GET"
        AirShareBrand.applyDeviceIdHeaders(to: &req, code: mdid)
        AirShareBrand.applyLicenseHeaders(to: &req, code: mdid)
        print("[CertSync] → GET \(req.url?.absoluteString ?? "?") (X-DBID: \(mdid))")
        return try await perform(req)
    }

    private func post(_ path: String, body: Data? = nil) async throws -> Data {
        let mdid = try await resolveMDID()
        var req = try makeRequest(path: path)
        req.httpMethod = "POST"
        AirShareBrand.applyDeviceIdHeaders(to: &req, code: mdid)
        AirShareBrand.applyLicenseHeaders(to: &req, code: mdid)
        req.httpBody   = body
        print("[CertSync] → POST \(req.url?.absoluteString ?? "?") (X-DBID: \(mdid))")
        return try await perform(req)
    }

    private func uploadMultipart(path: String,
                                 fields: [String: String],
                                 files: [(name: String, filename: String, contentType: String, data: Data)]
    ) async throws -> Data {
        let mdid = try await resolveMDID()
        var req = try makeRequest(path: path)
        req.httpMethod = "POST"
        AirShareBrand.applyDeviceIdHeaders(to: &req, code: mdid)
        AirShareBrand.applyLicenseHeaders(to: &req, code: mdid)

        let boundary = "Boundary-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        let crlf = "\r\n".data(using: .utf8)!

        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append(value.data(using: .utf8) ?? Data())
            body.append(crlf)
        }
        for f in files {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(f.name)\"; filename=\"\(f.filename)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(f.contentType)\r\n\r\n".data(using: .utf8)!)
            body.append(f.data)
            body.append(crlf)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        return try await perform(req)
    }

    private func makeRequest(path: String) throws -> URLRequest {
        guard let url = URL(string: endpointBase + path) else { throw SyncError.server("bad URL") }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("\(AirShareBrand.userAgentPrefix)/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        return req
    }

    private func perform(_ req: URLRequest) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            print("[CertSync] ❌ network error: \(error.localizedDescription) (url: \(req.url?.absoluteString ?? "?"))")
            throw SyncError.network(error)
        }

        if let http = response as? HTTPURLResponse {
            print("[CertSync] \(req.httpMethod ?? "?") \(req.url?.path ?? "")\(req.url?.query.map { "?\($0)" } ?? "") → \(http.statusCode)")
            switch http.statusCode {
            case 200...299: break
            case 401:
                throw SyncError.notLinked
            case 403:
                let body = String(data: data, encoding: .utf8) ?? ""
                if body.contains("not_linked") || body.contains("not linked") {
                    throw SyncError.notLinked
                }
                throw SyncError.http(http.statusCode, body)
            default:
                let body = String(data: data, encoding: .utf8) ?? ""
                print("[CertSync] ❌ HTTP \(http.statusCode): \(body.prefix(500))")
                if let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let msg = parsed["error"] as? String {
                    if msg.contains("not_linked") || msg.contains("not linked") {
                        throw SyncError.notLinked
                    }
                    throw SyncError.http(http.statusCode, msg)
                }
                throw SyncError.http(http.statusCode, body)
            }
        }
        return data
    }

    // MARK: - Decoders

    private struct ListResponse: Decodable {
        let ok:    Bool?
        let certs: [Cert]?
        let error: String?
        struct Cert: Decodable {
            let cert_id:    Int
            let name:       String
            let cn:         String?
            let team_id:    String?
            let expires_at: String?
            let is_default: Bool

            var isDefault: Bool { is_default }

            private enum CodingKeys: String, CodingKey {
                case cert_id, name, cn, team_id, expires_at, is_default
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                self.cert_id    = try c.decodeFlexibleInt(forKey: .cert_id)
                self.name       = try c.decode(String.self, forKey: .name)
                self.cn         = try c.decodeIfPresent(String.self, forKey: .cn)
                self.team_id    = try c.decodeIfPresent(String.self, forKey: .team_id)
                self.expires_at = try c.decodeIfPresent(String.self, forKey: .expires_at)
                self.is_default = try c.decodeFlexibleBoolIfPresent(forKey: .is_default) ?? false
            }
        }
    }

    private struct BlobResponse: Decodable {
        let ok:         Bool?
        let cert_id:    Int?
        let name:       String?
        let cn:         String?
        let team_id:    String?
        let expires_at: String?
        let is_default: Bool
        let p12_data:   String?
        let mp_data:    String?
        let p12_pass:   String?
        let error:      String?

        var isDefault: Bool { is_default }

        private enum CodingKeys: String, CodingKey {
            case ok, cert_id, name, cn, team_id, expires_at, is_default
            case p12_data, mp_data, p12_pass, error
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.ok         = try c.decodeIfPresent(Bool.self, forKey: .ok)
            self.cert_id    = try c.decodeFlexibleIntIfPresent(forKey: .cert_id)
            self.name       = try c.decodeIfPresent(String.self, forKey: .name)
            self.cn         = try c.decodeIfPresent(String.self, forKey: .cn)
            self.team_id    = try c.decodeIfPresent(String.self, forKey: .team_id)
            self.expires_at = try c.decodeIfPresent(String.self, forKey: .expires_at)
            self.is_default = try c.decodeFlexibleBoolIfPresent(forKey: .is_default) ?? false
            self.p12_data   = try c.decodeIfPresent(String.self, forKey: .p12_data)
            self.mp_data    = try c.decodeIfPresent(String.self, forKey: .mp_data)
            self.p12_pass   = try c.decodeIfPresent(String.self, forKey: .p12_pass)
            self.error      = try c.decodeIfPresent(String.self, forKey: .error)
        }
    }

    private struct UploadResponse: Decodable {
        let ok:         Bool?
        let cert_id:    Int?
        let name:       String?
        let cn:         String?
        let team_id:    String?
        let expires_at: String?
        let is_default: Bool
        let error:      String?

        var isDefault: Bool { is_default }

        private enum CodingKeys: String, CodingKey {
            case ok, cert_id, name, cn, team_id, expires_at, is_default, error
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.ok         = try c.decodeIfPresent(Bool.self, forKey: .ok)
            self.cert_id    = try c.decodeFlexibleIntIfPresent(forKey: .cert_id)
            self.name       = try c.decodeIfPresent(String.self, forKey: .name)
            self.cn         = try c.decodeIfPresent(String.self, forKey: .cn)
            self.team_id    = try c.decodeIfPresent(String.self, forKey: .team_id)
            self.expires_at = try c.decodeIfPresent(String.self, forKey: .expires_at)
            self.is_default = try c.decodeFlexibleBoolIfPresent(forKey: .is_default) ?? false
            self.error      = try c.decodeIfPresent(String.self, forKey: .error)
        }
    }

    private struct DeleteResponse: Decodable {
        let ok:      Bool?
        let deleted: Int?
        let error:   String?

        private enum CodingKeys: String, CodingKey { case ok, deleted, error }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.ok      = try c.decodeIfPresent(Bool.self, forKey: .ok)
            self.deleted = try c.decodeFlexibleIntIfPresent(forKey: .deleted)
            self.error   = try c.decodeIfPresent(String.self, forKey: .error)
        }
    }

    /// Server emits `Y-m-d H:i:s` in UTC — POSIX-locked formatter.
    private static let serverDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale     = Locale(identifier: "en_US_POSIX")
        f.timeZone   = TimeZone(identifier: "UTC")
        return f
    }()

    private func parseDate(_ s: String?) -> Date? {
        guard let raw = s,
              !raw.isEmpty,
              raw != "0000-00-00 00:00:00" else { return nil }
        return Self.serverDateFormatter.date(from: raw)
    }

    private func decodeList(_ data: Data) throws -> [ServerCertMeta] {
        let rawStr = String(data: data, encoding: .utf8) ?? ""
        print("[CertSync] api_list raw: \(rawStr.prefix(300))")

        let r: ListResponse
        do { r = try decoder.decode(ListResponse.self, from: data) }
        catch { throw SyncError.decode(error) }

        if r.ok != true {
            let msg = r.error ?? "unknown"
            if msg.contains("not_linked") || msg.contains("not linked") || msg.contains("no account") {
                throw SyncError.notLinked
            }
            throw SyncError.server(msg)
        }
        return (r.certs ?? []).map {
            ServerCertMeta(
                certID:    $0.cert_id,
                name:      $0.name,
                cn:        $0.cn ?? "",
                teamID:    $0.team_id ?? "",
                expiresAt: parseDate($0.expires_at),
                isDefault: $0.isDefault
            )
        }
    }

    private func decodeBlob(_ data: Data) throws -> ServerCertBlob {
        let rawStr = String(data: data, encoding: .utf8) ?? ""
        print("[CertSync] api_fetch_blob raw: \(rawStr.prefix(200))")

        let r: BlobResponse
        do { r = try decoder.decode(BlobResponse.self, from: data) }
        catch { throw SyncError.decode(error) }
        guard r.ok == true else { throw SyncError.server(r.error ?? "unknown") }
        guard let cid    = r.cert_id,
              let p12B64 = r.p12_data,
              let mpB64  = r.mp_data,
              let pass   = r.p12_pass,
              let p12    = Data(base64Encoded: p12B64),
              let mp     = Data(base64Encoded: mpB64) else {
            throw SyncError.server("Incomplete blob response — missing p12/mp/pass fields")
        }
        print("[CertSync] blob decoded: p12=\(p12.count)b mp=\(mp.count)b")
        return ServerCertBlob(
            certID:              cid,
            name:                r.name ?? "Synced certificate",
            cn:                  r.cn ?? "",
            teamID:              r.team_id ?? "",
            expiresAt:           parseDate(r.expires_at),
            isDefault:           r.isDefault,
            p12Data:             p12,
            mobileprovisionData: mp,
            password:            pass
        )
    }

    private func decodeUpload(_ data: Data) throws -> ServerCertMeta {
        let rawStr = String(data: data, encoding: .utf8) ?? ""
        print("[CertSync] api_upload raw: \(rawStr.prefix(300))")

        let r: UploadResponse
        do { r = try decoder.decode(UploadResponse.self, from: data) }
        catch { throw SyncError.decode(error) }
        guard r.ok == true, let cid = r.cert_id else {
            throw SyncError.server(r.error ?? "Upload failed — no cert_id returned")
        }
        return ServerCertMeta(
            certID:    cid,
            name:      r.name ?? "",
            cn:        r.cn ?? "",
            teamID:    r.team_id ?? "",
            expiresAt: parseDate(r.expires_at),
            isDefault: r.isDefault
        )
    }

    private func decodeDelete(_ data: Data) throws -> Int {
        let r: DeleteResponse
        do { r = try decoder.decode(DeleteResponse.self, from: data) }
        catch { throw SyncError.decode(error) }
        guard r.ok == true else { throw SyncError.server(r.error ?? "unknown") }
        return r.deleted ?? 0
    }
}

// MARK: - Flexible JSON decode helpers

private extension KeyedDecodingContainer {

    func decodeFlexibleBoolIfPresent(forKey key: K) throws -> Bool? {
        guard contains(key), try !decodeNil(forKey: key) else { return nil }
        if let b = try? decode(Bool.self, forKey: key) { return b }
        if let i = try? decode(Int.self, forKey: key)  { return i != 0 }
        if let s = try? decode(String.self, forKey: key) {
            switch s.lowercased() {
            case "1", "true", "yes", "y", "t":  return true
            case "0", "false", "no",  "n", "f", "": return false
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: self,
                    debugDescription: "Unrecognised bool string: \(s)")
            }
        }
        throw DecodingError.dataCorruptedError(
            forKey: key, in: self,
            debugDescription: "Expected Bool/Int/String for \(key.stringValue)")
    }

    func decodeFlexibleInt(forKey key: K) throws -> Int {
        if let i = try? decode(Int.self, forKey: key) { return i }
        if let s = try? decode(String.self, forKey: key), let i = Int(s) { return i }
        if let d = try? decode(Double.self, forKey: key) { return Int(d) }
        throw DecodingError.dataCorruptedError(
            forKey: key, in: self,
            debugDescription: "Expected Int (or string-encoded Int) for \(key.stringValue)")
    }

    func decodeFlexibleIntIfPresent(forKey key: K) throws -> Int? {
        guard contains(key), try !decodeNil(forKey: key) else { return nil }
        return try decodeFlexibleInt(forKey: key)
    }
}
