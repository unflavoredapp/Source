import Foundation
import SwiftUI
import UIKit

/// User-tunable page surface palette — solid fills, hairlines, radius, accent wash.
/// No liquid glass, water, or translucent canvas opacity.
struct ContentLook: Equatable {
    /// Page backdrop brightness (0 = pure black).
    var canvasBrightness: CGFloat
    /// List / inset row fill brightness.
    var rowBrightness: CGFloat
    /// Raised card / chip fill brightness.
    var elevatedBrightness: CGFloat
    /// Separator / stroke opacity.
    var hairlineOpacity: CGFloat
    /// Corner radius for content cards and inset groups.
    var cardCornerRadius: CGFloat
    /// Soft accent wash over the page canvas (0 = none).
    var washOpacity: CGFloat
    /// Extra accent tint mixed into row / elevated fills (0 = neutral grey).
    var surfaceTint: CGFloat
    /// Vertical padding scale for dense vs roomy list rows (0.75…1.35).
    var rowPaddingScale: CGFloat

    static let `default` = ContentLook(
        canvasBrightness: 0.0,
        rowBrightness: 0.11,
        elevatedBrightness: 0.14,
        hairlineOpacity: 0.12,
        cardCornerRadius: 14,
        washOpacity: 0.0,
        surfaceTint: 0.0,
        rowPaddingScale: 1.0
    )

    static let minBrightness: CGFloat = 0
    static let maxBrightness: CGFloat = 0.35
    static let minHairline: CGFloat = 0
    static let maxHairline: CGFloat = 0.4
    static let minCornerRadius: CGFloat = 6
    static let maxCornerRadius: CGFloat = 28
    static let minWash: CGFloat = 0
    static let maxWash: CGFloat = 0.35
    static let minSurfaceTint: CGFloat = 0
    static let maxSurfaceTint: CGFloat = 0.45
    static let minRowPadding: CGFloat = 0.75
    static let maxRowPadding: CGFloat = 1.35

    var canvasColor: Color { Color(white: Double(clamped(canvasBrightness))) }

    var rowColor: Color { tintedSurface(brightness: rowBrightness) }

    var elevatedColor: Color { tintedSurface(brightness: elevatedBrightness) }

    var hairlineColor: Color { Color.white.opacity(Double(max(0, min(1, hairlineOpacity)))) }

    var tabBarColor: Color { Color(white: Double(clamped(max(0, canvasBrightness + 0.07)))) }

    private func clamped(_ value: CGFloat) -> CGFloat {
        max(Self.minBrightness, min(Self.maxBrightness, value))
    }

    private func tintedSurface(brightness: CGFloat) -> Color {
        let b = Double(clamped(brightness))
        let tint = Double(max(0, min(Self.maxSurfaceTint, surfaceTint)))
        guard tint > 0.001 else { return Color(white: b) }
        // Pull greys toward the system accent when ThemeManager is unavailable —
        // callers that need live accent blend should prefer FlatChrome helpers.
        return Color(
            red: b + (0.12 * tint),
            green: b + (0.04 * tint),
            blue: b + (0.18 * tint)
        )
    }

    func rowColor(accent: Color) -> Color {
        blend(baseBrightness: rowBrightness, accent: accent)
    }

    func elevatedColor(accent: Color) -> Color {
        blend(baseBrightness: elevatedBrightness, accent: accent)
    }

    private func blend(baseBrightness: CGFloat, accent: Color) -> Color {
        let b = Double(clamped(baseBrightness))
        let tint = Double(max(0, min(Self.maxSurfaceTint, surfaceTint)))
        guard tint > 0.001 else { return Color(white: b) }
        let ui = UIColor(accent)
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &bl, alpha: &a)
        return Color(
            red: b * (1 - tint) + Double(r) * tint,
            green: b * (1 - tint) + Double(g) * tint,
            blue: b * (1 - tint) + Double(bl) * tint
        )
    }
}

@MainActor
final class ContentLookStore: ObservableObject {
    static let shared = ContentLookStore()

    @Published var look: ContentLook {
        didSet {
            persist(look)
            guard isReady else { return }
            ThemeManager.shared.objectWillChange.send()
        }
    }

    private let prefix = "ContentLook"
    private var isReady = false

    private init() {
        look = Self.load(prefix: "ContentLook", fallback: .default)
        isReady = true
    }

    func reset() {
        look = .default
    }

    private func persist(_ look: ContentLook) {
        let d = UserDefaults.standard
        d.set(Float(look.canvasBrightness), forKey: "\(prefix)_canvasBrightness")
        d.set(Float(look.rowBrightness), forKey: "\(prefix)_rowBrightness")
        d.set(Float(look.elevatedBrightness), forKey: "\(prefix)_elevatedBrightness")
        d.set(Float(look.hairlineOpacity), forKey: "\(prefix)_hairlineOpacity")
        d.set(Float(look.cardCornerRadius), forKey: "\(prefix)_cardCornerRadius")
        d.set(Float(look.washOpacity), forKey: "\(prefix)_washOpacity")
        d.set(Float(look.surfaceTint), forKey: "\(prefix)_surfaceTint")
        d.set(Float(look.rowPaddingScale), forKey: "\(prefix)_rowPaddingScale")
        // Drop legacy frosted flag if present.
        d.removeObject(forKey: "\(prefix)_frostedSurfaces")
    }

    private static func load(prefix: String, fallback: ContentLook) -> ContentLook {
        var look = fallback
        let d = UserDefaults.standard
        if d.object(forKey: "\(prefix)_canvasBrightness") != nil {
            look.canvasBrightness = CGFloat(d.float(forKey: "\(prefix)_canvasBrightness"))
        }
        if d.object(forKey: "\(prefix)_rowBrightness") != nil {
            look.rowBrightness = CGFloat(d.float(forKey: "\(prefix)_rowBrightness"))
        }
        if d.object(forKey: "\(prefix)_elevatedBrightness") != nil {
            look.elevatedBrightness = CGFloat(d.float(forKey: "\(prefix)_elevatedBrightness"))
        }
        if d.object(forKey: "\(prefix)_hairlineOpacity") != nil {
            look.hairlineOpacity = CGFloat(d.float(forKey: "\(prefix)_hairlineOpacity"))
        }
        if d.object(forKey: "\(prefix)_cardCornerRadius") != nil {
            look.cardCornerRadius = CGFloat(d.float(forKey: "\(prefix)_cardCornerRadius"))
        }
        if d.object(forKey: "\(prefix)_washOpacity") != nil {
            look.washOpacity = CGFloat(d.float(forKey: "\(prefix)_washOpacity"))
        }
        if d.object(forKey: "\(prefix)_surfaceTint") != nil {
            look.surfaceTint = CGFloat(d.float(forKey: "\(prefix)_surfaceTint"))
        }
        if d.object(forKey: "\(prefix)_rowPaddingScale") != nil {
            look.rowPaddingScale = CGFloat(d.float(forKey: "\(prefix)_rowPaddingScale"))
        }
        return look
    }
}
