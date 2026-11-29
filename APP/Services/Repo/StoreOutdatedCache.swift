import Foundation

/// Background App Store version probes for repo list badges.
@MainActor
final class StoreOutdatedCache: ObservableObject {
    static let shared = StoreOutdatedCache()

    struct Entry: Equatable, Sendable {
        let storeVersion: String
        let repoVersion: String
        let storeNewer: Bool
        let probedAt: Date
        let error: String?
    }

    @Published private(set) var byBundle: [String: Entry] = [:]

    private var inFlight = Set<String>()
    private let freshTTL: TimeInterval = 10 * 60

    func entry(for bundle: String) -> Entry? { byBundle[bundle] }

    func isOutdated(_ bundle: String) -> Bool { byBundle[bundle]?.storeNewer == true }

    func storeVersionLabel(for bundle: String) -> String? {
        guard let e = byBundle[bundle], e.storeNewer else { return nil }
        return e.storeVersion
    }

    /// Seed / refresh a single entry from a detail-sheet probe.
    func byBundleOverride(
        bundle: String,
        storeVersion: String,
        repoVersion: String,
        storeNewer: Bool
    ) {
        byBundle[bundle] = Entry(
            storeVersion: storeVersion,
            repoVersion: repoVersion,
            storeNewer: storeNewer,
            probedAt: Date(),
            error: nil
        )
    }

    /// Probe visible groups (newest first). Skips fresh cache hits and in-flight lookups.
    func refresh(groups: [AppGroup], limit: Int = 16) {
        let slice = Array(groups.prefix(limit))
        guard !slice.isEmpty else { return }
        Task { await refreshAsync(groups: slice) }
    }

    func refreshAsync(groups: [AppGroup]) async {
        let region = AppStore.this.selectedAccount?.countryCode ?? "us"
        for g in groups {
            let key = g.bundle
            let repoVersion = g.latest.version
            if inFlight.contains(key) { continue }
            if let e = byBundle[key],
               e.error == nil,
               e.repoVersion == repoVersion,
               Date().timeIntervalSince(e.probedAt) < freshTTL {
                continue
            }
            inFlight.insert(key)
            defer { inFlight.remove(key) }

            do {
                guard AppStore.this.selectedAccount != nil else {
                    byBundle[key] = Entry(
                        storeVersion: "",
                        repoVersion: repoVersion,
                        storeNewer: false,
                        probedAt: Date(),
                        error: "Sign in to check Store updates"
                    )
                    continue
                }
                guard let hit = try await iTunesClient.shared.lookup(
                    bundleIdentifier: key,
                    countryCode: region
                ) else {
                    byBundle[key] = Entry(
                        storeVersion: "",
                        repoVersion: repoVersion,
                        storeNewer: false,
                        probedAt: Date(),
                        error: "Not on App Store"
                    )
                    continue
                }
                let newer = VersionCompare.isNewer(remote: hit.version, than: repoVersion)
                byBundle[key] = Entry(
                    storeVersion: hit.version,
                    repoVersion: repoVersion,
                    storeNewer: newer,
                    probedAt: Date(),
                    error: nil
                )
            } catch {
                byBundle[key] = Entry(
                    storeVersion: "",
                    repoVersion: repoVersion,
                    storeNewer: false,
                    probedAt: Date(),
                    error: error.localizedDescription
                )
            }
        }
    }
}
