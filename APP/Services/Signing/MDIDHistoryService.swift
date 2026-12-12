//
//  MDIDHistoryService.swift
//  SIPA / msign
//
//  Fetches GET /api/avxid/<mdid>/apps on launch / Signed tab appear and
//  populates a local remote-history cache so wipe/reinstall restores the
//  device's signed + downloaded app list. The DBID is the DB License code
//  from InstallFingerprintStore (survives reinstall via Keychain).
//
//  Also exposes recordSignJob() / recordDownloadJob() so callers can push
//  new entries immediately after a sign/download completes.
//

import Foundation

// MARK: - Response models

private struct MDIDAppsResponse: Decodable {
    let mdid:       String
    let signed:     [ServerSignedEntry]
    let downloaded: [ServerDownloadedEntry]
}

private struct ServerSignedEntry: Decodable {
    let jobId:        String
    let appName:      String
    let bundleId:     String
    let version:      String
    let iconUrl:      String?
    let signedIpaUrl: String?
    let manifestUrl:  String?
    let sourceUrl:    String?
    let isTrollsign:  Bool
    let signedAt:     String
}

private struct ServerDownloadedEntry: Decodable {
    let appName:   String
    let bundleId:  String
    let version:   String
    let iconUrl:   String?
    let sourceUrl: String?
    let sizeMb:    String?
    let fetchedAt: String
}

// MARK: - Local remote history (server-backed; IPA may not be on device)

struct MDIDRemoteSignedApp: Identifiable, Codable, Equatable {
    var id: String { jobID }
    let jobID: String
    let name: String
    let bundleID: String
    let version: String
    let iconURL: String?
    let signedIPAURL: String?
    let manifestURL: String?
    let sourceURL: String?
    let isTrollsign: Bool
    let signedAt: Date
}

struct MDIDRemoteDownloadedApp: Identifiable, Codable, Equatable {
    var id: String { "\(bundleID)|\(version)" }
    let name: String
    let bundleID: String
    let version: String
    let iconURL: String?
    let sourceURL: String?
    let sizeMb: String?
    let fetchedAt: Date
}

@MainActor
final class MDIDRemoteHistoryStore: ObservableObject {
    static let shared = MDIDRemoteHistoryStore()

    @Published private(set) var signed: [MDIDRemoteSignedApp] = []
    @Published private(set) var downloaded: [MDIDRemoteDownloadedApp] = []

    private let signedURL: URL
    private let downloadedURL: URL

    private init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Signing/MDIDHistory", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        signedURL = dir.appendingPathComponent("signed.json")
        downloadedURL = dir.appendingPathComponent("downloaded.json")
        load()
    }

    func upsertSigned(_ app: MDIDRemoteSignedApp) {
        if let idx = signed.firstIndex(where: { $0.jobID == app.jobID }) {
            signed[idx] = app
        } else {
            signed.insert(app, at: 0)
        }
        persistSigned()
    }

    func upsertDownloaded(_ app: MDIDRemoteDownloadedApp) {
        if let idx = downloaded.firstIndex(where: { $0.bundleID == app.bundleID && $0.version == app.version }) {
            downloaded[idx] = app
        } else {
            downloaded.insert(app, at: 0)
        }
        persistDownloaded()
    }

    private func load() {
        if let data = try? Data(contentsOf: signedURL),
           let decoded = try? JSONDecoder().decode([MDIDRemoteSignedApp].self, from: data) {
            signed = decoded
        }
        if let data = try? Data(contentsOf: downloadedURL),
           let decoded = try? JSONDecoder().decode([MDIDRemoteDownloadedApp].self, from: data) {
            downloaded = decoded
        }
    }

    private func persistSigned() {
        guard let data = try? JSONEncoder().encode(signed) else { return }
        try? data.write(to: signedURL, options: .atomic)
    }

    private func persistDownloaded() {
        guard let data = try? JSONEncoder().encode(downloaded) else { return }
        try? data.write(to: downloadedURL, options: .atomic)
    }
}

// MARK: - Service

@MainActor
final class MDIDHistoryService {

    static let shared = MDIDHistoryService()
    private init() {}

    private var isFetching    = false
    private var lastSyncDate: Date?
    private let minSyncInterval: TimeInterval = 60 * 5   // don't re-sync more often than every 5 min

    // MARK: - Sync

    /// Call on app launch and when the Signed / Library surfaces appear.
    func syncIfNeeded() {
        if let last = lastSyncDate, Date().timeIntervalSince(last) < minSyncInterval { return }
        guard !isFetching else { return }
        let mdid = InstallFingerprintStore.shared.code
        guard !mdid.isEmpty else { return }
        Task { await _sync(mdid: mdid) }
    }

    func forceSync() {
        lastSyncDate = nil
        isFetching   = false
        syncIfNeeded()
    }

    private func _sync(mdid: String) async {
        isFetching = true
        defer { isFetching = false }

        let base = AirShareBrand.siteURL.absoluteString
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/avxid/\(mdid)/apps") else { return }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue(mdid, forHTTPHeaderField: "X-AVXID")
        AirShareBrand.applyDeviceIdHeaders(to: &req, code: mdid)
        AirShareBrand.applyLicenseHeaders(to: &req, code: mdid)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            let history = try JSONDecoder().decode(MDIDAppsResponse.self, from: data)
            _applySignedHistory(history.signed)
            _applyDownloadedHistory(history.downloaded)
            lastSyncDate = Date()
            print("[MDIDHistory] ✅ synced \(history.signed.count) signed, \(history.downloaded.count) downloaded")
        } catch {
            print("[MDIDHistory] sync failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Apply signed → MDIDRemoteHistoryStore

    private func _applySignedHistory(_ entries: [ServerSignedEntry]) {
        let store = MDIDRemoteHistoryStore.shared
        let isoFull = ISO8601DateFormatter()
        isoFull.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()

        for e in entries {
            guard !store.signed.contains(where: { $0.jobID == e.jobId }) else { continue }

            let date = isoFull.date(from: e.signedAt) ?? isoBasic.date(from: e.signedAt) ?? Date()

            store.upsertSigned(MDIDRemoteSignedApp(
                jobID: e.jobId,
                name: e.appName,
                bundleID: e.bundleId,
                version: e.version,
                iconURL: e.iconUrl,
                signedIPAURL: e.signedIpaUrl,
                manifestURL: e.manifestUrl,
                sourceURL: e.sourceUrl,
                isTrollsign: e.isTrollsign,
                signedAt: date
            ))
        }
    }

    // MARK: - Apply downloaded → MDIDRemoteHistoryStore

    private func _applyDownloadedHistory(_ entries: [ServerDownloadedEntry]) {
        let store = MDIDRemoteHistoryStore.shared
        let isoFull = ISO8601DateFormatter()
        isoFull.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()

        for e in entries {
            guard !store.downloaded.contains(where: {
                $0.bundleID == e.bundleId && $0.version == e.version
            }) else { continue }

            let date = isoFull.date(from: e.fetchedAt) ?? isoBasic.date(from: e.fetchedAt) ?? Date()

            store.upsertDownloaded(MDIDRemoteDownloadedApp(
                name: e.appName,
                bundleID: e.bundleId,
                version: e.version,
                iconURL: e.iconUrl,
                sourceURL: e.sourceUrl,
                sizeMb: e.sizeMb,
                fetchedAt: date
            ))
        }
    }

    // MARK: - Push new entries to server immediately after sign/download

    /// Call after signing completes successfully.
    func recordSignJob(jobId: String, appName: String, bundleId: String, version: String,
                       iconUrl: String?, signedIpaUrl: String?, manifestUrl: String?,
                       sourceUrl: String?, isTrollsign: Bool) async {
        let mdid = InstallFingerprintStore.shared.code
        guard !mdid.isEmpty else { return }
        let base = AirShareBrand.siteURL.absoluteString
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/avxid/\(mdid)/record/sign") else { return }

        var body: [String: Any] = [
            "jobId":       jobId,
            "appName":     appName,
            "bundleId":    bundleId,
            "version":     version,
            "isTrollsign": isTrollsign,
        ]
        if let v = iconUrl      { body["iconUrl"]      = v }
        if let v = signedIpaUrl { body["signedIpaUrl"] = v }
        if let v = manifestUrl  { body["manifestUrl"]  = v }
        if let v = sourceUrl    { body["sourceUrl"]    = v }

        // Mirror locally immediately so UI doesn't wait for the next sync.
        MDIDRemoteHistoryStore.shared.upsertSigned(MDIDRemoteSignedApp(
            jobID: jobId,
            name: appName,
            bundleID: bundleId,
            version: version,
            iconURL: iconUrl,
            signedIPAURL: signedIpaUrl,
            manifestURL: manifestUrl,
            sourceURL: sourceUrl,
            isTrollsign: isTrollsign,
            signedAt: Date()
        ))

        await _post(url: url, mdid: mdid, body: body)
    }

    /// Call after a server-side IPA fetch completes.
    func recordDownloadJob(appName: String, bundleId: String, version: String,
                           iconUrl: String?, sourceUrl: String, sizeMb: String?) async {
        let mdid = InstallFingerprintStore.shared.code
        guard !mdid.isEmpty else { return }
        let base = AirShareBrand.siteURL.absoluteString
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/avxid/\(mdid)/record/download") else { return }

        var body: [String: Any] = [
            "appName":   appName,
            "bundleId":  bundleId,
            "version":   version,
            "sourceUrl": sourceUrl,
        ]
        if let v = iconUrl { body["iconUrl"] = v }
        if let v = sizeMb  { body["sizeMb"]  = v }

        MDIDRemoteHistoryStore.shared.upsertDownloaded(MDIDRemoteDownloadedApp(
            name: appName,
            bundleID: bundleId,
            version: version,
            iconURL: iconUrl,
            sourceURL: sourceUrl,
            sizeMb: sizeMb,
            fetchedAt: Date()
        ))

        await _post(url: url, mdid: mdid, body: body)
    }

    private func _post(url: URL, mdid: String, body: [String: Any]) async {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(mdid, forHTTPHeaderField: "X-AVXID")
        AirShareBrand.applyDeviceIdHeaders(to: &req, code: mdid)
        AirShareBrand.applyLicenseHeaders(to: &req, code: mdid)
        req.httpBody = data
        _ = try? await URLSession.shared.data(for: req)
    }
}
