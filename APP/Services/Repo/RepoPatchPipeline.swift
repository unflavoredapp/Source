import Foundation

/// Decrypt the latest App Store build for a repo app, then inject dylibs/frameworks
/// harvested from the (usually older) repo IPA into the signing sheet.
@MainActor
enum RepoPatchPipeline {
    enum Phase: Equatable {
        case idle
        case probing
        case downloadingRepo
        case downloadingStore
        case decrypting
        case extracting
        case handingOff
        case failed(String)
        case done
    }

    struct Probe: Equatable {
        let repoVersion: String
        let storeVersion: String
        let storeNewer: Bool
        let trackId: Int
        let trackName: String
        let artworkURL: String?
    }

    enum PipelineError: LocalizedError {
        case noAccount
        case notFound(String)
        case noRepoIPA
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noAccount: return "Sign in to an App Store account in Settings first."
            case .notFound(let b): return "App Store listing not found for \(b)."
            case .noRepoIPA: return "Download the repo IPA first so its dylibs can be extracted."
            case .failed(let m): return m
            }
        }
    }

    static func probe(bundleID: String, repoVersion: String) async throws -> Probe {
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

    /// Full flow: ensure repo IPA → download+decrypt Store latest → extract injectables → open Sign sheet.
    static func run(
        group: AppGroup,
        repoApp: SourceApp? = nil,
        onPhase: @escaping (Phase, String) -> Void
    ) async throws {
        let repo = repoApp ?? group.latest
        onPhase(.probing, "Checking App Store…")
        let probe = try await probe(bundleID: group.bundle, repoVersion: repo.version)

        onPhase(.downloadingRepo, "Preparing repo IPA v\(repo.version)…")
        let repoIPA = try await ensureRepoIPA(repo)

        onPhase(.downloadingStore, "Downloading \(probe.trackName) v\(probe.storeVersion)…")
        let storeHit = try await TelegramWorkerJobs.resolveApp(group.bundle)
        let encryptedIPA = try await TelegramWorkerJobs.fetch(app: storeHit) { message, _ in
            onPhase(.downloadingStore, message)
        }

        onPhase(.decrypting, "Decrypting latest…")
        let decrypted = try await TelegramWorkerJobs.decrypt(ipaURL: encryptedIPA) { message, _ in
            onPhase(.decrypting, message)
        }

        onPhase(.extracting, "Extracting dylibs from repo IPA…")
        let injections = try IPAInjectionExtractor.extractInjections(from: repoIPA)

        onPhase(.handingOff, "Opening signer with \(injections.count) injectable\(injections.count == 1 ? "" : "s")…")
        SigningHandoff.shared.send(decrypted, injections: injections, presentSheet: true)
        onPhase(.done, "Ready to sign")
    }

    private static func ensureRepoIPA(_ app: SourceApp) async throws -> URL {
        if IPAInbox.has(app) {
            return IPAInbox.url(for: app)
        }
        guard app.downloadURL != nil else { throw PipelineError.noRepoIPA }
        do {
            let url = try await IPADownloader.shared.download(app) { _ in }
            await IPAInbox.storeIcon(for: app)
            return url
        } catch {
            throw PipelineError.failed(error.localizedDescription)
        }
    }
}
