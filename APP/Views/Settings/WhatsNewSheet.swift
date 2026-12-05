import SwiftUI

/// Legacy What's New sheet — kept for previews; launch uses `InAppPopupSheet` + `InAppPopupStore`.
struct WhatsNewSheet: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    let releases: [AppChangelog.Release]

    private var popup: InAppPopupStore.PresentedPopup {
        var notes: [String] = []
        for release in releases.prefix(5) {
            notes.append("v\(release.version) — \(release.title)")
            notes.append(contentsOf: release.notes.prefix(4))
        }
        return InAppPopupStore.PresentedPopup(
            id: "preview-whats-new",
            title: "whats_new_title".localized,
            heading: "whats_new_heading".localized,
            subtitle: "whats_new_subtitle".localized,
            notes: notes,
            url: nil,
            source: .localChangelog
        )
    }

    var body: some View {
        InAppPopupSheet(popup: popup) { _ in
            WhatsNewStore.markSeen()
            dismiss()
        }
        .environmentObject(themeManager)
    }
}

enum WhatsNewStore {
    static let lastSeenKey = "UnL.changelog.lastSeenVersion.v1"

    static var lastSeenVersion: String {
        UserDefaults.standard.string(forKey: lastSeenKey) ?? ""
    }

    static func markSeen(version: String? = nil) {
        let value = version
            ?? AppChangelog.releases.first?.version
            ?? AppChangelog.currentVersion
        UserDefaults.standard.set(value, forKey: lastSeenKey)
    }

    /// Releases newer than the last-seen version (by list order / semver-ish compare).
    static func unseenReleases() -> [AppChangelog.Release] {
        let last = lastSeenVersion
        if last.isEmpty {
            // First launch after install: don't spam the full history.
            return Array(AppChangelog.releases.prefix(1))
        }
        var out: [AppChangelog.Release] = []
        for release in AppChangelog.releases {
            if release.version == last { break }
            out.append(release)
        }
        return out
    }

    static var shouldPresent: Bool {
        !unseenReleases().isEmpty && lastSeenVersion != (AppChangelog.releases.first?.version ?? "")
    }
}
