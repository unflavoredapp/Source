import SwiftUI

/// Page canvas driven by Content Look (solid fill + accent wash).
/// Always paints a soft radial accent wash so pushed/sheet roots match tab roots;
/// Content Look's washOpacity adds an optional flat veil on top.
struct ContentCanvasBackground: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var contentLook = ContentLookStore.shared

    /// Extra flat veil on top of the atmospheric wash (Content Look slider).
    var flatWashBoost: CGFloat = 0

    var body: some View {
        let look = contentLook.look
        let accent = themeManager.accentColor
        let flat = max(look.washOpacity, flatWashBoost)
        ZStack {
            look.canvasColor

            // Atmospheric wash — matches Connection Controller / AirShare chrome glow.
            RadialGradient(
                colors: [accent.opacity(0.22), .clear],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 330
            )
            RadialGradient(
                colors: [accent.opacity(0.10), .clear],
                center: .bottomLeading,
                startRadius: 0,
                endRadius: 330
            )

            if flat > 0.01 {
                accent.opacity(Double(flat))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
