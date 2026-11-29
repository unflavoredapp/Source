import SwiftUI

/// Compatibility palette so AirShare Developer tools compile against Source theming.
enum Theme {
    static var stroke: Color { Color.white.opacity(0.15) }
    static var text: Color { .white }
    static var subtle: Color { Color.white.opacity(0.55) }
    static var card: Color { Color.white.opacity(0.10) }
    /// Prefer `ThemeManager.shared.accentColor` in views; this is a static fallback.
    static var accent: Color { Color(red: 0.27, green: 0.56, blue: 0.97) }
}
