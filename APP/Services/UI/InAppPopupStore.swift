import Foundation

/// Remote + local in-app popups (What's New / announcements) pushed from fairdump.com.
/// Targeted popups can address AS License codes, vendor IDs, and/or roles.
@MainActor
final class InAppPopupStore: ObservableObject {
    static let shared = InAppPopupStore()

    static let seenIDsKey = "AirShare.inAppPopup.seenIDs.v1"

    struct RemotePopup: Codable, Identifiable, Equatable {
        var id: String
        var title: String
        var heading: String?
        var body: String
        var notes: [String]?
        /// `whatsNew` | `announcement` | `alert`
        var style: String?
        var minVersion: String?
        var maxVersion: String?
        var expiresAt: String?
        var priority: Int?
        var url: URL?
        /// `all` (default) or `targeted`
        var audience: String?
        /// AS License codes this popup is limited to (when targeted).
        var codes: [String]?
        var targetCodes: [String]?
        var asCodes: [String]?
        /// `identifierForVendor` strings (case-insensitive).
        var vendorIDs: [String]?
        var vendors: [String]?
        var devices: [String]?
        /// Role names: standard, vip, premium, operator, …
        var roles: [String]?
        var privileges: [String]?
    }

    struct Feed: Codable {
        var updatedAt: String?
        var targeted: Bool?
        var code: String?
        var popups: [RemotePopup]
    }

    struct PresentedPopup: Identifiable, Equatable {
        var id: String
        var title: String
        var heading: String
        var subtitle: String?
        var notes: [String]
        var url: URL?
        var source: Source

        enum Source: Equatable {
            case localChangelog
            case remote
        }
    }

    /// Writable so SwiftUI `.sheet(item:)` can clear on dismiss (`$store.pending`).
    @Published var pending: PresentedPopup?
    @Published private(set) var lastFetchError: String?

    private var queue: [PresentedPopup] = []
    private var fetching = false

    private init() {}

    private var seenIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.seenIDsKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: Self.seenIDsKey) }
    }

    func markSeen(_ id: String) {
        var seen = seenIDs
        seen.insert(id)
        seenIDs = seen
        if pending?.id == id {
            pending = nil
        }
        presentNext()
    }

    /// Cold start: local What's New first, then any remote push popups (device-filtered).
    func prepareLaunchPopups() async {
        enqueueLocalWhatsNewIfNeeded()
        await refreshRemote(force: false)
        presentNext()
    }

    func refreshRemote(force: Bool) async {
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }

        do {
            var request = URLRequest(url: AirShareBrand.popupsURL)
            request.timeoutInterval = 15
            request.cachePolicy = force ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("\(AirShareBrand.userAgentPrefix)/Popups", forHTTPHeaderField: "User-Agent")

            let fingerprint = InstallFingerprintStore.shared
            let code = fingerprint.code
            if !code.isEmpty {
                AirShareBrand.applyLicenseHeaders(to: &request, code: code)
            }
            let vendor = fingerprint.log.vendorID
            if !vendor.isEmpty, vendor != "unknown" {
                request.setValue(vendor, forHTTPHeaderField: "X-AirShare-Vendor")
            }
            request.setValue(fingerprint.privilege.rawValue, forHTTPHeaderField: "X-AirShare-Role")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let feed = try JSONDecoder().decode(Feed.self, from: data)
            lastFetchError = nil
            enqueueRemote(feed.popups)
            if pending == nil { presentNext() }
        } catch {
            lastFetchError = error.localizedDescription
        }
    }

    private func enqueueLocalWhatsNewIfNeeded() {
        guard WhatsNewStore.shouldPresent else { return }
        let releases = WhatsNewStore.unseenReleases()
        guard !releases.isEmpty else { return }
        let id = "local-changelog-\(releases.first?.version ?? AppChangelog.currentVersion)"
        guard !seenIDs.contains(id), !queue.contains(where: { $0.id == id }), pending?.id != id else { return }

        var notes: [String] = []
        for release in releases.prefix(5) {
            notes.append("v\(release.version) — \(release.title)")
            notes.append(contentsOf: release.notes.prefix(4))
        }
        queue.append(
            PresentedPopup(
                id: id,
                title: "whats_new_title".localized,
                heading: "whats_new_heading".localized,
                subtitle: "whats_new_subtitle".localized,
                notes: notes,
                url: nil,
                source: .localChangelog
            )
        )
    }

    /// Immediate admin-pushed sheet (also used when action arrives over SSE before /popups refresh).
    func enqueueAdminPopup(id: String, title: String, body: String, url: URL? = nil) {
        guard !id.isEmpty, !seenIDs.contains(id) else { return }
        guard pending?.id != id, !queue.contains(where: { $0.id == id }) else { return }
        let notes = body
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        queue.insert(
            PresentedPopup(
                id: id,
                title: title.isEmpty ? AirShareBrand.displayName : title,
                heading: title.isEmpty ? AirShareBrand.displayName : title,
                subtitle: nil,
                notes: notes.isEmpty ? [body] : notes,
                url: url,
                source: .remote
            ),
            at: 0
        )
        presentNext()
    }

    private func enqueueRemote(_ popups: [RemotePopup]) {
        let appVersion = UpdateChecker.shared.currentVersion
        let fingerprint = InstallFingerprintStore.shared
        let deviceCode = fingerprint.code.uppercased()
        let deviceVendor = fingerprint.log.vendorID.lowercased()
        let deviceRole = fingerprint.privilege.rawValue.lowercased()
        let now = Date()
        let sorted = popups.sorted { ($0.priority ?? 0) > ($1.priority ?? 0) }
        for popup in sorted {
            guard !popup.id.isEmpty else { continue }
            guard !seenIDs.contains(popup.id) else { continue }
            guard !queue.contains(where: { $0.id == popup.id }) else { continue }
            if pending?.id == popup.id { continue }
            if let minV = popup.minVersion, !minV.isEmpty, Self.compareVersion(appVersion, minV) < 0 { continue }
            if let maxV = popup.maxVersion, !maxV.isEmpty, Self.compareVersion(appVersion, maxV) > 0 { continue }
            if let exp = popup.expiresAt, let date = Self.parseDate(exp), date < now { continue }
            guard Self.matchesAudience(popup, code: deviceCode, vendor: deviceVendor, role: deviceRole) else {
                continue
            }

            let notes = popup.notes ?? popup.body
                .components(separatedBy: CharacterSet.newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            queue.append(
                PresentedPopup(
                    id: popup.id,
                    title: popup.title.isEmpty ? "whats_new_title".localized : popup.title,
                    heading: (popup.heading?.isEmpty == false) ? popup.heading! : popup.title,
                    subtitle: popup.style == "whatsNew" ? "whats_new_subtitle".localized : nil,
                    notes: notes.isEmpty ? [popup.body] : notes,
                    url: popup.url,
                    source: .remote
                )
            )
        }
    }

    /// Broadcast when no target lists; otherwise require a codes / vendor / role hit.
    private static func matchesAudience(
        _ popup: RemotePopup,
        code: String,
        vendor: String,
        role: String
    ) -> Bool {
        let codes = ((popup.codes ?? []) + (popup.targetCodes ?? []) + (popup.asCodes ?? []))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }
        let vendors = ((popup.vendorIDs ?? []) + (popup.vendors ?? []) + (popup.devices ?? []))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        let roles = ((popup.roles ?? []) + (popup.privileges ?? []))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        let audience = (popup.audience ?? "").lowercased()
        let targeted = audience == "targeted" || audience == "codes"
            || !codes.isEmpty || !vendors.isEmpty || !roles.isEmpty
        guard targeted else { return true }

        if !codes.isEmpty, codes.contains(code) { return true }
        if !vendors.isEmpty, !vendor.isEmpty, vendors.contains(vendor) { return true }
        if !roles.isEmpty, roles.contains(role) { return true }
        return false
    }

    private func presentNext() {
        guard pending == nil else { return }
        guard !queue.isEmpty else { return }
        pending = queue.removeFirst()
    }

    private static func parseDate(_ raw: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }

    /// Rough semver compare: a < b → -1, equal → 0, a > b → 1
    private static func compareVersion(_ a: String, _ b: String) -> Int {
        let ap = a.split(separator: ".").compactMap { Int($0) }
        let bp = b.split(separator: ".").compactMap { Int($0) }
        let n = max(ap.count, bp.count)
        for i in 0..<n {
            let av = i < ap.count ? ap[i] : 0
            let bv = i < bp.count ? bp[i] : 0
            if av < bv { return -1 }
            if av > bv { return 1 }
        }
        return 0
    }
}
