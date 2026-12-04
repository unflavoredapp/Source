import SwiftUI

/// Settings › Changelog — full release notes from 0.0.1 through the current train.
struct SettingsChangelogView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                header

                ForEach(AppChangelog.releases) { release in
                    releaseCard(release)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, tabBottomClearance)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("settings_changelog".localized)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("AppLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text("settings_changelog_heading".localized)
                    .font(.system(size: 17, weight: .semibold))
                Text(
                    "settings_changelog_range".localized(
                        arguments: [
                            "from": "0.0.1",
                            "to": AppChangelog.releases.first?.version ?? AppChangelog.currentVersion
                        ]
                    )
                )
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground).opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func releaseCard(_ release: AppChangelog.Release) -> some View {
        // Prefer an exact bundle match; otherwise highlight the newest entry.
        let isCurrent = release.version == AppChangelog.currentVersion
            || (AppChangelog.releases.first?.version == release.version
                && !AppChangelog.releases.contains(where: { $0.version == AppChangelog.currentVersion }))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("v\(release.version)")
                    .font(.system(size: 16, weight: .bold).monospacedDigit())
                    .foregroundStyle(isCurrent ? accent : .primary)

                if isCurrent {
                    Text("settings_changelog_current".localized)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(accent))
                }

                Spacer(minLength: 8)

                Text(release.dateLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }

            Text(release.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            VStack(alignment: .leading, spacing: 6) {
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
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground).opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isCurrent ? accent.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
