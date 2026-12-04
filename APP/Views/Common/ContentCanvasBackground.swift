import SwiftUI

/// Page canvas that respects content Look — opacity + optional liquid glass atmosphere
/// so Particles/Grid and custom chrome can show through Browse / Library / Decrypt.
struct ContentCanvasBackground: View {
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        ZStack {
            if themeManager.liquidGlassEnabled {
                LiquidGlassBackdrop()
                    .environmentObject(themeManager)
            }
            Color.black.opacity(themeManager.effectiveContentCanvasOpacity)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
