import Foundation

/// Streams a decrypted IPA to the VPS as soon as FairPlay finishes.
///
/// VPS-owned jobs used to sit in `ready_for_pull` until the bot called
/// `request-pull`. That handshake stalled when the bot lagged or restarted.
/// This handoff offers the file and starts the artifact upload immediately
/// (API auto-arms pull on `ready_for_pull`).
enum WebDecryptArtifactHandoff {
    struct Request {
        let jobId: String
        let code: String
        let fileURL: URL
        let displayFileName: String
        let fileBytes: Int64
        let vpsOwned: Bool
    }

    /// Offer the decrypted IPA, then stream into the VPS artifact sink.
    static func offerAndStream(
        _ request: Request,
        onStatus: @MainActor (String) -> Void
    ) async -> Bool {
        if request.vpsOwned {
            await onStatus("Offering \(request.displayFileName) to VPS…")
            _ = await UnLAPIClient.patchJob(
                id: request.jobId,
                phase: "ready_for_pull",
                status: "running",
                meta: [
                    "progressMessage": "Decrypted · streaming \(request.displayFileName) to VPS",
                    "progressPercent": 98,
                    "readyForPull": true,
                    "vpsOwned": true,
                    // Self-arm so artifact POST is accepted without waiting on the bot.
                    "pullRequestedAt": ISO8601DateFormatter().string(from: Date()),
                    "fileName": request.displayFileName,
                    "fileSize": request.fileBytes,
                    "fileBytes": request.fileBytes
                ]
            )

            // Best-effort wake: if the VPS is already long-polling, let it through
            // without delaying our stream.
            async let pullSignal: String? = UnLAPIClient.awaitVPSPull(
                id: request.jobId,
                code: request.code,
                timeoutMs: 1_500
            )
            _ = await pullSignal
        } else {
            await onStatus("Uploading \(request.displayFileName)…")
            _ = await UnLAPIClient.patchJob(
                id: request.jobId,
                phase: "uploading",
                status: "running",
                meta: [
                    "progressMessage": "Uploading \(request.displayFileName)… 99%",
                    "progressPercent": 99
                ]
            )
        }

        await onStatus(
            request.vpsOwned
                ? "Streaming \(request.displayFileName) to VPS…"
                : "Uploading \(request.displayFileName)…"
        )
        var streamMeta: [String: Any] = [
            "progressMessage": request.vpsOwned
                ? "Streaming \(request.displayFileName) to VPS…"
                : "Uploading \(request.displayFileName)… 99%",
            "progressPercent": 99
        ]
        if request.vpsOwned {
            streamMeta["readyForPull"] = true
            streamMeta["vpsOwned"] = true
        }
        _ = await UnLAPIClient.patchJob(
            id: request.jobId,
            phase: request.vpsOwned ? "pulling" : "uploading",
            status: "running",
            meta: streamMeta
        )

        for attempt in 1...3 {
            if attempt > 1 {
                await onStatus("Retrying VPS stream (\(attempt)/3)…")
            }
            let ok = await UnLAPIClient.uploadJobArtifact(
                id: request.jobId,
                code: request.code,
                fileURL: request.fileURL,
                fileName: request.displayFileName
            )
            if ok { return true }
        }
        return false
    }
}
