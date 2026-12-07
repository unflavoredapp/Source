import Foundation
import SwiftUI
import UIKit

// MARK: - Typography (visual only — never custom strings)

enum ContentFontDesign: String, CaseIterable, Identifiable, Equatable {
    case system
    case rounded
    case serif
    case monospaced

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .system: return "content_look_font_system"
        case .rounded: return "content_look_font_rounded"
        case .serif: return "content_look_font_serif"
        case .monospaced: return "content_look_font_mono"
        }
    }

    var swiftUIDesign: Font.Design {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}

enum ContentTitleWeight: String, CaseIterable, Identifiable, Equatable {
    case regular
    case medium
    case semibold
    case bold

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .regular: return "content_look_weight_regular"
        case .medium: return "content_look_weight_medium"
        case .semibold: return "content_look_weight_semibold"
        case .bold: return "content_look_weight_bold"
        }
    }

    var fontWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

// MARK: - Icons (curated SF Symbols only — no free-form branding)

enum ContentIconRole: String, CaseIterable, Identifiable, Equatable {
    case tabBrowse
    case tabLibrary
    case tabDecrypt
    case tabSigned
    case tabSettings
    case search
    case theme
    case account

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .tabBrowse: return "content_look_icon_browse"
        case .tabLibrary: return "content_look_icon_library"
        case .tabDecrypt: return "content_look_icon_decrypt"
        case .tabSigned: return "content_look_icon_signed"
        case .tabSettings: return "content_look_icon_settings"
        case .search: return "content_look_icon_search"
        case .theme: return "content_look_icon_theme"
        case .account: return "content_look_icon_account"
        }
    }

    /// Built-in default for this role.
    var defaultSymbol: String {
        switch self {
        case .tabBrowse: return "circle.grid.3x3.fill"
        case .tabLibrary: return "square.grid.2x2.fill"
        case .tabDecrypt: return "lock.fill"
        case .tabSigned: return "signature"
        case .tabSettings: return "gearshape.fill"
        case .search: return "magnifyingglass"
        case .theme: return "paintpalette.fill"
        case .account: return "person.crop.circle"
        }
    }

    /// Curated swaps — never free text.
    var candidates: [String] {
        switch self {
        case .tabBrowse:
            return [
                "circle.grid.3x3.fill", "square.grid.3x3.fill", "rectangle.grid.2x2.fill",
                "shippingbox.fill", "tray.full.fill", "books.vertical.fill"
            ]
        case .tabLibrary:
            return [
                "square.grid.2x2.fill", "rectangle.stack.fill", "square.stack.3d.up.fill",
                "folder.fill", "archivebox.fill", "internaldrive.fill"
            ]
        case .tabDecrypt:
            return [
                "lock.fill", "lock.open.fill", "key.fill", "shield.fill",
                "lock.shield.fill", "bolt.shield.fill"
            ]
        case .tabSigned:
            return [
                "signature", "checkmark.seal.fill", "rosette", "pencil.and.outline",
                "doc.badge.gearshape", "hand.draw.fill"
            ]
        case .tabSettings:
            return [
                "gearshape.fill", "gearshape.2.fill", "slider.horizontal.3",
                "wrench.and.screwdriver.fill", "ellipsis.circle.fill", "switch.2"
            ]
        case .search:
            return [
                "magnifyingglass", "sparkle.magnifyingglass", "text.magnifyingglass",
                "doc.text.magnifyingglass"
            ]
        case .theme:
            // Keep candidates on iOS 16 (deployment) — `swatchpalette.fill` is iOS 17+.
            return [
                "paintpalette.fill", "paintbrush.fill", "drop.fill",
                "circle.lefthalf.filled", "circle.hexagongrid.fill"
            ]
        case .account:
            return [
                "person.crop.circle", "person.crop.circle.fill", "person.fill",
                "person.circle.fill", "person.crop.square.fill"
            ]
        }
    }
}

struct ContentIconMap: Equatable {
    var tabBrowse: String
    var tabLibrary: String
    var tabDecrypt: String
    var tabSigned: String
    var tabSettings: String
    var search: String
    var theme: String
    var account: String

    static let `default` = ContentIconMap(
        tabBrowse: ContentIconRole.tabBrowse.defaultSymbol,
        tabLibrary: ContentIconRole.tabLibrary.defaultSymbol,
        tabDecrypt: ContentIconRole.tabDecrypt.defaultSymbol,
        tabSigned: ContentIconRole.tabSigned.defaultSymbol,
        tabSettings: ContentIconRole.tabSettings.defaultSymbol,
        search: ContentIconRole.search.defaultSymbol,
        theme: ContentIconRole.theme.defaultSymbol,
        account: ContentIconRole.account.defaultSymbol
    )

    subscript(role: ContentIconRole) -> String {
        get {
            switch role {
            case .tabBrowse: return tabBrowse
            case .tabLibrary: return tabLibrary
            case .tabDecrypt: return tabDecrypt
            case .tabSigned: return tabSigned
            case .tabSettings: return tabSettings
            case .search: return search
            case .theme: return theme
            case .account: return account
            }
        }
        set {
            let allowed = role.candidates
            let value = allowed.contains(newValue) ? newValue : role.defaultSymbol
            switch role {
            case .tabBrowse: tabBrowse = value
            case .tabLibrary: tabLibrary = value
            case .tabDecrypt: tabDecrypt = value
            case .tabSigned: tabSigned = value
            case .tabSettings: tabSettings = value
            case .search: search = value
            case .theme: theme = value
            case .account: account = value
            }
        }
    }

    func symbol(for tab: TabEnum) -> String {
        switch tab {
        case .browse: return tabBrowse
        case .downloads: return tabLibrary
        case .decrypt: return tabDecrypt
        case .sign: return tabSigned
        case .settings: return tabSettings
        case .search: return search
        }
    }
}

// MARK: - Layout cleanup (structure only — no copy edits)

enum ContentListDensity: String, CaseIterable, Identifiable, Equatable {
    case compact
    case regular
    case roomy

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .compact: return "content_look_density_compact"
        case .regular: return "content_look_density_regular"
        case .roomy: return "content_look_density_roomy"
        }
    }

    var rowPaddingScale: CGFloat {
        switch self {
        case .compact: return 0.82
        case .regular: return 1.0
        case .roomy: return 1.22
        }
    }
}

struct ContentLayoutPrefs: Equatable {
    /// Hide secondary captions under settings / appearance rows.
    var hideSecondaryCaptions: Bool
    /// Icon-only floating tab dock (titles stay for accessibility).
    var iconOnlyTabBar: Bool
    /// Accent-color page / section titles (localized strings unchanged).
    var accentTitles: Bool
    /// Accent-color metadata / secondary labels.
    var accentMetadata: Bool
    /// Drop list section footers where Content Look applies.
    var hideSectionFooters: Bool
    /// Prefer tighter chrome spacing on content pages.
    var density: ContentListDensity

    static let `default` = ContentLayoutPrefs(
        hideSecondaryCaptions: false,
        iconOnlyTabBar: false,
        accentTitles: false,
        accentMetadata: false,
        hideSectionFooters: false,
        density: .regular
    )
}

// MARK: - Aggregate Look

/// User-tunable page surfaces, type, icons, and layout — visual only, never branding text.
struct ContentLook: Equatable {
    var canvasBrightness: CGFloat
    var rowBrightness: CGFloat
    var elevatedBrightness: CGFloat
    var hairlineOpacity: CGFloat
    var cardCornerRadius: CGFloat
    var washOpacity: CGFloat
    var surfaceTint: CGFloat
    var rowPaddingScale: CGFloat

    var fontDesign: ContentFontDesign
    var titleWeight: ContentTitleWeight
    var titleScale: CGFloat
    var bodyScale: CGFloat

    var icons: ContentIconMap
    var layout: ContentLayoutPrefs

    static let `default` = ContentLook(
        canvasBrightness: 0.0,
        rowBrightness: 0.11,
        elevatedBrightness: 0.14,
        hairlineOpacity: 0.12,
        cardCornerRadius: 14,
        washOpacity: 0.0,
        surfaceTint: 0.0,
        rowPaddingScale: 1.0,
        fontDesign: .system,
        titleWeight: .semibold,
        titleScale: 1.0,
        bodyScale: 1.0,
        icons: .default,
        layout: .default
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
    static let minTypeScale: CGFloat = 0.85
    static let maxTypeScale: CGFloat = 1.25

    /// Deep navy app base — matches floating chrome glass (~#0E2B5A family).
    /// Slightly darker than the bar so glass still reads as elevated.
    static let canvasBaseRed: CGFloat = 0.031   // ~#081428
    static let canvasBaseGreen: CGFloat = 0.078
    static let canvasBaseBlue: CGFloat = 0.157

    var canvasColor: Color { navySurface(brightness: canvasBrightness) }
    var rowColor: Color { tintedSurface(brightness: rowBrightness) }
    var elevatedColor: Color { tintedSurface(brightness: elevatedBrightness) }
    var hairlineColor: Color { Color.white.opacity(Double(max(0, min(1, hairlineOpacity)))) }
    var tabBarColor: Color { navySurface(brightness: max(0, canvasBrightness + 0.07)) }

    var effectiveRowPaddingScale: CGFloat {
        max(Self.minRowPadding, min(Self.maxRowPadding, rowPaddingScale * layout.density.rowPaddingScale))
    }

    func titleFont(size: CGFloat) -> Font {
        .system(
            size: size * max(Self.minTypeScale, min(Self.maxTypeScale, titleScale)),
            weight: titleWeight.fontWeight,
            design: fontDesign.swiftUIDesign
        )
    }

    func bodyFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(
            size: size * max(Self.minTypeScale, min(Self.maxTypeScale, bodyScale)),
            weight: weight,
            design: fontDesign.swiftUIDesign
        )
    }

    func titleColor(accent: Color, fallback: Color = .primary) -> Color {
        layout.accentTitles ? accent : fallback
    }

    func metadataColor(accent: Color, fallback: Color = .secondary) -> Color {
        layout.accentMetadata ? accent.opacity(0.85) : fallback
    }

    func rowColor(accent: Color) -> Color {
        blend(baseBrightness: rowBrightness, accent: accent)
    }

    func elevatedColor(accent: Color) -> Color {
        blend(baseBrightness: elevatedBrightness, accent: accent)
    }

    private func clamped(_ value: CGFloat) -> CGFloat {
        max(Self.minBrightness, min(Self.maxBrightness, value))
    }

    /// Lift the navy canvas base toward lighter blue-grey as brightness rises.
    private func navySurface(brightness: CGFloat) -> Color {
        let lift = Double(clamped(brightness))
        return Color(
            red: min(1, Double(Self.canvasBaseRed) + lift * 0.65),
            green: min(1, Double(Self.canvasBaseGreen) + lift * 0.65),
            blue: min(1, Double(Self.canvasBaseBlue) + lift * 0.65)
        )
    }

    private func tintedSurface(brightness: CGFloat) -> Color {
        let tint = Double(max(0, min(Self.maxSurfaceTint, surfaceTint)))
        let base = navySurface(brightness: brightness)
        guard tint > 0.001 else { return base }
        let ui = UIColor(base)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(
            red: min(1, Double(r) + (0.12 * tint)),
            green: min(1, Double(g) + (0.04 * tint)),
            blue: min(1, Double(b) + (0.18 * tint))
        )
    }

    private func blend(baseBrightness: CGFloat, accent: Color) -> Color {
        let tint = Double(max(0, min(Self.maxSurfaceTint, surfaceTint)))
        let base = navySurface(brightness: baseBrightness)
        guard tint > 0.001 else { return base }
        let baseUI = UIColor(base)
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        baseUI.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        let ui = UIColor(accent)
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &bl, alpha: &a)
        return Color(
            red: Double(br) * (1 - tint) + Double(r) * tint,
            green: Double(bg) * (1 - tint) + Double(g) * tint,
            blue: Double(bb) * (1 - tint) + Double(bl) * tint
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
            // Defer chrome refresh — publishing ThemeManager during a List/Slider
            // layout pass can jetsam the process when scrolling Content Look.
            DispatchQueue.main.async {
                ThemeManager.shared.objectWillChange.send()
            }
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

    func setIcon(_ role: ContentIconRole, symbol: String) {
        var next = look
        next.icons[role] = symbol
        look = next
    }

    /// Map a persisted / stale symbol onto the curated iOS 16-safe set.
    static func sanitizeIcons(_ icons: ContentIconMap) -> ContentIconMap {
        var next = icons
        for role in ContentIconRole.allCases {
            next[role] = next[role] // subscript clamps to candidates / default
        }
        return next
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
        d.set(look.fontDesign.rawValue, forKey: "\(prefix)_fontDesign")
        d.set(look.titleWeight.rawValue, forKey: "\(prefix)_titleWeight")
        d.set(Float(look.titleScale), forKey: "\(prefix)_titleScale")
        d.set(Float(look.bodyScale), forKey: "\(prefix)_bodyScale")
        for role in ContentIconRole.allCases {
            d.set(look.icons[role], forKey: "\(prefix)_icon_\(role.rawValue)")
        }
        d.set(look.layout.hideSecondaryCaptions, forKey: "\(prefix)_hideSecondaryCaptions")
        d.set(look.layout.iconOnlyTabBar, forKey: "\(prefix)_iconOnlyTabBar")
        d.set(look.layout.accentTitles, forKey: "\(prefix)_accentTitles")
        d.set(look.layout.accentMetadata, forKey: "\(prefix)_accentMetadata")
        d.set(look.layout.hideSectionFooters, forKey: "\(prefix)_hideSectionFooters")
        d.set(look.layout.density.rawValue, forKey: "\(prefix)_density")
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
            let raw = CGFloat(d.float(forKey: "\(prefix)_rowPaddingScale"))
            look.rowPaddingScale = min(ContentLook.maxRowPadding, max(ContentLook.minRowPadding, raw))
        }
        if let raw = d.string(forKey: "\(prefix)_fontDesign"),
           let design = ContentFontDesign(rawValue: raw) {
            look.fontDesign = design
        }
        if let raw = d.string(forKey: "\(prefix)_titleWeight"),
           let weight = ContentTitleWeight(rawValue: raw) {
            look.titleWeight = weight
        }
        if d.object(forKey: "\(prefix)_titleScale") != nil {
            let raw = CGFloat(d.float(forKey: "\(prefix)_titleScale"))
            look.titleScale = min(ContentLook.maxTypeScale, max(ContentLook.minTypeScale, raw))
        }
        if d.object(forKey: "\(prefix)_bodyScale") != nil {
            let raw = CGFloat(d.float(forKey: "\(prefix)_bodyScale"))
            look.bodyScale = min(ContentLook.maxTypeScale, max(ContentLook.minTypeScale, raw))
        }
        for role in ContentIconRole.allCases {
            if let symbol = d.string(forKey: "\(prefix)_icon_\(role.rawValue)") {
                look.icons[role] = symbol
            }
        }
        look.icons = sanitizeIcons(look.icons)
        if d.object(forKey: "\(prefix)_hideSecondaryCaptions") != nil {
            look.layout.hideSecondaryCaptions = d.bool(forKey: "\(prefix)_hideSecondaryCaptions")
        }
        if d.object(forKey: "\(prefix)_iconOnlyTabBar") != nil {
            look.layout.iconOnlyTabBar = d.bool(forKey: "\(prefix)_iconOnlyTabBar")
        }
        if d.object(forKey: "\(prefix)_accentTitles") != nil {
            look.layout.accentTitles = d.bool(forKey: "\(prefix)_accentTitles")
        }
        if d.object(forKey: "\(prefix)_accentMetadata") != nil {
            look.layout.accentMetadata = d.bool(forKey: "\(prefix)_accentMetadata")
        }
        if d.object(forKey: "\(prefix)_hideSectionFooters") != nil {
            look.layout.hideSectionFooters = d.bool(forKey: "\(prefix)_hideSectionFooters")
        }
        if let raw = d.string(forKey: "\(prefix)_density"),
           let density = ContentListDensity(rawValue: raw) {
            look.layout.density = density
        }
        return look
    }
}

// MARK: - View helpers

extension View {
    /// Apply Content Look title type (localized string content unchanged).
    func contentLookTitle(size: CGFloat = 17, accent: Color) -> some View {
        modifier(ContentLookTitleModifier(size: size, accent: accent))
    }

    func contentLookBody(size: CGFloat = 14, weight: Font.Weight = .regular, accentMetadata: Bool = false, accent: Color) -> some View {
        modifier(ContentLookBodyModifier(size: size, weight: weight, accentMetadata: accentMetadata, accent: accent))
    }
}

private struct ContentLookTitleModifier: ViewModifier {
    @ObservedObject private var store = ContentLookStore.shared
    let size: CGFloat
    let accent: Color

    func body(content: Content) -> some View {
        content
            .font(store.look.titleFont(size: size))
            .foregroundStyle(store.look.titleColor(accent: accent))
    }
}

private struct ContentLookBodyModifier: ViewModifier {
    @ObservedObject private var store = ContentLookStore.shared
    let size: CGFloat
    let weight: Font.Weight
    let accentMetadata: Bool
    let accent: Color

    func body(content: Content) -> some View {
        let look = store.look
        content
            .font(look.bodyFont(size: size, weight: weight))
            .foregroundStyle(accentMetadata ? look.metadataColor(accent: accent) : Color.primary)
    }
}
