import Foundation

/// Hands a FairPlay IPA to the VPS the same way Signing grabs Library files:
/// scan `Documents/Decrypted`, see the finished IPA, then let the VPS pull it.
///
/// After FairPlay the phone offers the Library path and arms `request-pull`
/// immediately so the VPS grab / Library serve starts in seconds (NAT-safe).
/// The store-bot may also POST `request-pull` (idempotent recovery).
enum WebDecryptArtifactHandoff {
    struct Request {
        let jobId: String
        let code: String
        let fileURL: URL
        let displayFileName: String
        let fileBytes: Int64
        let vpsOwned: Bool
    }

    /// Folder Signing / Library use for decrypted IPAs.
    static var decryptedFolderURL: URL {
        DecryptedFilesView.folderURL
    }

    /// Resolve the on-disk IPA the way the signing sheet does (folder scan).
    static func resolveLibraryIPA(preferred: URL) -> URL {
        let manager = FileManager.default
        let folder = decryptedFolderURL
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)

        if manager.fileExists(atPath: preferred.path) {
            let values = try? preferred.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if values?.isDirectory != true, (values?.fileSize ?? 0) > 64 {
                return preferred
            }
        }

        let preferredName = preferred.lastPathComponent.lowercased()
        let urls = (try? manager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        )) ?? []

        let ipas = urls.filter { url in
            let ext = url.pathExtension.lowercased()
            guard ext == "ipa" else { return false }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            guard values?.isDirectory != true else { return false }
            return (values?.fileSize ?? 0) > 64
        }

        if let exact = ipas.first(where: { $0.lastPathComponent.lowercased() == preferredName }) {
            return exact
        }

        // Newest matching *-decrypted.ipa (FairPlay pack naming).
        let decrypted = ipas
            .filter { $0.lastPathComponent.lowercased().contains("-decrypted") }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return da > db
            }
        if let newest = decrypted.first {
            return newest
        }

        return preferred
    }

    /// Offer the Decrypted-folder IPA; for VPS jobs arm pull immediately, then serve.
    static func offerAndServePull(
        _ request: Request,
        onStatus: @MainActor (String) -> Void
    ) async -> Bool {
        let libraryURL = resolveLibraryIPA(preferred: request.fileURL)
        let bytes = (try? libraryURL.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            .map(Int64.init) ?? request.fileBytes

        if request.vpsOwned {
            await onStatus("Decrypted in Library · VPS grabbing \(request.displayFileName)…")
            _ = await UnLAPIClient.patchJob(
                id: request.jobId,
                phase: "ready_for_pull",
                status: "running",
                meta: [
                    "progressMessage": "Decrypted in Library · VPS grabbing \(request.displayFileName)",
                    "progressPercent": 98,
                    "readyForPull": true,
                    "vpsOwned": true,
                    "libraryPath": libraryURL.lastPathComponent,
                    "fileName": request.displayFileName,
                    "fileSize": bytes,
                    "fileBytes": bytes
                ]
            )

            // Self-arm the pull gate the instant Library has the IPA — do not idle
            // waiting for the bot's poll loop before serving bytes to the VPS.
            var armed = await UnLAPIClient.requestPull(id: request.jobId, code: request.code)
            if !armed {
                let deadline = Date().addingTimeInterval(2 * 60)
                while Date() < deadline {
                    if await UnLAPIClient.requestPull(id: request.jobId, code: request.code) {
                        armed = true
                        break
                    }
                    let pullAction = await UnLAPIClient.awaitVPSPull(
                        id: request.jobId,
                        code: request.code,
                        timeoutMs: 5_000
                    )
                    if pullAction == "stream" {
                        armed = true
                        break
                    }
                    if let current = await UnLAPIClient.fetchJob(id: request.jobId),
                       ["failed", "cancelled", "completed"].contains((current.status ?? "").lowercased()) {
                        break
                    }
                }
            }

            guard armed else {
                _ = await UnLAPIClient.patchJob(
                    id: request.jobId,
                    phase: "pull_timeout",
                    status: "failed",
                    error: "VPS did not grab the Library IPA in time"
                )
                await onStatus("VPS grab timed out")
                return false
            }

            await onStatus("VPS grabbing \(request.displayFileName) from Library…")
            _ = await UnLAPIClient.patchJob(
                id: request.jobId,
                phase: "pulling",
                status: "running",
                meta: [
                    "progressMessage": "VPS grabbing \(request.displayFileName) from Library…",
                    "progressPercent": 99,
                    "readyForPull": true,
                    "vpsOwned": true,
                    "libraryPath": libraryURL.lastPathComponent
                ]
            )

            return await serveFolderFile(
                jobId: request.jobId,
                code: request.code,
                fileURL: libraryURL,
                displayFileName: request.displayFileName,
                onStatus: onStatus,
                retryLabel: "VPS grab"
            )
        }

        // Classic website path (non-VPS): phone still posts the artifact.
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
        return await serveFolderFile(
            jobId: request.jobId,
            code: request.code,
            fileURL: libraryURL,
            displayFileName: request.displayFileName,
            onStatus: onStatus,
            retryLabel: "Upload"
        )
    }

    /// Serve bytes from the Library/Decrypted file after the VPS pull gate is armed.
    private static func serveFolderFile(
        jobId: String,
        code: String,
        fileURL: URL,
        displayFileName: String,
        onStatus: @MainActor (String) -> Void,
        retryLabel: String
    ) async -> Bool {
        for attempt in 1...3 {
            if attempt > 1 {
                await onStatus("Retrying \(retryLabel) (\(attempt)/3)…")
            }
            let ok = await UnLAPIClient.uploadJobArtifact(
                id: jobId,
                code: code,
                fileURL: fileURL,
                fileName: displayFileName
            )
            if ok { return true }
        }
        return false
    }
}
