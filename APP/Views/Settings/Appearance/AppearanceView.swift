import SwiftUI
import UIKit

/// Chrome + content Look hub — tint still lives on the top-bar palette icon.
struct AppearanceView: View {
    @EnvironmentObject var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var contentLook = ContentLookStore.shared

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private var hideCaptions: Bool { contentLook.look.layout.hideSecondaryCaptions }

    var body: some View {
        List {
            Section {
                chromeLink(
                    title: "chrome_bottom_bar".localized,
                    caption: "chrome_bottom_bar_footer".localized,
                    systemImage: "rectangle.bottomthird.inset.filled"
                ) {
                    SettingsTabBarView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }

                chromeLink(
                    title: "chrome_top_bar".localized,
                    caption: "chrome_top_bar_footer".localized,
                    systemImage: "rectangle.topthird.inset.filled"
                ) {
                    SettingsTopBarView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }

                chromeLink(
                    title: "chrome_account_dropdown".localized,
                    caption: "chrome_account_dropdown_hint".localized,
                    systemImage: FlatChrome.symbol(.account)
                ) {
                    SettingsAccountDropdownView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }

                chromeLink(
                    title: "chrome_theme_panel".localized,
                    caption: "chrome_theme_panel_hint".localized,
                    systemImage: FlatChrome.symbol(.theme)
                ) {
                    SettingsThemePanelView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }

                chromeLink(
                    title: "appearance_content_look".localized,
                    caption: "appearance_content_look_hint".localized,
                    systemImage: "rectangle.split.3x1.fill"
                ) {
                    SettingsContentLookView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                }

                chromeLink(
                    title: "live_island".localized,
                    caption: "live_island_desc".localized,
                    systemImage: "iphone.gen3"
                ) {
                    SettingsIslandView()
                        .environmentObject(themeManager)
                }
            } footer: {
                if !contentLook.look.layout.hideSectionFooters {
                    Text("settings_appearance_chrome_footer".localized)
                        .font(.caption)
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_appearance_color".localized)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chromeLink<Destination: View>(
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
                        .foregroundStyle(contentLook.look.titleColor(accent: themeManager.accentColor, fallback: .primary))
                    if !hideCaptions {
                        Text(caption)
                            .font(contentLook.look.bodyFont(size: 12))
                            .foregroundStyle(contentLook.look.metadataColor(accent: themeManager.accentColor))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } icon: {
                Image(systemName: systemImage)
            }
        }
    }
}
