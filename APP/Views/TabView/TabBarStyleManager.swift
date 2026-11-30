import Foundation
import SwiftUI

enum TabBarStyle: String, CaseIterable, Identifiable {
    case systemDefault
    case floatingCard

    var id: String { rawValue }

    var name: String {
        switch self {
        case .systemDefault: return "tab_style_default".localized
        case .floatingCard: return "tab_style_floating".localized
        }
    }

    var icon: String {
        switch self {
        case .systemDefault: return "square"
        case .floatingCard: return "square.stack.3d.up"
        }
    }

    /// Top chrome follows the same Default / Floating Card switch.
    /// Top chrome always floats like the floating tab pill (never edge-to-edge black).
    var usesFloatingTopBar: Bool { true }
    var usesFloatingTabBar: Bool { self == .floatingCard }
}

struct FloatingTabBarConfig: Equatable {
    var horizontalPadding: CGFloat
    var bottomOffset: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat

    /// Docked full-width Default bar.
    static let docked = FloatingTabBarConfig(
        horizontalPadding: 0,
        bottomOffset: 0,
        height: 56,
        cornerRadius: 0
    )

    /// Floating pill defaults (AirShare-style dock).
    static let floatingPill = FloatingTabBarConfig(
        horizontalPadding: 16,
        bottomOffset: 12,
        height: 66,
        cornerRadius: 30
    )

    /// Product default is the floating pill.
    static let `default` = floatingPill

    static let minHorizontalPadding: CGFloat = 0
    static let maxHorizontalPadding: CGFloat = 100
    static let minBottomOffset: CGFloat = -50
    static let maxBottomOffset: CGFloat = 80
    static let minHeight: CGFloat = 36
    static let maxHeight: CGFloat = 120
    static let minCornerRadius: CGFloat = 0
    static let maxCornerRadius: CGFloat = 60
}

final class TabBarStyleManager: ObservableObject {
    static let shared = TabBarStyleManager()

    @Published var currentStyle: TabBarStyle {
        didSet {
            UserDefaults.standard.set(currentStyle.rawValue, forKey: "TabBarStyle")
        }
    }

    /// Per-style customization — switching styles keeps each set of values.
    @Published var dockedConfig: FloatingTabBarConfig {
        didSet { saveConfig(dockedConfig, prefix: "DockedTabBar") }
    }

    @Published var floatingConfig: FloatingTabBarConfig {
        didSet { saveConfig(floatingConfig, prefix: "FloatingTabBar") }
    }

    /// Active metrics for the current style.
    var activeConfig: FloatingTabBarConfig {
        get { currentStyle == .floatingCard ? floatingConfig : dockedConfig }
        set {
            if currentStyle == .floatingCard {
                floatingConfig = newValue
            } else {
                dockedConfig = newValue
            }
        }
    }

    private init() {
        let userChoseSystem = UserDefaults.standard.bool(forKey: "TabBarStyle.userChoseSystem")
        var style: TabBarStyle = .floatingCard

        if let saved = UserDefaults.standard.string(forKey: "TabBarStyle"),
           let parsed = TabBarStyle(rawValue: saved) {
            style = parsed
        }

        // v4: Floating dock + floating top bar is the product default on every tab.
        // Keep system/docked only if the user explicitly chose it.
        if UserDefaults.standard.object(forKey: "APP.tabChrome.v4") == nil {
            UserDefaults.standard.set(true, forKey: "APP.tabChrome.v4")
            if !userChoseSystem {
                style = .floatingCard
            }
        } else if !userChoseSystem, UserDefaults.standard.object(forKey: "TabBarStyle") == nil {
            style = .floatingCard
        }

        self.currentStyle = style
        self.dockedConfig = Self.loadConfig(prefix: "DockedTabBar", fallback: .docked)
        self.floatingConfig = Self.loadConfig(prefix: "FloatingTabBar", fallback: .floatingPill)
        UserDefaults.standard.set(style.rawValue, forKey: "TabBarStyle")
        UserDefaults.standard.set(true, forKey: "APP.tabChrome.v3")
    }

    private static func loadConfig(prefix: String, fallback: FloatingTabBarConfig) -> FloatingTabBarConfig {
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
        return config
    }

    private func saveConfig(_ config: FloatingTabBarConfig, prefix: String) {
        UserDefaults.standard.set(Float(config.horizontalPadding), forKey: "\(prefix)_horizontalPadding")
        UserDefaults.standard.set(Float(config.bottomOffset), forKey: "\(prefix)_bottomOffset")
        UserDefaults.standard.set(Float(config.height), forKey: "\(prefix)_height")
        UserDefaults.standard.set(Float(config.cornerRadius), forKey: "\(prefix)_cornerRadius")
    }

    func resetActiveConfig() {
        if currentStyle == .floatingCard {
            floatingConfig = .floatingPill
        } else {
            dockedConfig = .docked
        }
    }

    func resetFloatingConfig() {
        resetActiveConfig()
    }
}
