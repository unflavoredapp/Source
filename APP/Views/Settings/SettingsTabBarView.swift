import SwiftUI
import UIKit

/// Compact bottom bar + session GIF — nested under Appearance.
struct SettingsTabBarView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var giphy = SessionGiphyBackground.shared

    @State private var showBottomLook = false
    @State private var showTabTintPicker = false
    @State private var tabTintDraft = Color.blue
    @State private var pasteURL = ""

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
                    appearanceControls(
                        appearance: tabAppearanceBinding,
                        showPicker: $showTabTintPicker,
                        draft: $tabTintDraft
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

            Section {
                if giphy.isActive {
                    HStack {
                        Text("chrome_giphy_active".localized)
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Button("chrome_giphy_clear".localized) {
                            giphy.clear()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(themeManager.accentColor)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(giphy.curated) { clip in
                            Button {
                                giphy.select(clip)
                                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    AnimatedGIFView(url: clip.previewURL)
                                        .frame(width: 96, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    LinearGradient(
                                        colors: [.clear, .black.opacity(0.65)],
                                        startPoint: .center,
                                        endPoint: .bottom
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    Text(clip.title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(8)
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            giphy.selectedURL == clip.gifURL
                                                ? themeManager.accentColor
                                                : Color.white.opacity(0.12),
                                            lineWidth: giphy.selectedURL == clip.gifURL ? 2 : 1
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

                HStack(spacing: 8) {
                    TextField("chrome_giphy_paste".localized, text: $pasteURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13))
                    Button("chrome_giphy_apply".localized) {
                        giphy.applyPastedURL(pasteURL)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(themeManager.accentColor)
                    .disabled(pasteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                HStack(spacing: 8) {
                    TextField("chrome_giphy_search".localized, text: $giphy.searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13))
                        .onSubmit { Task { await giphy.search() } }
                    Button {
                        Task { await giphy.search() }
                    } label: {
                        if giphy.isSearching {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                    }
                    .foregroundStyle(themeManager.accentColor)
                }

                if let err = giphy.searchError, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !giphy.results.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(giphy.results) { clip in
                                Button {
                                    giphy.select(clip)
                                } label: {
                                    AnimatedGIFView(url: clip.previewURL)
                                        .frame(width: 72, height: 54)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if giphy.isActive {
                    percentSlider(title: "chrome_giphy_opacity".localized, value: $giphy.opacity)
                    percentSlider(title: "chrome_giphy_dim".localized, value: $giphy.dim)
                }
            } header: {
                Text("chrome_giphy_section".localized)
            } footer: {
                Text("chrome_giphy_footer".localized)
                    .font(.caption)
            }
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

    private func percentSlider(title: String, value: Binding<Double>) -> some View {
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

    private var floatingPreview: some View {
        let appearance = tabBarStyleManager.floatingConfig.appearance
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
                        if appearance.tintOpacity > 0.01 {
                            Capsule(style: .continuous).fill(appearance.tintColor)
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
