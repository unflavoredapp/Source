import SwiftUI
import UIKit

/// Floating top-bar layout + look — advanced chrome under Appearance.
struct SettingsTopBarView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    @State private var showLayout = true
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
                DisclosureGroup(isExpanded: $showLayout) {
                    floatingSlider(
                        title: "floating_topbar_horizontal_padding".localized,
                        value: topBinding(\.horizontalPadding),
                        range: FloatingTopBarConfig.minHorizontalPadding...FloatingTopBarConfig.maxHorizontalPadding
                    )
                    floatingSlider(
                        title: "floating_topbar_top_offset".localized,
                        value: topBinding(\.topOffset),
                        range: FloatingTopBarConfig.minTopOffset...FloatingTopBarConfig.maxTopOffset
                    )
                    floatingSlider(
                        title: "floating_topbar_corner_radius".localized,
                        value: topBinding(\.cornerRadius),
                        range: FloatingTopBarConfig.minCornerRadius...FloatingTopBarConfig.maxCornerRadius
                    )
                } label: {
                    Label("floating_topbar_customize".localized, systemImage: "rectangle.topthird.inset.filled")
                }

                DisclosureGroup(isExpanded: $showLook) {
                    appearanceControls(
                        appearance: topAppearanceBinding,
                        showPicker: $showTintPicker,
                        draft: $tintDraft
                    )
                } label: {
                    Label("floating_topbar_background".localized, systemImage: "drop")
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
                Text("chrome_top_bar_footer".localized)
                    .font(.caption)
            }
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

    private func floatingSlider(title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: "%.0f pt", value.wrappedValue))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: value, in: range, step: 1)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }

    private func percentSlider(title: String, value: Binding<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: "%.0f%%", value.wrappedValue * 100))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: value, in: 0...1, step: 0.01)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func appearanceControls(
        appearance: Binding<FloatingChromeAppearance>,
        showPicker: Binding<Bool>,
        draft: Binding<Color>
    ) -> some View {
        Toggle(isOn: Binding(
            get: { appearance.wrappedValue.useMaterial },
            set: { appearance.wrappedValue.useMaterial = $0 }
        )) {
            Text("floating_chrome_frosted".localized)
                .font(.system(size: 14))
        }
        .tint(themeManager.accentColor)

        percentSlider(
            title: "floating_chrome_fill_opacity".localized,
            value: Binding(
                get: { appearance.wrappedValue.fillOpacity },
                set: { appearance.wrappedValue.fillOpacity = $0 }
            )
        )

        percentSlider(
            title: "floating_chrome_tint_opacity".localized,
            value: Binding(
                get: { appearance.wrappedValue.tintOpacity },
                set: { appearance.wrappedValue.tintOpacity = $0 }
            )
        )

        Button {
            let a = appearance.wrappedValue
            draft.wrappedValue = Color(
                red: Double(a.tintRed),
                green: Double(a.tintGreen),
                blue: Double(a.tintBlue)
            )
            showPicker.wrappedValue = true
        } label: {
            HStack {
                Text("floating_chrome_tint_color".localized)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                Spacer()
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(appearance.wrappedValue.tintColor.opacity(max(0.25, appearance.wrappedValue.tintOpacity)))
                    .frame(width: 28, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                    )
            }
        }
        .buttonStyle(.plain)
    }
}
