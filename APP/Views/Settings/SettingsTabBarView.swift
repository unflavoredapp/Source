import SwiftUI
import UIKit

struct SettingsTabBarView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @State private var showTabTintPicker = false
    @State private var showTopTintPicker = false
    @State private var tabTintDraft = Color.blue
    @State private var topTintDraft = Color.blue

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
                    TabOrderSettingsView()
                        .environmentObject(themeManager)
                } label: {
                    Label("tab_order_title".localized, systemImage: "square.grid.2x2")
                }
            }

            Section {
                HStack(alignment: .center, spacing: 16) {
                    floatingPreview
                        .frame(width: 140, height: 72, alignment: .center)
                        .clipped()
                        .cornerRadius(10)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("tab_style_floating".localized)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.primary)
                        Text("tab_style_floating_desc".localized)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            } header: {
                Text("settings_tab_bar".localized)
            }

            Section {
                floatingSlider(
                    title: "floating_tabbar_horizontal_padding".localized,
                    value: tabBinding(\.horizontalPadding),
                    range: FloatingTabBarConfig.minHorizontalPadding...FloatingTabBarConfig.maxHorizontalPadding
                )
                floatingSlider(
                    title: "floating_tabbar_bottom_offset".localized,
                    value: tabBinding(\.bottomOffset),
                    range: FloatingTabBarConfig.minBottomOffset...FloatingTabBarConfig.maxBottomOffset
                )
                floatingSlider(
                    title: "floating_tabbar_height".localized,
                    value: tabBinding(\.height),
                    range: FloatingTabBarConfig.minHeight...FloatingTabBarConfig.maxHeight
                )
                floatingSlider(
                    title: "floating_tabbar_corner_radius".localized,
                    value: tabBinding(\.cornerRadius),
                    range: FloatingTabBarConfig.minCornerRadius...FloatingTabBarConfig.maxCornerRadius
                )
            } header: {
                sectionHeader(
                    title: "floating_tabbar_customize".localized,
                    reset: { tabBarStyleManager.resetActiveConfig() }
                )
            }

            Section {
                appearanceControls(
                    appearance: tabAppearanceBinding,
                    showPicker: $showTabTintPicker,
                    draft: $tabTintDraft
                )
            } header: {
                Text("floating_tabbar_background".localized)
            }

            Section {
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
            } header: {
                sectionHeader(
                    title: "floating_topbar_customize".localized,
                    reset: { tabBarStyleManager.resetTopBarConfig() }
                )
            }

            Section {
                appearanceControls(
                    appearance: topAppearanceBinding,
                    showPicker: $showTopTintPicker,
                    draft: $topTintDraft
                )
            } header: {
                Text("floating_topbar_background".localized)
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_tab_bar".localized)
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
        .sheet(isPresented: $showTopTintPicker, onDismiss: {
            applyTopTint(topTintDraft)
        }) {
            NavigationView {
                ColorPickerView(selectedColor: $topTintDraft)
                    .navigationTitle("floating_chrome_tint_color".localized)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("done".localized) { showTopTintPicker = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
    }

    private func applyTabTint(_ color: Color) {
        var appearance = tabBarStyleManager.floatingConfig.appearance
        appearance.setTint(color)
        var config = tabBarStyleManager.floatingConfig
        config.appearance = appearance
        tabBarStyleManager.floatingConfig = config
    }

    private func applyTopTint(_ color: Color) {
        var appearance = tabBarStyleManager.topBarConfig.appearance
        appearance.setTint(color)
        var config = tabBarStyleManager.topBarConfig
        config.appearance = appearance
        tabBarStyleManager.topBarConfig = config
    }

    // MARK: - Bindings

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

    // MARK: - Rows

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

    private func floatingSlider(title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 14))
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
                Text(title)
                    .font(.system(size: 14))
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
            title: "floating_chrome_fill_brightness".localized,
            value: Binding(
                get: { appearance.wrappedValue.fillBrightness },
                set: { appearance.wrappedValue.fillBrightness = $0 }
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

        percentSlider(
            title: "floating_chrome_border_opacity".localized,
            value: Binding(
                get: { appearance.wrappedValue.borderOpacity },
                set: { appearance.wrappedValue.borderOpacity = $0 }
            )
        )
        percentSlider(
            title: "floating_chrome_shadow_opacity".localized,
            value: Binding(
                get: { appearance.wrappedValue.shadowOpacity },
                set: { appearance.wrappedValue.shadowOpacity = $0 }
            )
        )
        floatingSlider(
            title: "floating_chrome_shadow_radius".localized,
            value: Binding(
                get: { appearance.wrappedValue.shadowRadius },
                set: { appearance.wrappedValue.shadowRadius = $0 }
            ),
            range: 0...28
        )
    }

    private var floatingPreview: some View {
        let appearance = tabBarStyleManager.floatingConfig.appearance
        return ZStack {
            Color.black
            VStack {
                Spacer()
                HStack(spacing: 0) {
                    ForEach(TabEnum.barTabs, id: \.self) { tab in
                        VStack(spacing: 2) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10))
                                .foregroundStyle(tab == .settings ? themeManager.accentColor : .white.opacity(0.45))
                            Text(tab.title)
                                .font(.system(size: 5.5, weight: .medium))
                                .foregroundStyle(tab == .settings ? themeManager.accentColor : .white.opacity(0.45))
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        }
                        .frame(maxWidth: .infinity)
                        .background(Color.clear)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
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
                        .strokeBorder(Color.white.opacity(appearance.borderOpacity), lineWidth: 1)
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
        }
    }
}
