import SwiftUI
import UIKit

/// Appearance → Theme Panel — Look / corner / GIF for the paint-palette dropdown.
struct SettingsThemePanelView: View {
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

    var body: some View {
        List {
            Section {
                previewCard
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))

                DisclosureGroup(isExpanded: $showLook) {
                    FloatingChromeAppearanceControls(
                        appearance: appearanceBinding,
                        showTintPicker: $showTintPicker,
                        tintDraft: $tintDraft
                    )

                    FloatingChromePointSlider(
                        title: "floating_topbar_corner_radius".localized,
                        value: cornerBinding,
                        range: ThemePanelConfig.minCornerRadius...ThemePanelConfig.maxCornerRadius
                    )
                } label: {
                    Label("chrome_bottom_look".localized, systemImage: "paintbrush")
                }
            } header: {
                HStack {
                    Text("chrome_theme_panel".localized)
                    Spacer()
                    Button("reset".localized) {
                        tabBarStyleManager.resetThemePanelConfig()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(themeManager.accentColor)
                }
            } footer: {
                Text("chrome_theme_panel_footer".localized)
                    .font(.caption)
            }

            ChromeBarGIFSettingsSection(slot: .theme)
                .environmentObject(themeManager)
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("chrome_theme_panel".localized)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTintPicker, onDismiss: {
            applyTint(tintDraft)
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

    private var appearanceBinding: Binding<FloatingChromeAppearance> {
        Binding(
            get: { tabBarStyleManager.themePanelConfig.appearance },
            set: { newValue in
                var config = tabBarStyleManager.themePanelConfig
                config.appearance = newValue
                tabBarStyleManager.themePanelConfig = config
            }
        )
    }

    private var cornerBinding: Binding<CGFloat> {
        Binding(
            get: { tabBarStyleManager.themePanelConfig.cornerRadius },
            set: { newValue in
                var config = tabBarStyleManager.themePanelConfig
                config.cornerRadius = newValue
                tabBarStyleManager.themePanelConfig = config
            }
        )
    }

    private func applyTint(_ color: Color) {
        var appearance = tabBarStyleManager.themePanelConfig.appearance
        appearance.setTint(color)
        var config = tabBarStyleManager.themePanelConfig
        config.appearance = appearance
        tabBarStyleManager.themePanelConfig = config
    }

    private var previewCard: some View {
        let config = tabBarStyleManager.themePanelConfig
        let appearance = config.appearance
        let gif = barGiphy.theme
        let radius = min(22, max(12, config.cornerRadius))

        return ZStack {
            Color.black.opacity(0.35)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(themeManager.accentColor)
                        .frame(width: 22, height: 22)
                    Text("#\(ThemePaletteController.shared.accentHex.uppercased())")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(themeManager.accentColor)
                }
                Text("chrome_theme_panel_preview_hint".localized)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: 220)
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
            .shadow(
                color: .black.opacity(appearance.shadowOpacity),
                radius: appearance.shadowRadius * 0.35,
                y: 4
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
