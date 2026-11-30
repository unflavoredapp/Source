import Foundation

/// Decrypt the latest App Store build for a repo app, then harvest injectables
/// from the (usually older) repo IPA that are missing from the Store IPA.
@MainActor
enum RepoPatchPipeline {
    enum Phase: Equatable {
        case idle
        case probing
        case downloadingRepo
        case downloadingStore
        case decrypting
        case extracting
        case picking
        case handingOff
        case failed(String)
        case done
        case cancelled
    }

    struct Probe: Equatable {
        let repoVersion: String
        let storeVersion: String
        let storeNewer: Bool
        let trackId: Int
        let trackName: String
        let artworkURL: String?
    }

    struct Result: Sendable {
        let decryptedIPA: URL
        let candidates: [SigningInjection]
        let excludedCount: Int
        let storeVersion: String
        let repoVersion: String
    }

    /// Byte-level transfer snapshot for Library-style speed graphs during patch downloads.
    struct TransferSnapshot {
        let progress: Double
        let status: DownloadStatus
        let completedBytes: Int64
        let totalBytes: Int64
        let speed: String
        let remainingTime: TimeInterval
        let samples: [DownloadRuntime.SpeedSample]
        let error: String?

        static func from(runtime: DownloadRuntime) -> TransferSnapshot {
            TransferSnapshot(
                progress: runtime.progressValue,
                status: runtime.status,
                completedBytes: runtime.completedBytes,
                totalBytes: runtime.totalBytes,
                speed: runtime.speed,
                remainingTime: runtime.remainingTime,
                samples: runtime.speedSamples,
                error: runtime.error
            )
        }

        static func from(bytes: IPADownloader.ByteProgress, samples: [DownloadRuntime.SpeedSample], speed: String, remaining: TimeInterval) -> TransferSnapshot {
            let done = bytes.fraction >= 1
            return TransferSnapshot(
                progress: bytes.fraction,
                status: done ? .completed : .downloading,
                completedBytes: bytes.bytesWritten,
                totalBytes: bytes.bytesExpected,
                speed: speed,
                remainingTime: remaining,
                samples: samples,
                error: nil
            )
        }
    }

    enum PipelineError: LocalizedError, Equatable {
        case noAccount
        case notFound(String)
        case noRepoIPA
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noAccount: return "Sign in to an App Store account in Settings first."
            case .notFound(let b): return "App Store listing not found for \(b)."
            case .noRepoIPA: return "Download the repo IPA first so its dylibs can be extracted."
            case .cancelled: return "Cancelled."
            case .failed(let m): return m
            }
        }
    }

    static func probe(bundleID: String, repoVersion: String) async throws -> Probe {
        try Task.checkCancellation()
        guard AppStore.this.selectedAccount != nil else { throw PipelineError.noAccount }
        let region = AppStore.this.selectedAccount?.countryCode ?? "us"
        guard let hit = try await iTunesClient.shared.lookup(bundleIdentifier: bundleID, countryCode: region) else {
            throw PipelineError.notFound(bundleID)
        }
        let storeNewer = VersionCompare.isNewer(remote: hit.version, than: repoVersion)
        return Probe(
            repoVersion: repoVersion,
            storeVersion: hit.version,
            storeNewer: storeNewer,
            trackId: hit.trackId,
            trackName: hit.trackName,
            artworkURL: hit.artworkUrl512 ?? hit.artworkUrl100
        )
    }

    /// Full flow through extract. Caller presents injectable picker, then `finish(result:selected:)`.
    static func run(
        group: AppGroup,
        repoApp: SourceApp? = nil,
        onPhase: @escaping (Phase, String) -> Void,
        onTransfer: ((TransferSnapshot) -> Void)? = nil
    ) async throws -> Result {
        let repo = repoApp ?? group.latest
        do {
            try Task.checkCancellation()
            onPhase(.probing, "Checking App Store…")
            let probe = try await probe(bundleID: group.bundle, repoVersion: repo.version)

            try Task.checkCancellation()
            onPhase(.downloadingRepo, "Preparing repo IPA v\(repo.version)…")
            let repoIPA = try await ensureRepoIPA(repo, onTransfer: onTransfer)

            try Task.checkCancellation()
            onPhase(.downloadingStore, "Downloading \(probe.trackName) v\(probe.storeVersion)…")
            let storeHit = try await TelegramWorkerJobs.resolveApp(group.bundle)
            let encryptedIPA = try await TelegramWorkerJobs.fetch(
                app: storeHit,
                onProgress: { message, _ in
                    try? Task.checkCancellation()
                    onPhase(.downloadingStore, message)
                },
                onTransfer: { runtime in
                    try? Task.checkCancellation()
                    onTransfer?(TransferSnapshot.from(runtime: runtime))
                }
            )
            try Task.checkCancellation()

            onPhase(.decrypting, "Decrypting latest…")
            let decrypted = try await TelegramWorkerJobs.decrypt(ipaURL: encryptedIPA) { message, _ in
                try? Task.checkCancellation()
                onPhase(.decrypting, message)
            }
            try Task.checkCancellation()

            onPhase(.extracting, "Diffing injectables vs Store IPA…")
            let storeNames = (try? IPAInjectionExtractor.injectableNames(in: decrypted)) ?? []
            let extracted = try IPAInjectionExtractor.extractInjections(from: repoIPA, excluding: storeNames)
            try Task.checkCancellation()

            if extracted.injections.isEmpty {
                let note = extracted.excludedCount > 0
                    ? "Store already has those injectables"
                    : "No injectables in repo IPA"
                onPhase(.handingOff, "\(note) — opening signer")
            } else {
                let skipNote = extracted.excludedCount > 0
                    ? " (skipped \(extracted.excludedCount) already in Store)"
                    : ""
                onPhase(
                    .picking,
                    "Pick injectables — \(extracted.injections.count) unique\(skipNote)"
                )
            }
            // Dylibs first so tweak payloads aren't buried under app frameworks.
            let ordered = extracted.injections.sorted { lhs, rhs in
                if lhs.isFramework != rhs.isFramework { return !lhs.isFramework && rhs.isFramework }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return Result(
                decryptedIPA: decrypted,
                candidates: ordered,
                excludedCount: extracted.excludedCount,
                storeVersion: probe.storeVersion,
                repoVersion: repo.version
            )
        } catch is CancellationError {
            onPhase(.cancelled, "Cancelled")
            throw PipelineError.cancelled
        } catch let error as PipelineError {
            throw error
        } catch {
            if Task.isCancelled {
                onPhase(.cancelled, "Cancelled")
                throw PipelineError.cancelled
            }
            throw PipelineError.failed(error.localizedDescription)
        }
    }

    static func finish(result: Result, selected: [SigningInjection]) {
        SigningHandoff.shared.send(result.decryptedIPA, injections: selected, presentSheet: true)
    }

    private static func ensureRepoIPA(
        _ app: SourceApp,
        onTransfer: ((TransferSnapshot) -> Void)?
    ) async throws -> URL {
        try Task.checkCancellation()
        if IPAInbox.has(app) {
            return IPAInbox.url(for: app)
        }
        guard app.downloadURL != nil else { throw PipelineError.noRepoIPA }
        do {
            var samples: [DownloadRuntime.SpeedSample] = []
            var lastAt: Date?
            var lastBytes: Int64 = 0
            let started = Date()
            let url = try await IPADownloader.shared.download(app) { (bytes: IPADownloader.ByteProgress) in
                try? Task.checkCancellation()
                let now = Date()
                var measured: Double = 0
                if let lastAt {
                    let dt = now.timeIntervalSince(lastAt)
                    if dt > 0.05 {
                        measured = Double(max(0, bytes.bytesWritten - lastBytes)) / dt
                    }
                } else {
                    let dt = now.timeIntervalSince(started)
                    if dt > 0.05 {
                        measured = Double(max(0, bytes.bytesWritten)) / dt
                    }
                }
                let shouldSample = lastAt.map { now.timeIntervalSince($0) >= 0.2 || bytes.bytesWritten - lastBytes > 256 * 1024 } ?? true
                if shouldSample {
                    samples.append(
                        DownloadRuntime.SpeedSample(
                            time: now.timeIntervalSince1970,
                            bytes: bytes.bytesWritten,
                            speed: measured
                        )
                    )
                    if samples.count > 400 {
                        samples.removeFirst(samples.count - 400)
                    }
                    lastAt = now
                    lastBytes = bytes.bytesWritten
                }
                let speed = measured > 0
                    ? ByteCountFormatter.string(fromByteCount: Int64(measured), countStyle: .file) + "/s"
                    : ""
                let remaining: TimeInterval = (measured > 0 && bytes.bytesExpected > bytes.bytesWritten)
                    ? Double(bytes.bytesExpected - bytes.bytesWritten) / measured
                    : 0
                onTransfer?(TransferSnapshot.from(bytes: bytes, samples: samples, speed: speed, remaining: remaining))
            }
            try Task.checkCancellation()
            await IPAInbox.storeIcon(for: app)
            return url
        } catch is CancellationError {
            throw PipelineError.cancelled
        } catch {
            if Task.isCancelled { throw PipelineError.cancelled }
            throw PipelineError.failed(error.localizedDescription)
        }
    }
}
