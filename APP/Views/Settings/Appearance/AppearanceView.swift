import SwiftUI
import UIKit

/// Chrome + content Look hub — tint still lives on the top-bar palette icon.
struct AppearanceView: View {
    @EnvironmentObject var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    SettingsTabBarView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("chrome_bottom_bar".localized)
                            Text("chrome_bottom_bar_footer".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "rectangle.bottomthird.inset.filled")
                    }
                }

                NavigationLink {
                    SettingsTopBarView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("chrome_top_bar".localized)
                            Text("chrome_top_bar_footer".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "rectangle.topthird.inset.filled")
                    }
                }

                NavigationLink {
                    SettingsAccountDropdownView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("chrome_account_dropdown".localized)
                            Text("chrome_account_dropdown_hint".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "person.crop.circle")
                    }
                }

                NavigationLink {
                    SettingsThemePanelView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("chrome_theme_panel".localized)
                            Text("chrome_theme_panel_hint".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "paintpalette.fill")
                    }
                }

                NavigationLink {
                    SettingsIslandView()
                        .environmentObject(themeManager)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settings_island".localized)
                            Text("settings_island_hint".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                }
            } footer: {
                Text("settings_appearance_chrome_footer".localized)
                    .font(.caption)
            }

            Section {
                Toggle(isOn: $themeManager.liquidGlassEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("appearance_liquid_glass".localized)
                        Text("appearance_liquid_glass_hint".localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(themeManager.accentColor)

                Toggle(isOn: $themeManager.waterEffectEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("appearance_water_effect".localized)
                        Text("appearance_water_effect_hint".localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(themeManager.accentColor)
                .disabled(!themeManager.liquidGlassEnabled)
                .opacity(themeManager.liquidGlassEnabled ? 1 : 0.45)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("appearance_content_canvas_opacity".localized)
                            .font(.system(size: 14))
                        Spacer()
                        Text(String(format: "%.0f%%", themeManager.contentCanvasOpacity * 100))
                            .font(.system(size: 14, weight: .medium, design: .monospaced))
                            .foregroundColor(themeManager.accentColor)
                    }
                    Slider(
                        value: Binding(
                            get: { themeManager.contentCanvasOpacity },
                            set: { themeManager.contentCanvasOpacity = $0 }
                        ),
                        in: 0.35...1,
                        step: 0.01
                    )
                    .tint(themeManager.accentColor)
                }
                .padding(.vertical, 4)
            } header: {
                Text("appearance_content_look".localized)
            } footer: {
                Text("appearance_content_look_footer".localized)
                    .font(.caption)
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_appearance_color".localized)
        .navigationBarTitleDisplayMode(.inline)
    }
}
