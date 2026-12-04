import SwiftUI
import UIKit

/// Appearance → Content Look — solid canvas/row/card palette (no glass / water / opacity gimmicks).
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
            Section {
                previewCard
                    .frame(maxWidth: .infinity)
                    .frame(height: 168)
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    .listRowBackground(Color.clear)

                brightnessSlider(
                    title: "content_look_canvas".localized,
                    value: binding(\.canvasBrightness)
                )
                brightnessSlider(
                    title: "content_look_row".localized,
                    value: binding(\.rowBrightness)
                )
                brightnessSlider(
                    title: "content_look_elevated".localized,
                    value: binding(\.elevatedBrightness)
                )
                percentSlider(
                    title: "content_look_hairline".localized,
                    value: binding(\.hairlineOpacity),
                    range: ContentLook.minHairline...ContentLook.maxHairline
                )
                FloatingChromePointSlider(
                    title: "content_look_card_radius".localized,
                    value: binding(\.cardCornerRadius),
                    range: ContentLook.minCornerRadius...ContentLook.maxCornerRadius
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
                FloatingChromePointSlider(
                    title: "content_look_row_padding".localized,
                    value: binding(\.rowPaddingScale),
                    range: ContentLook.minRowPadding...ContentLook.maxRowPadding
                )
            } header: {
                HStack {
                    Text("appearance_content_look".localized)
                    Spacer()
                    Button("reset".localized) {
                        store.reset()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(themeManager.accentColor)
                }
            } footer: {
                Text("appearance_content_look_footer".localized)
                    .font(.caption)
            }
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
    }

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

    private var previewCard: some View {
        let look = store.look
        let accent = themeManager.accentColor
        return ZStack {
            look.canvasColor
            if look.washOpacity > 0.01 {
                accent.opacity(Double(look.washOpacity))
            }

            VStack(spacing: 10 * look.rowPaddingScale) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.85))
                        .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white.opacity(0.85))
                            .frame(width: 96, height: 8)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white.opacity(0.35))
                            .frame(width: 64, height: 6)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12 * look.rowPaddingScale)
                .background(
                    RoundedRectangle(cornerRadius: look.cardCornerRadius, style: .continuous)
                        .fill(look.rowColor(accent: accent))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: look.cardCornerRadius, style: .continuous)
                        .strokeBorder(look.hairlineColor, lineWidth: 1)
                )

                HStack {
                    Text("content_look_elevated".localized)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10 * look.rowPaddingScale)
                .background(
                    RoundedRectangle(cornerRadius: look.cardCornerRadius, style: .continuous)
                        .fill(look.elevatedColor(accent: accent))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: look.cardCornerRadius, style: .continuous)
                        .strokeBorder(look.hairlineColor, lineWidth: 1)
                )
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
