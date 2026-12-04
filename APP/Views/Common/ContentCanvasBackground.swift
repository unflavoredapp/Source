import SwiftUI

/// Page canvas driven by Content Look (solid fill + optional accent wash).
struct ContentCanvasBackground: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var contentLook = ContentLookStore.shared

    var body: some View {
        let look = contentLook.look
        ZStack {
            look.canvasColor
            if look.washOpacity > 0.01 {
                themeManager.accentColor.opacity(Double(look.washOpacity))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
