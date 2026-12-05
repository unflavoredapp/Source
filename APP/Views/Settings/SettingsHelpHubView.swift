import SwiftUI

/// Settings › Help — AirGuide, Changelog, About as separate controllers.
struct SettingsHelpHubView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var contentLook = ContentLookStore.shared

    private var accent: Color { themeManager.accentColor }
    private var hideCaptions: Bool { contentLook.look.layout.hideSecondaryCaptions }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            Section {
                hubLink(
                    title: "mail_title".localized,
                    caption: "mail_settings_hint".localized,
                    systemImage: "envelope.fill"
                ) {
                    SettingsMailView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }

                hubLink(
                    title: "airguide_title".localized,
                    caption: "airguide_settings_hint".localized,
                    systemImage: "lightbulb.max.fill"
                ) {
                    SettingsAirGuideView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }

                hubLink(
                    title: "settings_changelog".localized,
                    caption: "settings_changelog_hint".localized,
                    systemImage: "list.bullet.rectangle.portrait"
                ) {
                    SettingsChangelogView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }

                hubLink(
                    title: "settings_about".localized,
                    caption: "settings_about_hint".localized,
                    systemImage: "info.circle"
                ) {
                    SettingsAboutView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }
            } footer: {
                Text("settings_help_footer".localized)
                    .font(.caption)
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_help".localized)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func hubLink<Destination: View>(
        title: String,
        caption: String,
        systemImage: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(contentLook.look.bodyFont(size: 16, weight: .medium))
                        .foregroundStyle(contentLook.look.titleColor(accent: accent, fallback: .primary))
                    if !hideCaptions {
                        Text(caption)
                            .font(contentLook.look.bodyFont(size: 12))
                            .foregroundStyle(contentLook.look.metadataColor(accent: accent))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } icon: {
                Image(systemName: systemImage)
            }
        }
    }
}
