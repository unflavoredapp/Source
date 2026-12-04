//
// Brand: UNlicense
//  PhoneIcon.swift
//  AirShare iPhone render next to the Certificates UDID / “this device” card.
//  Falls back to a drawn glyph only if the asset is missing.
//

import SwiftUI
import UIKit

struct PhoneIcon: View {
    var height: CGFloat = 30
    /// Optional accent for the drawn fallback. Defaults to the shared theme.
    var accent: Color? = nil

    private var phoneImage: UIImage? {
        UIImage(named: "iphone_render")
    }

    private var fallbackAccent: Color {
        accent ?? ThemeManager.shared.accentColor
    }

    var body: some View {
        Group {
            if let phoneImage {
                Image(uiImage: phoneImage)
                    .resizable()
                    .scaledToFit()
                    .frame(height: height)
                    .accessibilityLabel("iPhone")
            } else {
                drawn
            }
        }
    }

    private var drawn: some View {
        let w = height * 0.5
        let r = height * 0.15
        let color = fallbackAccent
        return ZStack {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(LinearGradient(colors: [color.opacity(0.34), color.opacity(0.08)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .stroke(color, lineWidth: max(1.2, height * 0.065))
            Capsule().fill(color).frame(width: w * 0.36, height: max(1.5, height * 0.05)).offset(y: -height * 0.37)
            Capsule().fill(color.opacity(0.65)).frame(width: w * 0.34, height: max(1, height * 0.03)).offset(y: height * 0.40)
            Image(systemName: "iphone")
                .font(.system(size: height * 0.28, weight: .semibold))
                .foregroundStyle(color.opacity(0.85))
        }
        .frame(width: w, height: height)
    }
}
