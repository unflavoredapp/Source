//
// Brand: UNlicense
//  PhoneIcon.swift
//  AirShare iPhone render next to the Certificates UDID / “this device” card.
//  Falls back to a drawn glyph only if the asset is missing.
//

import SwiftUI

struct PhoneIcon: View {
    var height: CGFloat = 30
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        if UIImage(named: "iphone_render") != nil {
            Image("iphone_render").resizable().scaledToFit().frame(height: height)
        } else {
            drawn
        }
    }

    private var accent: Color {
        // Prefer injected ThemeManager; fall back to shared singleton.
        themeManager.accentColor
    }

    private var drawn: some View {
        let w = height * 0.5
        let r = height * 0.15
        return ZStack {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.34), accent.opacity(0.08)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .stroke(accent, lineWidth: max(1.2, height * 0.065))
            Capsule().fill(accent).frame(width: w * 0.36, height: max(1.5, height * 0.05)).offset(y: -height * 0.37)
            Capsule().fill(accent.opacity(0.65)).frame(width: w * 0.34, height: max(1, height * 0.03)).offset(y: height * 0.40)
            Image(systemName: "iphone")
                .font(.system(size: height * 0.28, weight: .semibold))
                .foregroundStyle(accent.opacity(0.85))
        }
        .frame(width: w, height: height)
    }
}
