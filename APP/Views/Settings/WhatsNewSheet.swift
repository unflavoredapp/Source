import SwiftUI

/// Cold-start sheet: releases newer than the last-seen AppChangelog version.
struct WhatsNewSheet: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    let releases: [AppChangelog.Release]

    private var accent: Color { themeManager.accentColor }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("whats_new_heading".localized)
                        .font(.system(size: 22, weight: .bold))
                    Text("whats_new_subtitle".localized)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)

                    ForEach(releases) { release in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("v\(release.version)")
                                    .font(.system(size: 16, weight: .bold).monospacedDigit())
                                    .foregroundStyle(accent)
                                Spacer()
                                Text(release.dateLabel)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.tertiary)
                            }
                            Text(release.title)
                                .font(.system(size: 14, weight: .semibold))
                            ForEach(Array(release.notes.enumerated()), id: \.offset) { _, note in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(accent.opacity(0.85))
                                        .frame(width: 6, height: 6)
                                        .padding(.top, 6)
                                    Text(note)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(.secondarySystemBackground).opacity(0.92))
                        )
                    }
                }
                .padding(16)
            }
            .background {
                ContentCanvasBackground()
                    .environmentObject(themeManager)
            }
            .navigationTitle("whats_new_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("done".localized) {
                        WhatsNewStore.markSeen()
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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
