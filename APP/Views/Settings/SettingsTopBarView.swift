import SwiftUI
import UIKit

/// Top bar settings — same preview + size + Look + GIF pattern as Bottom Bar.
struct SettingsTopBarView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var barGiphy = ChromeBarGiphyStore.shared

    @State private var showLook = false
    @State private var showTintPicker = false
    @State private var tintDraft = Color.blue

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private var sizePreset: FloatingTopBarSizePreset? {
        FloatingTopBarSizePreset.matching(tabBarStyleManager.topBarConfig)
    }

    var body: some View {
        List {
            Section {
                topBarPreview
                    .frame(maxWidth: .infinity)
                    .frame(height: 96)
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))

                Picker("chrome_top_layout".localized, selection: layoutBinding) {
                    ForEach(TopBarLayoutStyle.allCases) { layout in
                        Text(layout.titleKey.localized).tag(layout)
                    }
                }
                .pickerStyle(.segmented)

                Picker("chrome_bar_size".localized, selection: sizePresetBinding) {
                    ForEach(FloatingTopBarSizePreset.allCases) { preset in
                        Text(preset.titleKey.localized).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                DisclosureGroup(isExpanded: $showLook) {
                    FloatingChromeAppearanceControls(
                        appearance: topAppearanceBinding,
                        showTintPicker: $showTintPicker,
                        tintDraft: $tintDraft
                    )

                    FloatingChromePointSlider(
                        title: "floating_topbar_horizontal_padding".localized,
                        value: topBinding(\.horizontalPadding),
                        range: FloatingTopBarConfig.minHorizontalPadding...FloatingTopBarConfig.maxHorizontalPadding
                    )
                    FloatingChromePointSlider(
                        title: "floating_topbar_top_offset".localized,
                        value: topBinding(\.topOffset),
                        range: FloatingTopBarConfig.minTopOffset...FloatingTopBarConfig.maxTopOffset
                    )
                    FloatingChromePointSlider(
                        title: "floating_topbar_corner_radius".localized,
                        value: topBinding(\.cornerRadius),
                        range: FloatingTopBarConfig.minCornerRadius...FloatingTopBarConfig.maxCornerRadius
                    )
                } label: {
                    Label("chrome_bottom_look".localized, systemImage: "paintbrush")
                }
            } header: {
                HStack {
                    Text("chrome_top_bar".localized)
                    Spacer()
                    Button("reset".localized) {
                        tabBarStyleManager.resetTopBarConfig()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(themeManager.accentColor)
                }
            } footer: {
                Text(tabBarStyleManager.topBarLayout.hintKey.localized)
                    .font(.caption)
            }

            ChromeBarGIFSettingsSection(slot: .top)
                .environmentObject(themeManager)
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("chrome_top_bar".localized)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTintPicker, onDismiss: {
            applyTopTint(tintDraft)
        }) {
            NavigationView {
                ColorPickerView(selectedColor: $tintDraft)
                    .navigationTitle("floating_chrome_tint_color".localized)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("done".localized) { showTintPicker = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
    }

    private var layoutBinding: Binding<TopBarLayoutStyle> {
        Binding(
            get: { tabBarStyleManager.topBarLayout },
            set: { layout in
                tabBarStyleManager.topBarLayout = layout
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        )
    }

    private var sizePresetBinding: Binding<FloatingTopBarSizePreset> {
        Binding(
            get: { sizePreset ?? .standard },
            set: { preset in
                var config = tabBarStyleManager.topBarConfig
                config.applySizePreset(preset)
                tabBarStyleManager.topBarConfig = config
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        )
    }

    private func applyTopTint(_ color: Color) {
        var appearance = tabBarStyleManager.topBarConfig.appearance
        appearance.setTint(color)
        var config = tabBarStyleManager.topBarConfig
        config.appearance = appearance
        tabBarStyleManager.topBarConfig = config
    }

    private var topAppearanceBinding: Binding<FloatingChromeAppearance> {
        Binding(
            get: { tabBarStyleManager.topBarConfig.appearance },
            set: { newValue in
                var config = tabBarStyleManager.topBarConfig
                config.appearance = newValue
                tabBarStyleManager.topBarConfig = config
            }
        )
    }

    private func topBinding(_ keyPath: WritableKeyPath<FloatingTopBarConfig, CGFloat>) -> Binding<CGFloat> {
        Binding(
            get: { tabBarStyleManager.topBarConfig[keyPath: keyPath] },
            set: { newValue in
                var config = tabBarStyleManager.topBarConfig
                config[keyPath: keyPath] = newValue
                tabBarStyleManager.topBarConfig = config
            }
        )
    }

    /// Mini floating top chrome — mirrors Bottom Bar’s live preview card.
    private var topBarPreview: some View {
        let config = tabBarStyleManager.topBarConfig
        let appearance = config.appearance
        let gif = barGiphy.top
        let radius = min(22, max(12, config.cornerRadius * 0.7))
        let hPad = min(18, max(8, config.horizontalPadding))
        let tube = tabBarStyleManager.topBarLayout == .tube

        return ZStack {
            Color.black.opacity(0.35)
            VStack(spacing: 0) {
                Group {
                    if tube {
                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Image("AppLogo")
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 18, height: 18)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                Text(AirShareBrand.displayName)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "envelope")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(.white)
                                Text("2")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 3)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.red))
                                    .offset(x: 5, y: -4)
                            }
                            .frame(width: 22, height: 18)
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "bell")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(.white)
                                Text("9+")
                                    .font(.system(size: 7, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 3)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.red))
                                    .offset(x: 6, y: -4)
                            }
                            .frame(width: 24, height: 18)
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "paintpalette.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(themeManager.accentColor)
                            Image(systemName: "iphone")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(themeManager.accentColor)

                            Spacer(minLength: 4)

                            HStack(spacing: 5) {
                                Image("AppLogo")
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 16, height: 16)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                Text(AirShareBrand.displayName)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            Image(systemName: "bag.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(themeManager.accentColor)
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(themeManager.accentColor)
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(themeManager.accentColor)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .background {
                    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                    ZStack {
                        if appearance.useMaterial {
                            shape.fill(.ultraThinMaterial)
                        }
                        shape.fill(appearance.fillColor)
                        if gif.isActive {
                            ChromeBarGIFFill(media: gif)
                                .clipShape(shape)
                        }
                        if appearance.matchAccent || appearance.tintOpacity > 0.01 {
                            shape.fill(appearance.resolvedTintColor(accent: themeManager.accentColor))
                        }
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(appearance.borderOpacity), lineWidth: 1)
                )
                .padding(.horizontal, hPad)
                .padding(.top, 10 + min(10, config.topOffset * 0.5))

                Spacer(minLength: 0)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
