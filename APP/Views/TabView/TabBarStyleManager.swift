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
    var usesFloatingTopBar: Bool { self == .floatingCard }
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

    /// Floating pill defaults (matches reference card).
    static let floatingPill = FloatingTabBarConfig(
        horizontalPadding: 16,
        bottomOffset: 10,
        height: 64,
        cornerRadius: 28
    )

    static let `default` = docked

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
            // Swap to style-appropriate defaults when switching unless user tuned floating.
            if currentStyle == .floatingCard,
               floatingConfig.cornerRadius == 0 && floatingConfig.horizontalPadding == 0 {
                floatingConfig = .floatingPill
            }
        }
    }

    @Published var floatingConfig: FloatingTabBarConfig {
        didSet {
            saveFloatingConfig()
        }
    }

    private init() {
        let style: TabBarStyle
        if let saved = UserDefaults.standard.string(forKey: "TabBarStyle"),
           let parsed = TabBarStyle(rawValue: saved) {
            style = parsed
        } else {
            // Default = docked frosted bar (user's current look).
            style = .systemDefault
        }

        self.currentStyle = style
        self.floatingConfig = style == .floatingCard ? .floatingPill : .docked
        UserDefaults.standard.set(style.rawValue, forKey: "TabBarStyle")

        // One-time migrate away from the old "always floatingCard + zero insets" reset.
        if UserDefaults.standard.object(forKey: "APP.tabChrome.v2") == nil {
            UserDefaults.standard.set(true, forKey: "APP.tabChrome.v2")
            if style == .floatingCard {
                // Preserve custom floats; otherwise seed pill defaults.
                loadFloatingConfig()
                if floatingConfig.cornerRadius < 8 {
                    floatingConfig = .floatingPill
                }
            } else {
                floatingConfig = .docked
            }
        } else {
            loadFloatingConfig()
        }
    }

    private func saveFloatingConfig() {
        UserDefaults.standard.set(Float(floatingConfig.horizontalPadding), forKey: "FloatingTabBar_horizontalPadding")
        UserDefaults.standard.set(Float(floatingConfig.bottomOffset), forKey: "FloatingTabBar_bottomOffset")
        UserDefaults.standard.set(Float(floatingConfig.height), forKey: "FloatingTabBar_height")
        UserDefaults.standard.set(Float(floatingConfig.cornerRadius), forKey: "FloatingTabBar_cornerRadius")
    }

    private func loadFloatingConfig() {
        var config = currentStyle == .floatingCard ? FloatingTabBarConfig.floatingPill : .docked

        if UserDefaults.standard.object(forKey: "FloatingTabBar_horizontalPadding") != nil {
            config.horizontalPadding = CGFloat(UserDefaults.standard.float(forKey: "FloatingTabBar_horizontalPadding"))
        }
        if UserDefaults.standard.object(forKey: "FloatingTabBar_bottomOffset") != nil {
            config.bottomOffset = CGFloat(UserDefaults.standard.float(forKey: "FloatingTabBar_bottomOffset"))
        }
        if UserDefaults.standard.object(forKey: "FloatingTabBar_height") != nil {
            config.height = CGFloat(UserDefaults.standard.float(forKey: "FloatingTabBar_height"))
        }
        if UserDefaults.standard.object(forKey: "FloatingTabBar_cornerRadius") != nil {
            config.cornerRadius = CGFloat(UserDefaults.standard.float(forKey: "FloatingTabBar_cornerRadius"))
        }

        self.floatingConfig = config
    }

    func resetFloatingConfig() {
        floatingConfig = currentStyle == .floatingCard ? .floatingPill : .docked
    }
}
