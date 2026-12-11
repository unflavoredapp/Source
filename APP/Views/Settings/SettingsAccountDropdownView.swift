import SwiftUI
import UIKit

/// Appearance → Account Dropdown — Look / corner / GIF for Apple ID + AS License panel.
struct SettingsAccountDropdownView: View {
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
                    .frame(height: 168)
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
                        range: AccountDropdownConfig.minCornerRadius...AccountDropdownConfig.maxCornerRadius
                    )
                } label: {
                    Label("chrome_bottom_look".localized, systemImage: "paintbrush")
                }
            } header: {
                HStack {
                    Text("chrome_account_dropdown".localized)
                    Spacer()
                    Button("reset".localized) {
                        tabBarStyleManager.resetAccountDropdownConfig()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(themeManager.accentColor)
                }
            } footer: {
                Text("chrome_account_dropdown_footer".localized)
                    .font(.caption)
            }

            ChromeBarGIFSettingsSection(slot: .account)
                .environmentObject(themeManager)
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("chrome_account_dropdown".localized)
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
            get: { tabBarStyleManager.accountDropdownConfig.appearance },
            set: { newValue in
                var config = tabBarStyleManager.accountDropdownConfig
                config.appearance = newValue
                tabBarStyleManager.accountDropdownConfig = config
            }
        )
    }

    private var cornerBinding: Binding<CGFloat> {
        Binding(
            get: { tabBarStyleManager.accountDropdownConfig.cornerRadius },
            set: { newValue in
                var config = tabBarStyleManager.accountDropdownConfig
                config.cornerRadius = newValue
                tabBarStyleManager.accountDropdownConfig = config
            }
        )
    }

    private func applyTint(_ color: Color) {
        var appearance = tabBarStyleManager.accountDropdownConfig.appearance
        appearance.setTint(color)
        var config = tabBarStyleManager.accountDropdownConfig
        config.appearance = appearance
        tabBarStyleManager.accountDropdownConfig = config
    }

    /// Mini signed-out Apple ID Login panel preview.
    private var previewCard: some View {
        let config = tabBarStyleManager.accountDropdownConfig
        let appearance = config.appearance
        let gif = barGiphy.account
        let radius = min(22, max(12, config.cornerRadius))

        return ZStack {
            Color.black.opacity(0.35)
            VStack(alignment: .leading, spacing: 8) {
                Text("apple_id_login_chip".localized)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.secondary)

                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 28)
                    .overlay(alignment: .leading) {
                        Text("enter_apple_id".localized)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                    }

                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 28)
                    .overlay(alignment: .leading) {
                        Text("enter_password".localized)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                    }

                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(themeManager.accentColor.opacity(0.85))
                    .frame(height: 30)
                    .overlay {
                        Text("add_account".localized)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(themeManager.accentColor)
                    Text("create_free_apple_id".localized)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: 260)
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
