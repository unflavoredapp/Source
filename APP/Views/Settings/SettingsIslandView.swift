import SwiftUI
import UIKit

/// Simplified Dynamic Island / process-indicator settings — essentials first, advanced in dropdowns.
struct SettingsIslandView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var islandSettings = IslandSettings.shared
    @State private var showAdvanced = false
    @State private var showTintPicker = false
    @State private var showSecondTintPicker = false
    @State private var tintDraft = Color.blue
    @State private var secondTintDraft = Color.pink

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

                Menu {
                    Button {
                        islandSettings.showsDownload.toggle()
                    } label: {
                        Label(
                            "live_island_download".localized,
                            systemImage: islandSettings.showsDownload ? "checkmark" : "arrow.down.to.line"
                        )
                    }
                    Button {
                        islandSettings.showsSign.toggle()
                    } label: {
                        Label(
                            "live_island_sign".localized,
                            systemImage: islandSettings.showsSign ? "checkmark" : "signature"
                        )
                    }
                    Button {
                        islandSettings.showsDecrypt.toggle()
                    } label: {
                        Label(
                            "live_island_decrypt".localized,
                            systemImage: islandSettings.showsDecrypt ? "checkmark" : "lock.open"
                        )
                    }
                    Button {
                        islandSettings.showsInstall.toggle()
                    } label: {
                        Label(
                            "live_island_install".localized,
                            systemImage: islandSettings.showsInstall ? "checkmark" : "shippingbox"
                        )
                    }
                } label: {
                    HStack {
                        Label("chrome_island_activities".localized, systemImage: "checklist")
                        Spacer()
                        Text(activitySummary)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(themeManager.accentColor)
                    }
                }
                .disabled(!islandSettings.isEnabled)
            }

            Section {
                Toggle(isOn: $islandSettings.showsEdgeIndicator) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("live_island_indicator".localized)
                        Text(edgeSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(SoundingToggleStyle())

                if cutout == .dynamicIsland {
                    Toggle(isOn: $islandSettings.showsEdgeIndicatorOnAllDevices) {
                        Text("live_island_edge_all".localized)
                    }
                    .toggleStyle(SoundingToggleStyle())
                }

                edgePreview
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))

                Picker("live_island_kind".localized, selection: kindBinding) {
                    ForEach(EdgeIndicatorKind.selectableCases) { kind in
                        Text(kind.titleKey.localized).tag(kind)
                    }
                }

                Text(islandSettings.edgeConfig.kind.hintKey.localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                DisclosureGroup(isExpanded: $showAdvanced) {
                    Picker("live_island_edge_anim".localized, selection: animationStyleBinding) {
                        ForEach(EdgeBorderAnimationStyle.allCases) { style in
                            Text(style.titleKey.localized).tag(style)
                        }
                    }

                    if islandSettings.edgeConfig.animationStyle.needsTimeline {
                        islandSlider(
                            title: "live_island_edge_anim_speed".localized,
                            value: edgeBinding(\.animationSpeed),
                            range: EdgeIndicatorConfig.minAnimationSpeed...EdgeIndicatorConfig.maxAnimationSpeed,
                            format: { String(format: "%.2fx", $0) },
                            step: 0.05
                        )
                    }

                    islandSlider(
                        title: "live_island_edge_width".localized,
                        value: edgeBinding(\.borderWidth),
                        range: EdgeIndicatorConfig.minBorderWidth...EdgeIndicatorConfig.maxBorderWidth
                    )
                    islandSlider(
                        title: "live_island_edge_inset".localized,
                        value: edgeBinding(\.cornerInset),
                        range: EdgeIndicatorConfig.minCornerInset...EdgeIndicatorConfig.maxCornerInset,
                        step: 0.5
                    )
                    islandSlider(
                        title: "live_island_edge_touch".localized,
                        value: edgeBinding(\.touchSlop),
                        range: EdgeIndicatorConfig.minTouchSlop...EdgeIndicatorConfig.maxTouchSlop
                    )

                    percentSlider(
                        title: "live_island_edge_opacity".localized,
                        value: edgeBinding(\.opacity)
                    )

                    Picker("live_island_edge_mode".localized, selection: colorModeBinding) {
                        ForEach(EdgeBorderColorMode.allCases) { mode in
                            Text(mode.titleKey.localized).tag(mode)
                        }
                    }

                    if islandSettings.edgeConfig.colorMode == .solid || islandSettings.edgeConfig.colorMode == .mismatch {
                        colorRow(
                            title: islandSettings.edgeConfig.colorMode == .mismatch
                                ? "live_island_edge_tint_a".localized
                                : "live_island_edge_tint".localized,
                            color: islandSettings.edgeConfig.tintColor
                        ) {
                            let c = islandSettings.edgeConfig
                            tintDraft = Color(red: Double(c.tintRed), green: Double(c.tintGreen), blue: Double(c.tintBlue))
                            showTintPicker = true
                        }
                    }

                    if islandSettings.edgeConfig.colorMode == .mismatch {
                        colorRow(
                            title: "live_island_edge_tint_b".localized,
                            color: islandSettings.edgeConfig.secondColor
                        ) {
                            let c = islandSettings.edgeConfig
                            secondTintDraft = Color(
                                red: Double(c.secondRed),
                                green: Double(c.secondGreen),
                                blue: Double(c.secondBlue)
                            )
                            showSecondTintPicker = true
                        }
                    }

                    if islandSettings.edgeConfig.colorMode == .rainbow {
                        islandSlider(
                            title: "live_island_edge_rainbow_speed".localized,
                            value: edgeBinding(\.rainbowSpeed),
                            range: EdgeIndicatorConfig.minRainbowSpeed...EdgeIndicatorConfig.maxRainbowSpeed,
                            format: { String(format: "%.2fx", $0) },
                            step: 0.05
                        )
                    }

                    Button("reset".localized) {
                        islandSettings.resetEdgeConfig()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    .foregroundStyle(themeManager.accentColor)
                } label: {
                    Label("chrome_island_advanced".localized, systemImage: "slider.horizontal.3")
                }
            } header: {
                Text("live_island_indicator_section".localized)
            }
            .disabled(!islandSettings.isEnabled)
            .opacity(islandSettings.isEnabled ? 1 : 0.45)
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_island".localized)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTintPicker, onDismiss: {
            var config = islandSettings.edgeConfig
            config.setTint(tintDraft)
            if config.colorMode == .accent { config.colorMode = .solid }
            islandSettings.edgeConfig = config
        }) {
            NavigationView {
                ColorPickerView(selectedColor: $tintDraft)
                    .navigationTitle("live_island_edge_tint".localized)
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
        .sheet(isPresented: $showSecondTintPicker, onDismiss: {
            var config = islandSettings.edgeConfig
            config.setSecondTint(secondTintDraft)
            islandSettings.edgeConfig = config
        }) {
            NavigationView {
                ColorPickerView(selectedColor: $secondTintDraft)
                    .navigationTitle("live_island_edge_tint_b".localized)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("done".localized) { showSecondTintPicker = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
    }

    private var activitySummary: String {
        var count = 0
        if islandSettings.showsDownload { count += 1 }
        if islandSettings.showsSign { count += 1 }
        if islandSettings.showsDecrypt { count += 1 }
        if islandSettings.showsInstall { count += 1 }
        return count == 0 ? "—" : "\(count)/4"
    }

    private var kindBinding: Binding<EdgeIndicatorKind> {
        Binding(
            get: { islandSettings.edgeConfig.kind },
            set: { kind in
                var config = islandSettings.edgeConfig
                config.kind = kind
                islandSettings.edgeConfig = config
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        )
    }

    private var colorModeBinding: Binding<EdgeBorderColorMode> {
        Binding(
            get: { islandSettings.edgeConfig.colorMode },
            set: { mode in
                var config = islandSettings.edgeConfig
                config.colorMode = mode
                islandSettings.edgeConfig = config
            }
        )
    }

    private var animationStyleBinding: Binding<EdgeBorderAnimationStyle> {
        Binding(
            get: { islandSettings.edgeConfig.animationStyle },
            set: { style in
                var config = islandSettings.edgeConfig
                config.animationStyle = style
                config.pulseEnabled = (style == .pulse)
                config.progressTrimEnabled = (style == .progress)
                islandSettings.edgeConfig = config
            }
        )
    }

    private func colorRow(title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                Spacer()
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(color)
                    .frame(width: 28, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private var edgeSubtitle: String {
        switch cutout {
        case .notch:
            return "live_island_indicator_desc".localized
        case .dynamicIsland:
            return "live_island_indicator_desc_di".localized
        case .none:
            return "live_island_indicator_desc_none".localized
        }
    }

    private var previewTint: Color {
        switch islandSettings.edgeConfig.colorMode {
        case .accent: return themeManager.accentColor
        case .solid, .mismatch, .rainbow: return islandSettings.edgeConfig.tintColor
        }
    }

    private var edgePreview: some View {
        let config = islandSettings.edgeConfig
        let tint = previewTint.opacity(config.opacity)
        return ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.black)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.black)
                .frame(width: 88, height: 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 6)

            switch config.kind {
            case .edge:
                previewStroke(
                    shape: DisplayEdgeBorderShape(cutout: .notch, inset: 8 + config.cornerInset),
                    config: config,
                    line: max(1.5, config.borderWidth),
                    trimTo: config.animationStyle == .progress ? 0.42 : 1
                )
            case .capsule:
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.85))
                    .frame(width: 120, height: 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 36)
            case .ambient:
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(tint.opacity(0.55), lineWidth: 10)
                    .blur(radius: 8)
            case .corners:
                ForEach(0..<4, id: \.self) { i in
                    let tl = i == 0 || i == 2
                    let top = i < 2
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(tint)
                        .frame(width: 18, height: 3)
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity,
                            alignment: Alignment(horizontal: tl ? .leading : .trailing, vertical: top ? .top : .bottom)
                        )
                        .padding(14)
                }
            case .orb:
                Circle()
                    .fill(tint)
                    .frame(width: 18, height: 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 28)
                    .padding(.trailing, 28)
            }

            VStack(spacing: 6) {
                Spacer(minLength: 36)
                Text(config.kind.titleKey.localized)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                Spacer(minLength: 12)
            }
        }
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .opacity(islandSettings.showsEdgeIndicator ? 1 : 0.35)
    }

    @ViewBuilder
    private func previewStroke(
        shape: DisplayEdgeBorderShape,
        config: EdgeIndicatorConfig,
        line: CGFloat,
        trimTo: CGFloat
    ) -> some View {
        switch config.colorMode {
        case .rainbow:
            shape
                .trim(from: 0, to: trimTo)
                .stroke(
                    AngularGradient(colors: EdgeIndicatorConfig.rainbowColors, center: .center),
                    style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
                )
                .shadow(color: Color.blue.opacity(0.55), radius: 4)
        case .mismatch:
            shape
                .trim(from: 0, to: trimTo)
                .stroke(
                    AngularGradient(
                        colors: [config.tintColor, config.secondColor, config.tintColor],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
                )
                .shadow(color: config.tintColor.opacity(0.55), radius: 4)
        case .accent, .solid:
            ZStack {
                shape
                    .trim(from: 0, to: trimTo)
                    .stroke(previewTint.opacity(config.opacity * 0.35), lineWidth: line + 6)
                    .blur(radius: 4)
                shape
                    .trim(from: 0, to: trimTo)
                    .stroke(
                        previewTint.opacity(config.opacity),
                        style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
                    )
                    .shadow(color: previewTint.opacity(0.7), radius: 4)
            }
        }
    }

    private func edgeBinding(_ keyPath: WritableKeyPath<EdgeIndicatorConfig, CGFloat>) -> Binding<CGFloat> {
        Binding(
            get: { islandSettings.edgeConfig[keyPath: keyPath] },
            set: { newValue in
                var config = islandSettings.edgeConfig
                config[keyPath: keyPath] = newValue
                islandSettings.edgeConfig = config
            }
        )
    }

    private func percentSlider(title: String, value: Binding<CGFloat>) -> some View {
        islandSlider(
            title: title,
            value: value,
            range: EdgeIndicatorConfig.minOpacity...EdgeIndicatorConfig.maxOpacity,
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
                Text(title).font(.system(size: 14))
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
}
