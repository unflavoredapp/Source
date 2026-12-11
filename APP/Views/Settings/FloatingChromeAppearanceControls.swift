import SwiftUI

/// Shared Look controls for floating chrome (bars, account dropdown, theme panel).
struct FloatingChromeAppearanceControls: View {
    @Binding var appearance: FloatingChromeAppearance
    @Binding var showTintPicker: Bool
    @Binding var tintDraft: Color
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        Toggle(isOn: $appearance.useMaterial) {
            Text("floating_chrome_frosted".localized)
                .font(.system(size: 14))
        }
        .tint(themeManager.accentColor)

        percentSlider(
            title: "floating_chrome_fill_brightness".localized,
            value: $appearance.fillBrightness
        )
        percentSlider(
            title: "floating_chrome_fill_opacity".localized,
            value: $appearance.fillOpacity
        )

        Toggle(isOn: $appearance.matchAccent) {
            Text("floating_chrome_match_accent".localized)
                .font(.system(size: 14))
        }
        .tint(themeManager.accentColor)
        .onChangeCompat(of: appearance.matchAccent) { enabled in
            if enabled, appearance.tintOpacity < 0.05 {
                appearance.tintOpacity = 0.42
            }
        }

        percentSlider(
            title: "floating_chrome_tint_opacity".localized,
            value: $appearance.tintOpacity
        )

        Button {
            appearance.matchAccent = false
            tintDraft = Color(
                red: Double(appearance.tintRed),
                green: Double(appearance.tintGreen),
                blue: Double(appearance.tintBlue)
            )
            showTintPicker = true
        } label: {
            HStack {
                Text("floating_chrome_tint_color".localized)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                Spacer()
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        appearance.resolvedTintColor(accent: themeManager.accentColor)
                            .opacity(max(0.25, appearance.matchAccent ? max(appearance.tintOpacity, 0.42) : appearance.tintOpacity))
                    )
                    .frame(width: 28, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                    )
            }
        }
        .buttonStyle(.plain)
        .disabled(appearance.matchAccent)
        .opacity(appearance.matchAccent ? 0.45 : 1)

        percentSlider(
            title: "floating_chrome_border_opacity".localized,
            value: $appearance.borderOpacity
        )
        percentSlider(
            title: "floating_chrome_shadow_opacity".localized,
            value: $appearance.shadowOpacity
        )

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("floating_chrome_shadow_radius".localized)
                    .font(.system(size: 14))
                Spacer()
                Text(String(format: "%.0f pt", appearance.shadowRadius))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: $appearance.shadowRadius, in: 0...36, step: 1)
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
}

/// Point slider used by chrome geometry Look sections.
struct FloatingChromePointSlider: View {
    let title: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    var step: CGFloat = 1
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: "%.0f pt", value))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: $value, in: range, step: step)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }
}
