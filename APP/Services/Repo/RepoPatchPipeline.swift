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
        onPhase: @escaping (Phase, String) -> Void
    ) async throws -> Result {
        let repo = repoApp ?? group.latest
        do {
            try Task.checkCancellation()
            onPhase(.probing, "Checking App Store…")
            let probe = try await probe(bundleID: group.bundle, repoVersion: repo.version)

            try Task.checkCancellation()
            onPhase(.downloadingRepo, "Preparing repo IPA v\(repo.version)…")
            let repoIPA = try await ensureRepoIPA(repo)

            try Task.checkCancellation()
            onPhase(.downloadingStore, "Downloading \(probe.trackName) v\(probe.storeVersion)…")
            let storeHit = try await TelegramWorkerJobs.resolveApp(group.bundle)
            let encryptedIPA = try await TelegramWorkerJobs.fetch(app: storeHit) { message, _ in
                try? Task.checkCancellation()
                onPhase(.downloadingStore, message)
            }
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

            let skipNote = extracted.excludedCount > 0
                ? " (skipped \(extracted.excludedCount) already in Store)"
                : ""
            onPhase(
                .picking,
                "Pick injectables — \(extracted.injections.count) unique\(skipNote)"
            )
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

    private static func ensureRepoIPA(_ app: SourceApp) async throws -> URL {
        try Task.checkCancellation()
        if IPAInbox.has(app) {
            return IPAInbox.url(for: app)
        }
        guard app.downloadURL != nil else { throw PipelineError.noRepoIPA }
        do {
            let url = try await IPADownloader.shared.download(app) { (_: IPADownloader.ByteProgress) in
                try? Task.checkCancellation()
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
