//
//  ServerFetchService.swift
//  SIPA / msign
//
//  Tells the DELvEK signing origin to download an IPA at datacenter speed.
//  Poll progress → get back a server-side local_path → pass to signing.
//

import Foundation

// MARK: - Response Models

private struct FetchJobResponse: Decodable {
    // Some backends return `job_id`, others only `id`.
    let job_id: String?
    let id: String?
    var resolvedJobID: String {
        if let job_id, !job_id.isEmpty { return job_id }
        return id ?? ""
    }
}

private struct FetchStatusResponse: Decodable {
    let job_id: String?
    let status: String        // "queued" | "downloading" | "done" | "failed"
    let progress: Double?     // 0–1  (some servers omit this)
    let step: String?
    let local_path: String?
    let file_size: Int?
    let error: String?
    let message: String?      // some servers use "message" instead of "error"
}

// Generic envelope some backends wrap responses in
private struct ServerEnvelope<T: Decodable>: Decodable {
    let success: Bool?
    let data: T?
    let error: String?
    let message: String?
}

// MARK: - Errors

enum FetchError: LocalizedError {
    case noURL
    case serverError(Int, String)   // (httpStatus, body excerpt)
    case timeout
    case failed(String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .noURL:
            return "No download URL available"
        case .serverError(let code, let body):
            return "Server returned \(code): \(body)"
        case .timeout:
            return "Download timed out (10 min limit)"
        case .failed(let m):
            return m
        case .badResponse(let m):
            return "Unexpected response: \(m)"
        }
    }
}

// MARK: - ServerFetchService

final class ServerFetchService {

    static let shared = ServerFetchService()
    private init() {}

    private var baseURL: URL {
        // Keep fetch + sign on the same origin so server-side local_path resolves.
        AirShareBrand.siteURL
    }

    // MARK: - Public API

    /// Tell the server to fetch an IPA from `remoteURL`.
    /// Calls `onProgress(0–1, stepString)` on the main actor as data arrives.
    /// Returns the server-side `local_path` when complete.
    func fetchIPA(
        from remoteURL: URL,
        onProgress: @escaping @MainActor (Double, String) -> Void
    ) async throws -> String {

        // ── 1. Start the fetch job ────────────────────────────────────────────
        await onProgress(0, "Starting server fetch…")

        let jobID = try await startFetchJob(remoteURL: remoteURL)

        // ── 2. Poll until done ────────────────────────────────────────────────
        return try await pollUntilDone(jobID: jobID, onProgress: onProgress)
    }

    // MARK: - Step 1: start job

    private func startFetchJob(remoteURL: URL) async throws -> String {

        let startURL = baseURL.appendingPathComponent("api/fetch")
        let mdid = await MainActor.run { InstallFingerprintStore.shared.code }

        var req = URLRequest(url: startURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(mdid, forHTTPHeaderField: "X-AVXID")
        AirShareBrand.applyDeviceIdHeaders(to: &req, code: mdid)
        if !mdid.isEmpty {
            AirShareBrand.applyLicenseHeaders(to: &req, code: mdid)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: ["ipa_url": remoteURL.absoluteString])
        req.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: req)
        let http = response as? HTTPURLResponse

        #if DEBUG
        let rawBody = String(data: data, encoding: .utf8) ?? "<binary>"
        print("▶️ [ServerFetch] POST \(startURL)")
        print("▶️ [ServerFetch] Status: \(http?.statusCode ?? -1)")
        print("▶️ [ServerFetch] Body: \(rawBody)")
        #endif

        guard let http, (200...299).contains(http.statusCode) else {
            let statusCode = http?.statusCode ?? 0
            let body = extractErrorMessage(from: data) ?? String(data: data, encoding: .utf8) ?? "No response"
            let excerpt = String(body.prefix(200))
            throw FetchError.serverError(statusCode, excerpt)
        }

        if let jobResp = try? JSONDecoder().decode(FetchJobResponse.self, from: data) {
            let jid = jobResp.resolvedJobID
            if !jid.isEmpty { return jid }
        }

        if let envelope = try? JSONDecoder().decode(ServerEnvelope<FetchJobResponse>.self, from: data),
           let inner = envelope.data {
            let jid = inner.resolvedJobID
            if !jid.isEmpty { return jid }
        }

        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let jid = (dict["job_id"] ?? dict["id"] ?? dict["jobId"]) as? String, !jid.isEmpty {
                return jid
            }
        }

        let raw = String(data: data, encoding: .utf8) ?? "<empty>"
        throw FetchError.badResponse("Could not find job_id in response: \(String(raw.prefix(200)))")
    }

    // MARK: - Step 2: poll

    private func pollUntilDone(
        jobID: String,
        onProgress: @escaping @MainActor (Double, String) -> Void
    ) async throws -> String {

        let statusURL = baseURL
            .appendingPathComponent("api/fetch/status")
            .appendingPathComponent(jobID)
        let mdid = await MainActor.run { InstallFingerprintStore.shared.code }

        let deadline = Date().addingTimeInterval(600) // 10 min max

        while Date() < deadline {
            try await Task.sleep(nanoseconds: 800_000_000) // 0.8s

            var pollReq = URLRequest(url: statusURL)
            pollReq.setValue(mdid, forHTTPHeaderField: "X-AVXID")
            AirShareBrand.applyDeviceIdHeaders(to: &pollReq, code: mdid)
            if !mdid.isEmpty {
                AirShareBrand.applyLicenseHeaders(to: &pollReq, code: mdid)
            }
            pollReq.timeoutInterval = 15

            let (pollData, pollResp) = try await URLSession.shared.data(for: pollReq)
            let pollHTTP = pollResp as? HTTPURLResponse

            #if DEBUG
            let rawPoll = String(data: pollData, encoding: .utf8) ?? "<binary>"
            print("🔄 [ServerFetch] Poll \(statusURL) → \(pollHTTP?.statusCode ?? -1): \(rawPoll)")
            #endif

            guard let pollHTTP, (200...299).contains(pollHTTP.statusCode) else {
                await onProgress(0, "Waiting for server…")
                continue
            }

            var status: FetchStatusResponse?

            if let direct = try? JSONDecoder().decode(FetchStatusResponse.self, from: pollData) {
                status = direct
            } else if let env = try? JSONDecoder().decode(ServerEnvelope<FetchStatusResponse>.self, from: pollData) {
                status = env.data
            }

            guard let s = status else {
                await onProgress(0, "Parsing response…")
                continue
            }

            let serverProg = s.progress ?? 0
            let step = s.step
                ?? (s.status == "done" ? "✅ Ready" : s.status == "failed" ? "❌ Failed" : "Downloading…")

            let prog = Self.inferProgress(serverProg: serverProg, step: step, fileSize: s.file_size)

            await onProgress(prog, step)

            switch s.status.lowercased() {
            case "done", "complete", "completed", "success":
                guard let localPath = s.local_path, !localPath.isEmpty else {
                    throw FetchError.serverError(200, "Server reported done but returned no local_path")
                }
                return localPath

            case "failed", "error":
                let msg = s.error ?? s.message ?? "Server download failed"
                throw FetchError.failed(msg)

            default:
                break // still downloading — keep polling
            }
        }

        throw FetchError.timeout
    }

    // MARK: - Helper: pull a human-readable error out of a JSON body

    private func extractErrorMessage(from data: Data) -> String? {
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["error", "message", "msg", "detail", "details", "description", "reason"] {
            if let val = dict[key] as? String, !val.isEmpty { return val }
        }
        return nil
    }

    // MARK: - Helper: infer real progress from step string when server progress field is unreliable

    private static func inferProgress(serverProg: Double, step: String, fileSize: Int?) -> Double {
        let pattern = #"([\d]+(?:\.[\d]+)?)\s*MB"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
           let match = regex.firstMatch(in: step, range: NSRange(step.startIndex..., in: step)),
           let range = Range(match.range(at: 1), in: step),
           let downloadedMB = Double(step[range]) {

            if let fileSizeBytes = fileSize, fileSizeBytes > 0 {
                let totalMB = Double(fileSizeBytes) / 1_048_576.0
                let computed = downloadedMB / totalMB
                return min(max(computed, serverProg), 0.99)
            }
        }

        return serverProg
    }
}
