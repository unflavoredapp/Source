import SwiftUI
import UIKit

/// Compact bottom bar + per-bar GIF — nested under Appearance.
struct SettingsTabBarView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var barGiphy = ChromeBarGiphyStore.shared

    @State private var showBottomLook = false
    @State private var showTabTintPicker = false
    @State private var tabTintDraft = Color.blue

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private var sizePreset: FloatingTabBarSizePreset? {
        FloatingTabBarSizePreset.matching(tabBarStyleManager.floatingConfig)
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    TabOrderSettingsView()
                        .environmentObject(themeManager)
                } label: {
                    Label("tab_order_title".localized, systemImage: "square.grid.2x2")
                }
            }

            Section {
                floatingPreview
                    .frame(maxWidth: .infinity)
                    .frame(height: 78)
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))

                Picker("chrome_bar_size".localized, selection: sizePresetBinding) {
                    ForEach(FloatingTabBarSizePreset.allCases) { preset in
                        Text(preset.titleKey.localized).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                DisclosureGroup(isExpanded: $showBottomLook) {
                    FloatingChromeAppearanceControls(
                        appearance: tabAppearanceBinding,
                        showTintPicker: $showTabTintPicker,
                        tintDraft: $tabTintDraft
                    )

                    FloatingChromePointSlider(
                        title: "floating_tabbar_horizontal_padding".localized,
                        value: tabBinding(\.horizontalPadding),
                        range: FloatingTabBarConfig.minHorizontalPadding...FloatingTabBarConfig.maxHorizontalPadding
                    )
                    FloatingChromePointSlider(
                        title: "floating_tabbar_bottom_offset".localized,
                        value: tabBinding(\.bottomOffset),
                        range: FloatingTabBarConfig.minBottomOffset...FloatingTabBarConfig.maxBottomOffset
                    )
                    FloatingChromePointSlider(
                        title: "floating_tabbar_height".localized,
                        value: tabBinding(\.height),
                        range: FloatingTabBarConfig.minHeight...FloatingTabBarConfig.maxHeight
                    )
                    FloatingChromePointSlider(
                        title: "floating_tabbar_corner_radius".localized,
                        value: tabBinding(\.cornerRadius),
                        range: FloatingTabBarConfig.minCornerRadius...FloatingTabBarConfig.maxCornerRadius
                    )
                } label: {
                    Label("chrome_bottom_look".localized, systemImage: "paintbrush")
                }
            } header: {
                sectionHeader(
                    title: "chrome_bottom_bar".localized,
                    reset: { tabBarStyleManager.resetActiveConfig() }
                )
            } footer: {
                Text("chrome_bottom_bar_footer".localized)
                    .font(.caption)
            }

            ChromeBarGIFSettingsSection(slot: .bottom)
                .environmentObject(themeManager)
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("chrome_bottom_bar".localized)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTabTintPicker, onDismiss: {
            applyTabTint(tabTintDraft)
        }) {
            NavigationView {
                ColorPickerView(selectedColor: $tabTintDraft)
                    .navigationTitle("floating_chrome_tint_color".localized)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("done".localized) { showTabTintPicker = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
    }

    private var sizePresetBinding: Binding<FloatingTabBarSizePreset> {
        Binding(
            get: { sizePreset ?? .standard },
            set: { preset in
                var config = tabBarStyleManager.floatingConfig
                config.applySizePreset(preset)
                tabBarStyleManager.floatingConfig = config
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        )
    }

    private func applyTabTint(_ color: Color) {
        var appearance = tabBarStyleManager.floatingConfig.appearance
        appearance.setTint(color)
        var config = tabBarStyleManager.floatingConfig
        config.appearance = appearance
        tabBarStyleManager.floatingConfig = config
    }

    private var tabAppearanceBinding: Binding<FloatingChromeAppearance> {
        Binding(
            get: { tabBarStyleManager.floatingConfig.appearance },
            set: { newValue in
                var config = tabBarStyleManager.floatingConfig
                config.appearance = newValue
                tabBarStyleManager.floatingConfig = config
            }
        )
    }

    private func tabBinding(_ keyPath: WritableKeyPath<FloatingTabBarConfig, CGFloat>) -> Binding<CGFloat> {
        Binding(
            get: { tabBarStyleManager.floatingConfig[keyPath: keyPath] },
            set: { newValue in
                var config = tabBarStyleManager.floatingConfig
                config[keyPath: keyPath] = newValue
                tabBarStyleManager.floatingConfig = config
            }
        )
    }

    private func sectionHeader(title: String, reset: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button("reset".localized) {
                reset()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(themeManager.accentColor)
        }
    }

    private var floatingPreview: some View {
        let appearance = tabBarStyleManager.floatingConfig.appearance
        let gif = barGiphy.bottom
        let height = min(54, max(40, tabBarStyleManager.floatingConfig.height * 0.55))
        return ZStack {
            Color.black.opacity(0.35)
            VStack {
                Spacer()
                HStack(spacing: 0) {
                    ForEach(TabEnum.barTabs, id: \.self) { tab in
                        VStack(spacing: 2) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(tab == .settings ? themeManager.accentColor : .white.opacity(0.55))
                            Text(tab.title)
                                .font(.system(size: 7, weight: .medium))
                                .foregroundStyle(tab == .settings ? themeManager.accentColor : .white.opacity(0.55))
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: height)
                .background {
                    ZStack {
                        if appearance.useMaterial {
                            Capsule(style: .continuous).fill(.ultraThinMaterial)
                        }
                        Capsule(style: .continuous).fill(appearance.fillColor)
                        if gif.isActive {
                            ChromeBarGIFFill(media: gif)
                                .clipShape(Capsule(style: .continuous))
                        }
                        if appearance.matchAccent || appearance.tintOpacity > 0.01 {
                            Capsule(style: .continuous).fill(appearance.resolvedTintColor(accent: themeManager.accentColor))
                        }
                    }
                }
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(appearance.borderOpacity), lineWidth: 1)
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
