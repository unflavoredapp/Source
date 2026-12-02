import SwiftUI
import UIKit

struct SettingsIslandView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var islandSettings = IslandSettings.shared
    @State private var showTintPicker = false
    @State private var tintDraft = Color.blue

    private var cutout: DeviceDisplayCutout { DeviceDisplayCutout.current }

    private var tabBottomClearance: CGFloat {
        let config = TabBarStyleManager.shared.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: $islandSettings.isEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("live_island".localized)
                        Text("live_island_desc".localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(SoundingToggleStyle())
            }

            Section {
                Toggle(isOn: $islandSettings.showsDownload) {
                    Label("live_island_download".localized, systemImage: "arrow.down.to.line")
                }
                .toggleStyle(SoundingToggleStyle())

                Toggle(isOn: $islandSettings.showsSign) {
                    Label("live_island_sign".localized, systemImage: "signature")
                }
                .toggleStyle(SoundingToggleStyle())

                Toggle(isOn: $islandSettings.showsDecrypt) {
                    Label("live_island_decrypt".localized, systemImage: "lock.open")
                }
                .toggleStyle(SoundingToggleStyle())

                Toggle(isOn: $islandSettings.showsInstall) {
                    Label("live_island_install".localized, systemImage: "shippingbox")
                }
                .toggleStyle(SoundingToggleStyle())
            }
            .disabled(!islandSettings.isEnabled)
            .opacity(islandSettings.isEnabled ? 1 : 0.45)

            Section {
                Toggle(isOn: $islandSettings.showsNotchIsland) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("live_island_notch".localized)
                        Text(notchSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(SoundingToggleStyle())

                if cutout == .dynamicIsland {
                    Toggle(isOn: $islandSettings.showsNotchIslandOnAllDevices) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("live_island_notch_all".localized)
                            Text("live_island_notch_all_desc".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(SoundingToggleStyle())
                }

                notchPreview
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            } header: {
                Text("live_island_notch_section".localized)
            }
            .disabled(!islandSettings.isEnabled)
            .opacity(islandSettings.isEnabled ? 1 : 0.45)

            Section {
                islandSlider(
                    title: "live_island_width".localized,
                    value: notchBinding(\.widthScale),
                    range: NotchIslandConfig.minWidthScale...NotchIslandConfig.maxWidthScale,
                    format: { String(format: "%.0f%%", $0 * 100) }
                )
                islandSlider(
                    title: "floating_topbar_horizontal_padding".localized,
                    value: notchBinding(\.horizontalPadding),
                    range: NotchIslandConfig.minHorizontalPadding...NotchIslandConfig.maxHorizontalPadding
                )
                islandSlider(
                    title: "floating_topbar_top_offset".localized,
                    value: notchBinding(\.topOffset),
                    range: NotchIslandConfig.minTopOffset...NotchIslandConfig.maxTopOffset
                )
                islandSlider(
                    title: "floating_tabbar_height".localized,
                    value: notchBinding(\.height),
                    range: NotchIslandConfig.minHeight...NotchIslandConfig.maxHeight
                )
                islandSlider(
                    title: "floating_topbar_corner_radius".localized,
                    value: notchBinding(\.cornerRadius),
                    range: NotchIslandConfig.minCornerRadius...NotchIslandConfig.maxCornerRadius
                )
            } header: {
                sectionHeader(
                    title: "live_island_layout".localized,
                    reset: { islandSettings.resetNotchConfig() }
                )
            }
            .disabled(!islandSettings.isEnabled || !islandSettings.showsNotchIsland)
            .opacity(islandSettings.isEnabled && islandSettings.showsNotchIsland ? 1 : 0.45)

            Section {
                appearanceControls
            } header: {
                Text("live_island_background".localized)
            }
            .disabled(!islandSettings.isEnabled || !islandSettings.showsNotchIsland)
            .opacity(islandSettings.isEnabled && islandSettings.showsNotchIsland ? 1 : 0.45)
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_island".localized)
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

    private var notchSubtitle: String {
        switch cutout {
        case .notch:
            return "live_island_notch_desc".localized
        case .dynamicIsland:
            return "live_island_notch_desc_di".localized
        case .none:
            return "live_island_notch_desc_none".localized
        }
    }

    // MARK: - Preview

    private var notchPreview: some View {
        let config = islandSettings.notchConfig
        let appearance = config.appearance
        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black)
            // Fake notch
            Capsule(style: .continuous)
                .fill(Color.black)
                .frame(width: 120, height: 28)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                .padding(.top, 8)

            HStack(spacing: 8) {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(themeManager.accentColor)
                Text("live_island_download".localized)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 4)
                Text("42%")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(themeManager.accentColor)
            }
            .padding(.horizontal, 12)
            .frame(width: 160, height: max(28, config.height * 0.85))
            .background {
                ZStack {
                    if appearance.useMaterial {
                        Capsule(style: .continuous).fill(.ultraThinMaterial)
                    }
                    Capsule(style: .continuous).fill(appearance.fillColor)
                    if appearance.tintOpacity > 0.01 {
                        Capsule(style: .continuous).fill(appearance.tintColor)
                    }
                }
            }
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(appearance.borderOpacity), lineWidth: 0.8)
            )
            .padding(.top, 34 + max(0, config.topOffset) * 0.5)
        }
        .frame(height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Appearance

    @ViewBuilder
    private var appearanceControls: some View {
        Toggle(isOn: appearanceBinding(\.useMaterial)) {
            Text("floating_chrome_frosted".localized)
                .font(.system(size: 14))
        }
        .tint(themeManager.accentColor)

        percentSlider(title: "floating_chrome_fill_opacity".localized, keyPath: \.fillOpacity)
        percentSlider(title: "floating_chrome_fill_brightness".localized, keyPath: \.fillBrightness)
        percentSlider(title: "floating_chrome_tint_opacity".localized, keyPath: \.tintOpacity)

        Button {
            let a = islandSettings.notchConfig.appearance
            tintDraft = Color(red: Double(a.tintRed), green: Double(a.tintGreen), blue: Double(a.tintBlue))
            showTintPicker = true
        } label: {
            HStack {
                Text("floating_chrome_tint_color".localized)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                Spacer()
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        islandSettings.notchConfig.appearance.tintColor
                            .opacity(max(0.25, islandSettings.notchConfig.appearance.tintOpacity))
                    )
                    .frame(width: 28, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                    )
            }
        }
        .buttonStyle(.plain)

        percentSlider(title: "floating_chrome_border_opacity".localized, keyPath: \.borderOpacity)
        percentSlider(title: "floating_chrome_shadow_opacity".localized, keyPath: \.shadowOpacity)
        islandSlider(
            title: "floating_chrome_shadow_radius".localized,
            value: Binding(
                get: { islandSettings.notchConfig.appearance.shadowRadius },
                set: { newValue in
                    var config = islandSettings.notchConfig
                    config.appearance.shadowRadius = newValue
                    islandSettings.notchConfig = config
                }
            ),
            range: 0...28
        )
    }

    // MARK: - Helpers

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

    private func notchBinding(_ keyPath: WritableKeyPath<NotchIslandConfig, CGFloat>) -> Binding<CGFloat> {
        Binding(
            get: { islandSettings.notchConfig[keyPath: keyPath] },
            set: { newValue in
                var config = islandSettings.notchConfig
                config[keyPath: keyPath] = newValue
                islandSettings.notchConfig = config
            }
        )
    }

    private func appearanceBinding(_ keyPath: WritableKeyPath<FloatingChromeAppearance, Bool>) -> Binding<Bool> {
        Binding(
            get: { islandSettings.notchConfig.appearance[keyPath: keyPath] },
            set: { newValue in
                var config = islandSettings.notchConfig
                config.appearance[keyPath: keyPath] = newValue
                islandSettings.notchConfig = config
            }
        )
    }

    private func percentSlider(
        title: String,
        keyPath: WritableKeyPath<FloatingChromeAppearance, CGFloat>
    ) -> some View {
        islandSlider(
            title: title,
            value: Binding(
                get: { islandSettings.notchConfig.appearance[keyPath: keyPath] },
                set: { newValue in
                    var config = islandSettings.notchConfig
                    config.appearance[keyPath: keyPath] = newValue
                    islandSettings.notchConfig = config
                }
            ),
            range: 0...1,
            format: { String(format: "%.0f%%", $0 * 100) },
            step: 0.01
        )
    }

    private func islandSlider(
        title: String,
        value: Binding<CGFloat>,
        range: ClosedRange<CGFloat>,
        format: ((CGFloat) -> String)? = nil,
        step: CGFloat = 1
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 14))
                Spacer()
                Text(format?(value.wrappedValue) ?? String(format: "%.0f pt", value.wrappedValue))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: value, in: range, step: step)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }

    private func applyTint(_ color: Color) {
        var config = islandSettings.notchConfig
        config.appearance.setTint(color)
        islandSettings.notchConfig = config
    }
}
