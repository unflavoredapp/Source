import Foundation
import SwiftUI
import UIKit

enum TabBarStyle: String, CaseIterable, Identifiable {
    case floatingCard

    var id: String { rawValue }

    var name: String { "tab_style_floating".localized }

    var icon: String { "square.stack.3d.up" }

    var usesFloatingTopBar: Bool { true }
    var usesFloatingTabBar: Bool { true }
}

/// Alternate top-bar layouts — Tube is the YouTube-style brand strip (logo + mail + log bell).
enum TopBarLayoutStyle: String, CaseIterable, Identifiable {
    case floating
    case tube

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .floating: return "chrome_top_layout_floating"
        case .tube: return "chrome_top_layout_tube"
        }
    }

    var hintKey: String {
        switch self {
        case .floating: return "chrome_top_layout_floating_hint"
        case .tube: return "chrome_top_layout_tube_hint"
        }
    }
}

/// Shared glass / fill / tint knobs for floating tab pill and top bar.
struct FloatingChromeAppearance: Equatable {
    /// Soft material behind the solid fill (frosted look).
    var useMaterial: Bool
    /// 0…1 dark fill brightness (0 = black).
    var fillBrightness: CGFloat
    /// 0…1 opacity of the dark fill over the material.
    var fillOpacity: CGFloat
    /// Optional tint color (RGBA 0…1).
    var tintRed: CGFloat
    var tintGreen: CGFloat
    var tintBlue: CGFloat
    var tintOpacity: CGFloat
    /// When true, overlay tint follows the app accent (same role the old navy/blue wash had).
    var matchAccent: Bool
    /// Border / stroke opacity.
    var borderOpacity: CGFloat
    /// Drop shadow opacity.
    var shadowOpacity: CGFloat
    var shadowRadius: CGFloat

    /// Default chrome — black glass; turn on Match Accent for a palette-colored overlay.
    static let `default` = FloatingChromeAppearance(
        useMaterial: true,
        fillBrightness: 0.0,
        fillOpacity: 0.55,
        tintRed: 0,
        tintGreen: 0,
        tintBlue: 0,
        tintOpacity: 0.0,
        matchAccent: false,
        borderOpacity: 0.28,
        shadowOpacity: 0.45,
        shadowRadius: 14
    )

    var tintColor: Color {
        Color(
            red: Double(tintRed),
            green: Double(tintGreen),
            blue: Double(tintBlue),
            opacity: Double(max(0, min(1, tintOpacity)))
        )
    }

    /// Resolved overlay fill — accent wash when `matchAccent`, otherwise the manual tint.
    func resolvedTintColor(accent: Color) -> Color {
        if matchAccent {
            let opacity = tintOpacity < 0.05 ? 0.42 : tintOpacity
            return accent.opacity(Double(max(0, min(1, opacity))))
        }
        return tintColor
    }

    var fillColor: Color {
        Color(
            white: Double(max(0, min(1, fillBrightness))),
            opacity: Double(max(0, min(1, fillOpacity)))
        )
    }

    mutating func setTint(_ color: Color) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        tintRed = r
        tintGreen = g
        tintBlue = b
        matchAccent = false
        if tintOpacity < 0.05 { tintOpacity = 0.45 }
    }
}

/// Compact size presets for the floating bottom bar (dead-simple chrome).
enum FloatingTabBarSizePreset: String, CaseIterable, Identifiable {
    case compact
    case standard
    case roomy

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .compact: return "chrome_bar_size_compact"
        case .standard: return "chrome_bar_size_standard"
        case .roomy: return "chrome_bar_size_roomy"
        }
    }

    var metrics: (padding: CGFloat, bottom: CGFloat, height: CGFloat, radius: CGFloat) {
        switch self {
        case .compact: return (12, 8, 56, 24)
        case .standard: return (16, 12, 66, 30)
        case .roomy: return (22, 16, 78, 34)
        }
    }

    static func matching(_ config: FloatingTabBarConfig) -> FloatingTabBarSizePreset? {
        for preset in allCases {
            let m = preset.metrics
            if abs(config.horizontalPadding - m.padding) < 0.5,
               abs(config.bottomOffset - m.bottom) < 0.5,
               abs(config.height - m.height) < 0.5,
               abs(config.cornerRadius - m.radius) < 0.5 {
                return preset
            }
        }
        return nil
    }
}

struct FloatingTabBarConfig: Equatable {
    var horizontalPadding: CGFloat
    var bottomOffset: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat
    var appearance: FloatingChromeAppearance

    /// Floating pill defaults (AirShare-style dock).
    static let floatingPill = FloatingTabBarConfig(
        horizontalPadding: 16,
        bottomOffset: 12,
        height: 66,
        cornerRadius: 30,
        appearance: .default
    )

    static let `default` = floatingPill

    static let minHorizontalPadding: CGFloat = 8
    static let maxHorizontalPadding: CGFloat = 40
    /// Keep ≥ 0 so the pill never sinks into the home indicator.
    static let minBottomOffset: CGFloat = 0
    static let maxBottomOffset: CGFloat = 48
    static let minHeight: CGFloat = 52
    static let maxHeight: CGFloat = 96
    static let minCornerRadius: CGFloat = 12
    static let maxCornerRadius: CGFloat = 48

    mutating func applySizePreset(_ preset: FloatingTabBarSizePreset) {
        let m = preset.metrics
        horizontalPadding = m.padding
        bottomOffset = m.bottom
        height = m.height
        cornerRadius = m.radius
    }
}

/// Compact size presets for the floating top bar (parity with bottom bar).
enum FloatingTopBarSizePreset: String, CaseIterable, Identifiable {
    case compact
    case standard
    case roomy

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .compact: return "chrome_bar_size_compact"
        case .standard: return "chrome_bar_size_standard"
        case .roomy: return "chrome_bar_size_roomy"
        }
    }

    var metrics: (padding: CGFloat, top: CGFloat, radius: CGFloat) {
        switch self {
        case .compact: return (8, 4, 22)
        case .standard: return (12, 6, 28)
        case .roomy: return (18, 10, 34)
        }
    }

    static func matching(_ config: FloatingTopBarConfig) -> FloatingTopBarSizePreset? {
        for preset in allCases {
            let m = preset.metrics
            if abs(config.horizontalPadding - m.padding) < 0.5,
               abs(config.topOffset - m.top) < 0.5,
               abs(config.cornerRadius - m.radius) < 0.5 {
                return preset
            }
        }
        return nil
    }
}

struct FloatingTopBarConfig: Equatable {
    var horizontalPadding: CGFloat
    var topOffset: CGFloat
    var cornerRadius: CGFloat
    var appearance: FloatingChromeAppearance

    static let `default` = FloatingTopBarConfig(
        horizontalPadding: 12,
        topOffset: 6,
        cornerRadius: 28,
        appearance: .default
    )

    static let minHorizontalPadding: CGFloat = 4
    static let maxHorizontalPadding: CGFloat = 32
    static let minTopOffset: CGFloat = 0
    static let maxTopOffset: CGFloat = 28
    static let minCornerRadius: CGFloat = 12
    static let maxCornerRadius: CGFloat = 40

    mutating func applySizePreset(_ preset: FloatingTopBarSizePreset) {
        let m = preset.metrics
        horizontalPadding = m.padding
        topOffset = m.top
        cornerRadius = m.radius
    }
}

/// Look + corner radius for the Apple ID / AS License account dropdown panel.
struct AccountDropdownConfig: Equatable {
    var cornerRadius: CGFloat
    var appearance: FloatingChromeAppearance

    /// Dense charcoal glass — matches the signed-out Apple ID Login panel.
    static let `default` = AccountDropdownConfig(
        cornerRadius: 20,
        appearance: FloatingChromeAppearance(
            useMaterial: true,
            fillBrightness: 0.10,
            fillOpacity: 0.94,
            tintRed: 0,
            tintGreen: 0,
            tintBlue: 0,
            tintOpacity: 0,
            matchAccent: false,
            borderOpacity: 0.12,
            shadowOpacity: 0.50,
            shadowRadius: 18
        )
    )

    static let minCornerRadius: CGFloat = 12
    static let maxCornerRadius: CGFloat = 32
}

/// Look + corner radius for the top-bar Theme (paint palette) dropdown panel.
struct ThemePanelConfig: Equatable {
    var cornerRadius: CGFloat
    var appearance: FloatingChromeAppearance

    static let `default` = ThemePanelConfig(
        cornerRadius: 20,
        appearance: FloatingChromeAppearance(
            useMaterial: true,
            fillBrightness: 0.10,
            fillOpacity: 0.92,
            tintRed: 0,
            tintGreen: 0,
            tintBlue: 0,
            tintOpacity: 0,
            matchAccent: false,
            borderOpacity: 0.30,
            shadowOpacity: 0.50,
            shadowRadius: 18
        )
    )

    static let minCornerRadius: CGFloat = 12
    static let maxCornerRadius: CGFloat = 32
}

enum ScreenSafeArea {
    static var bottom: CGFloat {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            let window = windowScene.windows.first(where: \.isKeyWindow) ?? windowScene.windows.first
            if let window { return window.safeAreaInsets.bottom }
        }
        return 0
    }

    static var top: CGFloat {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            let window = windowScene.windows.first(where: \.isKeyWindow) ?? windowScene.windows.first
            if let window { return window.safeAreaInsets.top }
        }
        return 0
    }
}

final class TabBarStyleManager: ObservableObject {
    static let shared = TabBarStyleManager()

    /// Product chrome is floating-card only.
    @Published var currentStyle: TabBarStyle = .floatingCard {
        didSet {
            UserDefaults.standard.set(currentStyle.rawValue, forKey: "TabBarStyle")
        }
    }

    @Published var floatingConfig: FloatingTabBarConfig {
        didSet { saveTabConfig(floatingConfig, prefix: "FloatingTabBar") }
    }

    @Published var topBarConfig: FloatingTopBarConfig {
        didSet { saveTopConfig(topBarConfig, prefix: "FloatingTopBar") }
    }

    /// Floating (centered title) vs Tube (AirShare brand + mail + log bell).
    @Published var topBarLayout: TopBarLayoutStyle {
        didSet { UserDefaults.standard.set(topBarLayout.rawValue, forKey: "FloatingTopBar.layoutStyle") }
    }

    @Published var accountDropdownConfig: AccountDropdownConfig {
        didSet { saveAccountDropdownConfig(accountDropdownConfig, prefix: "AccountDropdown") }
    }

    @Published var themePanelConfig: ThemePanelConfig {
        didSet { saveThemePanelConfig(themePanelConfig, prefix: "ThemePanel") }
    }

    var activeConfig: FloatingTabBarConfig {
        get { floatingConfig }
        set { floatingConfig = newValue }
    }

    private init() {
        // Migrate away from the removed Default / system dock style.
        UserDefaults.standard.set(TabBarStyle.floatingCard.rawValue, forKey: "TabBarStyle")
        UserDefaults.standard.set(false, forKey: "TabBarStyle.userChoseSystem")
        UserDefaults.standard.set(true, forKey: "APP.tabChrome.v5")

        var tab = Self.loadTabConfig(prefix: "FloatingTabBar", fallback: .floatingPill)
        var top = Self.loadTopConfig(prefix: "FloatingTopBar", fallback: .default)
        var migratedBlack = false
        // One-shot: drop the navy chrome wash back to black glass (Accent Match is optional).
        if UserDefaults.standard.object(forKey: "APP.chromeBlackBase.v1") == nil {
            if Self.isLegacyNavyChrome(tab.appearance) {
                tab.appearance = .default
                migratedBlack = true
            }
            if Self.isLegacyNavyChrome(top.appearance) {
                top.appearance = .default
                migratedBlack = true
            }
            UserDefaults.standard.set(true, forKey: "APP.chromeBlackBase.v1")
        }

        self.floatingConfig = tab
        self.topBarConfig = top
        if let raw = UserDefaults.standard.string(forKey: "FloatingTopBar.layoutStyle"),
           let layout = TopBarLayoutStyle(rawValue: raw) {
            self.topBarLayout = layout
        } else {
            self.topBarLayout = .floating
        }
        self.accountDropdownConfig = Self.loadAccountDropdownConfig(prefix: "AccountDropdown", fallback: .default)
        self.themePanelConfig = Self.loadThemePanelConfig(prefix: "ThemePanel", fallback: .default)

        if migratedBlack {
            saveTabConfig(floatingConfig, prefix: "FloatingTabBar")
            saveTopConfig(topBarConfig, prefix: "FloatingTopBar")
        }
    }

    /// Previous navy default (~#0E2B5A tint) — safe to replace with black base.
    private static func isLegacyNavyChrome(_ appearance: FloatingChromeAppearance) -> Bool {
        !appearance.matchAccent
            && appearance.tintOpacity > 0.2
            && appearance.tintRed > 0.03 && appearance.tintRed < 0.10
            && appearance.tintGreen > 0.10 && appearance.tintGreen < 0.22
            && appearance.tintBlue > 0.25 && appearance.tintBlue < 0.45
    }

    func resetActiveConfig() {
        floatingConfig = .floatingPill
    }

    func resetFloatingConfig() {
        resetActiveConfig()
    }

    func resetTopBarLayout() {
        topBarLayout = .floating
    }

    func resetTopBarConfig() {
        topBarConfig = .default
    }

    func resetAccountDropdownConfig() {
        accountDropdownConfig = .default
    }

    func resetThemePanelConfig() {
        themePanelConfig = .default
    }

    // MARK: - Persistence

    private static func loadTabConfig(prefix: String, fallback: FloatingTabBarConfig) -> FloatingTabBarConfig {
        var config = fallback
        if UserDefaults.standard.object(forKey: "\(prefix)_horizontalPadding") != nil {
            config.horizontalPadding = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_horizontalPadding"))
        }
        if UserDefaults.standard.object(forKey: "\(prefix)_bottomOffset") != nil {
            config.bottomOffset = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_bottomOffset"))
        }
        if UserDefaults.standard.object(forKey: "\(prefix)_height") != nil {
            config.height = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_height"))
        }
        if UserDefaults.standard.object(forKey: "\(prefix)_cornerRadius") != nil {
            config.cornerRadius = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_cornerRadius"))
        }
        // Clamp after removing negative bottom offsets from older builds.
        config.bottomOffset = max(FloatingTabBarConfig.minBottomOffset, config.bottomOffset)
        config.horizontalPadding = max(FloatingTabBarConfig.minHorizontalPadding, config.horizontalPadding)
        config.appearance = loadAppearance(prefix: prefix, fallback: fallback.appearance)
        return config
    }

    private static func loadTopConfig(prefix: String, fallback: FloatingTopBarConfig) -> FloatingTopBarConfig {
        var config = fallback
        if UserDefaults.standard.object(forKey: "\(prefix)_horizontalPadding") != nil {
            config.horizontalPadding = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_horizontalPadding"))
        }
        if UserDefaults.standard.object(forKey: "\(prefix)_topOffset") != nil {
            config.topOffset = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_topOffset"))
        }
        if UserDefaults.standard.object(forKey: "\(prefix)_cornerRadius") != nil {
            config.cornerRadius = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_cornerRadius"))
        }
        config.appearance = loadAppearance(prefix: prefix, fallback: fallback.appearance)
        return config
    }

    private static func loadAppearance(prefix: String, fallback: FloatingChromeAppearance) -> FloatingChromeAppearance {
        var appearance = fallback
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "\(prefix)_useMaterial") != nil {
            appearance.useMaterial = defaults.bool(forKey: "\(prefix)_useMaterial")
        }
        if defaults.object(forKey: "\(prefix)_fillBrightness") != nil {
            appearance.fillBrightness = CGFloat(defaults.float(forKey: "\(prefix)_fillBrightness"))
        }
        if defaults.object(forKey: "\(prefix)_fillOpacity") != nil {
            appearance.fillOpacity = CGFloat(defaults.float(forKey: "\(prefix)_fillOpacity"))
        }
        if defaults.object(forKey: "\(prefix)_tintRed") != nil {
            appearance.tintRed = CGFloat(defaults.float(forKey: "\(prefix)_tintRed"))
            appearance.tintGreen = CGFloat(defaults.float(forKey: "\(prefix)_tintGreen"))
            appearance.tintBlue = CGFloat(defaults.float(forKey: "\(prefix)_tintBlue"))
            appearance.tintOpacity = CGFloat(defaults.float(forKey: "\(prefix)_tintOpacity"))
        }
        if defaults.object(forKey: "\(prefix)_matchAccent") != nil {
            appearance.matchAccent = defaults.bool(forKey: "\(prefix)_matchAccent")
        }
        if defaults.object(forKey: "\(prefix)_borderOpacity") != nil {
            appearance.borderOpacity = CGFloat(defaults.float(forKey: "\(prefix)_borderOpacity"))
        }
        if defaults.object(forKey: "\(prefix)_shadowOpacity") != nil {
            appearance.shadowOpacity = CGFloat(defaults.float(forKey: "\(prefix)_shadowOpacity"))
        }
        if defaults.object(forKey: "\(prefix)_shadowRadius") != nil {
            appearance.shadowRadius = CGFloat(defaults.float(forKey: "\(prefix)_shadowRadius"))
        }
        return appearance
    }

    private func saveTabConfig(_ config: FloatingTabBarConfig, prefix: String) {
        UserDefaults.standard.set(Float(config.horizontalPadding), forKey: "\(prefix)_horizontalPadding")
        UserDefaults.standard.set(Float(config.bottomOffset), forKey: "\(prefix)_bottomOffset")
        UserDefaults.standard.set(Float(config.height), forKey: "\(prefix)_height")
        UserDefaults.standard.set(Float(config.cornerRadius), forKey: "\(prefix)_cornerRadius")
        saveAppearance(config.appearance, prefix: prefix)
    }

    private func saveTopConfig(_ config: FloatingTopBarConfig, prefix: String) {
        UserDefaults.standard.set(Float(config.horizontalPadding), forKey: "\(prefix)_horizontalPadding")
        UserDefaults.standard.set(Float(config.topOffset), forKey: "\(prefix)_topOffset")
        UserDefaults.standard.set(Float(config.cornerRadius), forKey: "\(prefix)_cornerRadius")
        saveAppearance(config.appearance, prefix: prefix)
    }

    private static func loadAccountDropdownConfig(prefix: String, fallback: AccountDropdownConfig) -> AccountDropdownConfig {
        var config = fallback
        if UserDefaults.standard.object(forKey: "\(prefix)_cornerRadius") != nil {
            config.cornerRadius = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_cornerRadius"))
        }
        config.appearance = loadAppearance(prefix: prefix, fallback: fallback.appearance)
        return config
    }

    private func saveAccountDropdownConfig(_ config: AccountDropdownConfig, prefix: String) {
        UserDefaults.standard.set(Float(config.cornerRadius), forKey: "\(prefix)_cornerRadius")
        saveAppearance(config.appearance, prefix: prefix)
    }

    private static func loadThemePanelConfig(prefix: String, fallback: ThemePanelConfig) -> ThemePanelConfig {
        var config = fallback
        if UserDefaults.standard.object(forKey: "\(prefix)_cornerRadius") != nil {
            config.cornerRadius = CGFloat(UserDefaults.standard.float(forKey: "\(prefix)_cornerRadius"))
        }
        config.appearance = loadAppearance(prefix: prefix, fallback: fallback.appearance)
        return config
    }

    private func saveThemePanelConfig(_ config: ThemePanelConfig, prefix: String) {
        UserDefaults.standard.set(Float(config.cornerRadius), forKey: "\(prefix)_cornerRadius")
        saveAppearance(config.appearance, prefix: prefix)
    }

    private func saveAppearance(_ appearance: FloatingChromeAppearance, prefix: String) {
        let defaults = UserDefaults.standard
        defaults.set(appearance.useMaterial, forKey: "\(prefix)_useMaterial")
        defaults.set(Float(appearance.fillBrightness), forKey: "\(prefix)_fillBrightness")
        defaults.set(Float(appearance.fillOpacity), forKey: "\(prefix)_fillOpacity")
        defaults.set(Float(appearance.tintRed), forKey: "\(prefix)_tintRed")
        defaults.set(Float(appearance.tintGreen), forKey: "\(prefix)_tintGreen")
        defaults.set(Float(appearance.tintBlue), forKey: "\(prefix)_tintBlue")
        defaults.set(Float(appearance.tintOpacity), forKey: "\(prefix)_tintOpacity")
        defaults.set(appearance.matchAccent, forKey: "\(prefix)_matchAccent")
        defaults.set(Float(appearance.borderOpacity), forKey: "\(prefix)_borderOpacity")
        defaults.set(Float(appearance.shadowOpacity), forKey: "\(prefix)_shadowOpacity")
        defaults.set(Float(appearance.shadowRadius), forKey: "\(prefix)_shadowRadius")
    }
}
