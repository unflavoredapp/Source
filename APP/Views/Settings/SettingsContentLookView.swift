import SwiftUI
import UIKit

/// Appearance → Content Look — surfaces, type, icons, layout cleanup.
/// Visual only: no free-form text / rebranding.
struct SettingsContentLookView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var store = ContentLookStore.shared

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            surfacesSection
            typeSection
            iconsSection
            layoutSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("appearance_content_look".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("reset".localized) {
                    store.reset()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                .foregroundColor(themeManager.accentColor)
            }
        }
    }

    // MARK: Surfaces

    private var surfacesSection: some View {
        Section {
            previewCard
                .frame(maxWidth: .infinity)
                .frame(height: 168)
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .listRowBackground(Color.clear)

            brightnessSlider(title: "content_look_canvas".localized, value: binding(\.canvasBrightness))
            brightnessSlider(title: "content_look_row".localized, value: binding(\.rowBrightness))
            brightnessSlider(title: "content_look_elevated".localized, value: binding(\.elevatedBrightness))
            percentSlider(
                title: "content_look_hairline".localized,
                value: binding(\.hairlineOpacity),
                range: ContentLook.minHairline...ContentLook.maxHairline
            )
            FloatingChromePointSlider(
                title: "content_look_card_radius".localized,
                value: binding(\.cardCornerRadius),
                range: ContentLook.minCornerRadius...ContentLook.maxCornerRadius,
                step: 1
            )
            percentSlider(
                title: "content_look_wash".localized,
                value: binding(\.washOpacity),
                range: ContentLook.minWash...ContentLook.maxWash
            )
            percentSlider(
                title: "content_look_surface_tint".localized,
                value: binding(\.surfaceTint),
                range: ContentLook.minSurfaceTint...ContentLook.maxSurfaceTint
            )
            // Fractional range — step must be << 1 or UISlider asserts / jetsams on layout.
            scaleSlider(
                title: "content_look_row_padding".localized,
                value: binding(\.rowPaddingScale),
                range: ContentLook.minRowPadding...ContentLook.maxRowPadding
            )
        } header: {
            Text("content_look_section_surfaces".localized)
        } footer: {
            if !store.look.layout.hideSectionFooters {
                Text("appearance_content_look_footer".localized)
                    .font(.caption)
            }
        }
    }

    // MARK: Type

    private var typeSection: some View {
        Section {
            Picker("content_look_font_design".localized, selection: fontDesignBinding) {
                ForEach(ContentFontDesign.allCases) { design in
                    Text(design.titleKey.localized).tag(design)
                }
            }
            .tint(themeManager.accentColor)

            Picker("content_look_title_weight".localized, selection: titleWeightBinding) {
                ForEach(ContentTitleWeight.allCases) { weight in
                    Text(weight.titleKey.localized).tag(weight)
                }
            }
            .tint(themeManager.accentColor)

            scaleSlider(
                title: "content_look_title_scale".localized,
                value: binding(\.titleScale),
                range: ContentLook.minTypeScale...ContentLook.maxTypeScale
            )
            scaleSlider(
                title: "content_look_body_scale".localized,
                value: binding(\.bodyScale),
                range: ContentLook.minTypeScale...ContentLook.maxTypeScale
            )

            Toggle(isOn: layoutBinding(\.accentTitles)) {
                Text("content_look_accent_titles".localized)
                    .font(.system(size: 14))
            }
            .tint(themeManager.accentColor)

            Toggle(isOn: layoutBinding(\.accentMetadata)) {
                Text("content_look_accent_metadata".localized)
                    .font(.system(size: 14))
            }
            .tint(themeManager.accentColor)
        } header: {
            Text("content_look_section_type".localized)
        } footer: {
            if !store.look.layout.hideSectionFooters {
                Text("content_look_type_footer".localized)
                    .font(.caption)
            }
        }
    }

    // MARK: Icons

    private var iconsSection: some View {
        Section {
            ForEach(ContentIconRole.allCases) { role in
                iconPickerRow(role)
            }
        } header: {
            Text("content_look_section_icons".localized)
        } footer: {
            if !store.look.layout.hideSectionFooters {
                Text("content_look_icons_footer".localized)
                    .font(.caption)
            }
        }
    }

    private func iconPickerRow(_ role: ContentIconRole) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(role.titleKey.localized)
                .font(.system(size: 14, weight: .medium))

            // Grid — never nest a horizontal ScrollView inside List (layout crash on scroll).
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 40), spacing: 8)],
                spacing: 8
            ) {
                ForEach(role.candidates, id: \.self) { symbol in
                    let selected = store.look.icons[role] == symbol
                    Button {
                        store.setIcon(role, symbol: symbol)
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(selected ? themeManager.accentColor : Color.white.opacity(0.7))
                            .frame(width: 40, height: 40)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? themeManager.accentColor.opacity(0.18) : FlatChrome.elevated)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        selected ? themeManager.accentColor.opacity(0.7) : FlatChrome.hairline,
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(symbol)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Layout

    private var layoutSection: some View {
        Section {
            Picker("content_look_density".localized, selection: densityBinding) {
                ForEach(ContentListDensity.allCases) { density in
                    Text(density.titleKey.localized).tag(density)
                }
            }
            .tint(themeManager.accentColor)

            Toggle(isOn: layoutBinding(\.iconOnlyTabBar)) {
                labelStack(
                    title: "content_look_icon_only_tabs".localized,
                    caption: "content_look_icon_only_tabs_hint".localized
                )
            }
            .tint(themeManager.accentColor)

            Toggle(isOn: layoutBinding(\.hideSecondaryCaptions)) {
                labelStack(
                    title: "content_look_hide_captions".localized,
                    caption: "content_look_hide_captions_hint".localized
                )
            }
            .tint(themeManager.accentColor)

            Toggle(isOn: layoutBinding(\.hideSectionFooters)) {
                labelStack(
                    title: "content_look_hide_footers".localized,
                    caption: "content_look_hide_footers_hint".localized
                )
            }
            .tint(themeManager.accentColor)
        } header: {
            Text("content_look_section_layout".localized)
        } footer: {
            if !store.look.layout.hideSectionFooters {
                Text("content_look_layout_footer".localized)
                    .font(.caption)
            }
        }
    }

    @ViewBuilder
    private func labelStack(title: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14))
            if !store.look.layout.hideSecondaryCaptions {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Bindings

    private func binding(_ keyPath: WritableKeyPath<ContentLook, CGFloat>) -> Binding<CGFloat> {
        Binding(
            get: { store.look[keyPath: keyPath] },
            set: { newValue in
                var look = store.look
                look[keyPath: keyPath] = newValue
                store.look = look
            }
        )
    }

    private var fontDesignBinding: Binding<ContentFontDesign> {
        Binding(
            get: { store.look.fontDesign },
            set: { newValue in
                var look = store.look
                look.fontDesign = newValue
                store.look = look
            }
        )
    }

    private var titleWeightBinding: Binding<ContentTitleWeight> {
        Binding(
            get: { store.look.titleWeight },
            set: { newValue in
                var look = store.look
                look.titleWeight = newValue
                store.look = look
            }
        )
    }

    private var densityBinding: Binding<ContentListDensity> {
        Binding(
            get: { store.look.layout.density },
            set: { newValue in
                var look = store.look
                look.layout.density = newValue
                store.look = look
            }
        )
    }

    private func layoutBinding(_ keyPath: WritableKeyPath<ContentLayoutPrefs, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.look.layout[keyPath: keyPath] },
            set: { newValue in
                var look = store.look
                look.layout[keyPath: keyPath] = newValue
                store.look = look
            }
        )
    }

    private func brightnessSlider(title: String, value: Binding<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: "%.0f%%", value.wrappedValue * 100))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: value, in: ContentLook.minBrightness...ContentLook.maxBrightness, step: 0.01)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }

    private func percentSlider(title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: "%.0f%%", value.wrappedValue * 100))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: value, in: range, step: 0.01)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }

    /// Fractional multipliers (type scale / row padding) — never use integer `pt` step.
    private func scaleSlider(title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: "%.2f×", value.wrappedValue))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: value, in: range, step: 0.01)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }

    private var previewCard: some View {
        let look = store.look
        let accent = themeManager.accentColor
        return ZStack {
            look.canvasColor
            RadialGradient(
                colors: [accent.opacity(0.22), .clear],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 180
            )
            RadialGradient(
                colors: [accent.opacity(0.10), .clear],
                center: .bottomLeading,
                startRadius: 0,
                endRadius: 180
            )
            if look.washOpacity > 0.01 {
                accent.opacity(Double(look.washOpacity))
            }

            VStack(spacing: 10 * look.effectiveRowPaddingScale) {
                HStack(spacing: 10) {
                    Image(systemName: look.icons.tabBrowse)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(accent.opacity(0.85))
                        )
                    VStack(alignment: .leading, spacing: 4) {
                        Text("content_look_preview_title".localized)
                            .font(look.titleFont(size: 13))
                            .foregroundStyle(look.titleColor(accent: accent, fallback: .white))
                        Text("content_look_preview_meta".localized)
                            .font(look.bodyFont(size: 11))
                            .foregroundStyle(look.metadataColor(accent: accent, fallback: .white.opacity(0.45)))
                    }
                    Spacer(minLength: 0)
                }
                .padding(12 * look.effectiveRowPaddingScale)
                .background(
                    RoundedRectangle(cornerRadius: look.cardCornerRadius, style: .continuous)
                        .fill(look.rowColor(accent: accent))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: look.cardCornerRadius, style: .continuous)
                        .strokeBorder(look.hairlineColor, lineWidth: 1)
                )

                HStack(spacing: 8) {
                    ForEach([ContentIconRole.tabLibrary, .tabDecrypt, .tabSigned, .tabSettings], id: \.self) { role in
                        Image(systemName: look.icons[role])
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10 * look.effectiveRowPaddingScale)
                            .background(
                                RoundedRectangle(cornerRadius: look.cardCornerRadius * 0.7, style: .continuous)
                                    .fill(look.elevatedColor(accent: accent))
                            )
                    }
                }
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}
