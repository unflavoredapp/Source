import SwiftUI
import UIKit

struct SettingsIslandView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var islandSettings = IslandSettings.shared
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text("live_island_edge_all".localized)
                            Text("live_island_edge_all_desc".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(SoundingToggleStyle())
                }

                Picker("live_island_kind".localized, selection: kindBinding) {
                    ForEach(EdgeIndicatorKind.allCases) { kind in
                        Text(kind.titleKey.localized).tag(kind)
                    }
                }

                Text(islandSettings.edgeConfig.kind.hintKey.localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                edgePreview
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            } header: {
                Text("live_island_indicator_section".localized)
            }
            .disabled(!islandSettings.isEnabled)
            .opacity(islandSettings.isEnabled ? 1 : 0.45)

            if islandSettings.edgeConfig.kind.usesEdgeLayout {
                Section {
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
                } header: {
                    sectionHeader(
                        title: "live_island_edge_layout".localized,
                        reset: { islandSettings.resetEdgeConfig() }
                    )
                }
                .disabled(!islandSettings.isEnabled || !islandSettings.showsEdgeIndicator)
                .opacity(islandSettings.isEnabled && islandSettings.showsEdgeIndicator ? 1 : 0.45)
            }

            if islandSettings.edgeConfig.kind.usesEdgeAnimation {
                Section {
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

                    Text(animationHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("live_island_edge_anim_section".localized)
                }
                .disabled(!islandSettings.isEnabled || !islandSettings.showsEdgeIndicator)
                .opacity(islandSettings.isEnabled && islandSettings.showsEdgeIndicator ? 1 : 0.45)
            }

            if islandSettings.edgeConfig.kind == .ambient || islandSettings.edgeConfig.kind == .orb {
                Section {
                    islandSlider(
                        title: "live_island_edge_anim_speed".localized,
                        value: edgeBinding(\.animationSpeed),
                        range: EdgeIndicatorConfig.minAnimationSpeed...EdgeIndicatorConfig.maxAnimationSpeed,
                        format: { String(format: "%.2fx", $0) },
                        step: 0.05
                    )
                } header: {
                    Text("live_island_edge_anim_section".localized)
                }
                .disabled(!islandSettings.isEnabled || !islandSettings.showsEdgeIndicator)
                .opacity(islandSettings.isEnabled && islandSettings.showsEdgeIndicator ? 1 : 0.45)
            }

            Section {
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
                    rainbowSwatch
                }
            } header: {
                Text("live_island_edge_appearance".localized)
            }
            .disabled(!islandSettings.isEnabled || !islandSettings.showsEdgeIndicator)
            .opacity(islandSettings.isEnabled && islandSettings.showsEdgeIndicator ? 1 : 0.45)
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

    private var kindBinding: Binding<EdgeIndicatorKind> {
        Binding(
            get: { islandSettings.edgeConfig.kind },
            set: { kind in
                var config = islandSettings.edgeConfig
                config.kind = kind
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

    private var animationHint: String {
        switch islandSettings.edgeConfig.animationStyle {
        case .glow: return "live_island_edge_anim_glow_hint".localized
        case .pulse: return "live_island_edge_anim_pulse_hint".localized
        case .chase: return "live_island_edge_anim_chase_hint".localized
        case .comet: return "live_island_edge_anim_comet_hint".localized
        case .dash: return "live_island_edge_anim_dash_hint".localized
        case .sparkle: return "live_island_edge_anim_sparkle_hint".localized
        case .progress: return "live_island_edge_anim_progress_hint".localized
        }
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

    private var rainbowSwatch: some View {
        HStack(spacing: 0) {
            ForEach(Array(EdgeIndicatorConfig.rainbowColors.dropLast().enumerated()), id: \.offset) { _, color in
                color.frame(maxWidth: .infinity, minHeight: 18)
            }
        }
        .clipShape(Capsule(style: .continuous))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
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

    // MARK: - Preview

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

            previewKindContent(config: config, tint: tint)

            VStack(spacing: 6) {
                Spacer(minLength: 36)
                Text(config.kind.hintKey.localized)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                Spacer(minLength: 12)
            }
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func alignment(forCorner index: Int) -> Alignment {
        switch index {
        case 0: return .topLeading
        case 1: return .topTrailing
        case 2: return .bottomTrailing
        default: return .bottomLeading
        }
    }

    @ViewBuilder
    private func previewKindContent(config: EdgeIndicatorConfig, tint: Color) -> some View {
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
                .fill(Color.white.opacity(0.08))
                .overlay(Capsule().strokeBorder(tint, lineWidth: 1.2))
                .frame(width: 140, height: 28)
                .padding(.top, 36)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .ambient:
            RadialGradient(colors: [tint.opacity(0.45), .clear], center: .top, startRadius: 4, endRadius: 90)
            RadialGradient(colors: [tint.opacity(0.25), .clear], center: .bottom, startRadius: 2, endRadius: 70)
        case .corners:
            ForEach(0..<4, id: \.self) { index in
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 0, y: 16))
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 16, y: 0))
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(Double(index) * 90))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(forCorner: index))
                .padding(14)
            }
        case .orb:
            ZStack {
                Circle().stroke(tint.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: 0.42)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint)
            }
            .frame(width: 36, height: 36)
            .padding(.top, 34)
            .padding(.trailing, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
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
            previewSolidStroke(shape: shape, tint: previewTint.opacity(config.opacity), line: line, trimTo: trimTo)
        }
    }

    private func previewSolidStroke(
        shape: DisplayEdgeBorderShape,
        tint: Color,
        line: CGFloat,
        trimTo: CGFloat
    ) -> some View {
        ZStack {
            shape
                .trim(from: 0, to: trimTo)
                .stroke(tint.opacity(0.35), lineWidth: line + 6)
                .blur(radius: 4)
            shape
                .trim(from: 0, to: trimTo)
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                .shadow(color: tint.opacity(0.7), radius: 4)
        }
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

    private func edgeBoolBinding(_ keyPath: WritableKeyPath<EdgeIndicatorConfig, Bool>) -> Binding<Bool> {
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
}
