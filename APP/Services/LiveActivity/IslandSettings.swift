import Foundation
import SwiftUI
import UIKit

extension Notification.Name {
    static let islandSettingsChanged = Notification.Name("APP.island.settingsChanged")
    static let islandSnapshotsChanged = Notification.Name("APP.island.snapshotsChanged")
}

enum EdgeBorderColorMode: String, CaseIterable, Identifiable, Equatable {
    case accent
    case solid
    case mismatch
    case rainbow

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .accent: return "live_island_edge_mode_accent"
        case .solid: return "live_island_edge_mode_solid"
        case .mismatch: return "live_island_edge_mode_mismatch"
        case .rainbow: return "live_island_edge_mode_rainbow"
        }
    }
}

/// In-app process indicator style — edge rim, capsule, ambient wash, corners, or orb.
enum EdgeIndicatorKind: String, CaseIterable, Identifiable, Equatable {
    case edge
    case capsule
    case ambient
    case corners
    case orb

    var id: String { rawValue }

    /// All indicator kinds are offered in Settings.
    static var selectableCases: [EdgeIndicatorKind] { Array(allCases) }

    var titleKey: String {
        switch self {
        case .edge: return "live_island_kind_edge"
        case .capsule: return "live_island_kind_capsule"
        case .ambient: return "live_island_kind_ambient"
        case .corners: return "live_island_kind_corners"
        case .orb: return "live_island_kind_orb"
        }
    }

    var hintKey: String {
        switch self {
        case .edge: return "live_island_kind_edge_hint"
        case .capsule: return "live_island_kind_capsule_hint"
        case .ambient: return "live_island_kind_ambient_hint"
        case .corners: return "live_island_kind_corners_hint"
        case .orb: return "live_island_kind_orb_hint"
        }
    }

    var usesEdgeLayout: Bool {
        switch self {
        case .edge, .ambient, .corners: return true
        case .capsule, .orb: return false
        }
    }

    var usesEdgeAnimation: Bool {
        switch self {
        case .edge: return true
        case .capsule, .ambient, .corners, .orb: return false
        }
    }

    /// Identity — persisted kinds stay as selected.
    var resolved: EdgeIndicatorKind { self }
}

/// Motion style for the screen-edge process indicator (not just a static line).
enum EdgeBorderAnimationStyle: String, CaseIterable, Identifiable, Equatable {
    case glow
    case pulse
    case chase
    case comet
    case dash
    case sparkle
    case progress

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .glow: return "live_island_edge_anim_glow"
        case .pulse: return "live_island_edge_anim_pulse"
        case .chase: return "live_island_edge_anim_chase"
        case .comet: return "live_island_edge_anim_comet"
        case .dash: return "live_island_edge_anim_dash"
        case .sparkle: return "live_island_edge_anim_sparkle"
        case .progress: return "live_island_edge_anim_progress"
        }
    }

    var needsTimeline: Bool {
        switch self {
        case .glow, .progress: return false
        case .pulse, .chase, .comet, .dash, .sparkle: return true
        }
    }
}

/// In-app process indicator — rim, capsule, ambient wash, corners, or orb.
struct EdgeIndicatorConfig: Equatable {
    var kind: EdgeIndicatorKind
    var borderWidth: CGFloat
    var cornerInset: CGFloat
    var touchSlop: CGFloat
    var opacity: CGFloat
    var pulseEnabled: Bool
    var progressTrimEnabled: Bool
    var animationStyle: EdgeBorderAnimationStyle
    /// Motion speed for chase / comet / dash / sparkle / pulse (cycles per second).
    var animationSpeed: CGFloat
    var colorMode: EdgeBorderColorMode
    /// Primary custom color (solid / mismatch / legacy).
    var tintRed: CGFloat
    var tintGreen: CGFloat
    var tintBlue: CGFloat
    /// Second color for mismatch mode.
    var secondRed: CGFloat
    var secondGreen: CGFloat
    var secondBlue: CGFloat
    /// Rainbow spin speed (cycles per second).
    var rainbowSpeed: CGFloat

    /// Defaults: glowing edge rim around the display.
    static let `default` = EdgeIndicatorConfig(
        kind: .edge,
        borderWidth: 2.5,
        cornerInset: 1,
        touchSlop: 20,
        opacity: 0.95,
        pulseEnabled: false,
        progressTrimEnabled: false,
        animationStyle: .glow,
        animationSpeed: 0.55,
        colorMode: .accent,
        tintRed: 0.20,
        tintGreen: 0.55,
        tintBlue: 1.0,
        secondRed: 1.0,
        secondGreen: 0.35,
        secondBlue: 0.55,
        rainbowSpeed: 0.35
    )

    static let minBorderWidth: CGFloat = 1
    static let maxBorderWidth: CGFloat = 8
    static let minCornerInset: CGFloat = 0
    static let maxCornerInset: CGFloat = 10
    static let minTouchSlop: CGFloat = 10
    static let maxTouchSlop: CGFloat = 36
    static let minOpacity: CGFloat = 0.25
    static let maxOpacity: CGFloat = 1
    static let minRainbowSpeed: CGFloat = 0.05
    static let maxRainbowSpeed: CGFloat = 1.5
    static let minAnimationSpeed: CGFloat = 0.1
    static let maxAnimationSpeed: CGFloat = 2.0

    var tintColor: Color {
        Color(red: Double(tintRed), green: Double(tintGreen), blue: Double(tintBlue))
    }

    var secondColor: Color {
        Color(red: Double(secondRed), green: Double(secondGreen), blue: Double(secondBlue))
    }

    mutating func setTint(_ color: Color) {
        let components = Self.rgba(color)
        tintRed = components.r
        tintGreen = components.g
        tintBlue = components.b
        if colorMode == .accent { colorMode = .solid }
    }

    mutating func setSecondTint(_ color: Color) {
        let components = Self.rgba(color)
        secondRed = components.r
        secondGreen = components.g
        secondBlue = components.b
        colorMode = .mismatch
    }

    private static func rgba(_ color: Color) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    static var rainbowColors: [Color] {
        [
            Color(red: 1, green: 0.25, blue: 0.35),
            Color(red: 1, green: 0.55, blue: 0.15),
            Color(red: 1, green: 0.92, blue: 0.2),
            Color(red: 0.25, green: 0.9, blue: 0.4),
            Color(red: 0.2, green: 0.55, blue: 1),
            Color(red: 0.55, green: 0.3, blue: 1),
            Color(red: 1, green: 0.25, blue: 0.35)
        ]
    }
}

final class IslandSettings: ObservableObject {
    static let shared = IslandSettings()

    private enum Key {
        static let enabled = "APP.island.enabled"
        static let download = "APP.island.download"
        static let sign = "APP.island.sign"
        static let decrypt = "APP.island.decrypt"
        static let install = "APP.island.install"
        static let edgeIndicator = "APP.island.edgeIndicator"
        static let edgeAlways = "APP.island.edgeAlways"
        static let edgePrefix = "EdgeIndicator"
        // Legacy keys from the soft-island experiment.
        static let notchIsland = "APP.island.notchIsland"
        static let notchAlways = "APP.island.notchAlways"
    }

    @Published var isEnabled: Bool {
        didSet {
            persist()
            notify()
        }
    }

    @Published var showsDownload: Bool {
        didSet {
            persist()
            notify()
        }
    }

    @Published var showsSign: Bool {
        didSet {
            persist()
            notify()
        }
    }

    @Published var showsDecrypt: Bool {
        didSet {
            persist()
            notify()
        }
    }

    @Published var showsInstall: Bool {
        didSet {
            persist()
            notify()
        }
    }

    /// Screen-edge border while a process runs (defaults on for notch / iPhone 13–style).
    @Published var showsEdgeIndicator: Bool {
        didSet {
            persist()
            notify()
        }
    }

    /// Also show the edge rim on hardware Dynamic Island devices.
    @Published var showsEdgeIndicatorOnAllDevices: Bool {
        didSet {
            persist()
            notify()
        }
    }

    @Published var edgeConfig: EdgeIndicatorConfig {
        didSet {
            saveEdgeConfig(edgeConfig)
            notify()
        }
    }

    private let defaults = UserDefaults.standard

    private init() {
        isEnabled = defaults.object(forKey: Key.enabled) as? Bool ?? true
        showsDownload = defaults.object(forKey: Key.download) as? Bool ?? true
        showsSign = defaults.object(forKey: Key.sign) as? Bool ?? true
        showsDecrypt = defaults.object(forKey: Key.decrypt) as? Bool ?? true
        showsInstall = defaults.object(forKey: Key.install) as? Bool ?? true

        if defaults.object(forKey: Key.edgeIndicator) != nil {
            showsEdgeIndicator = defaults.bool(forKey: Key.edgeIndicator)
        } else if defaults.object(forKey: Key.notchIsland) != nil {
            showsEdgeIndicator = defaults.bool(forKey: Key.notchIsland)
        } else {
            showsEdgeIndicator = true
        }

        if defaults.object(forKey: Key.edgeAlways) != nil {
            showsEdgeIndicatorOnAllDevices = defaults.bool(forKey: Key.edgeAlways)
        } else if defaults.object(forKey: Key.notchAlways) != nil {
            showsEdgeIndicatorOnAllDevices = defaults.bool(forKey: Key.notchAlways)
        } else {
            showsEdgeIndicatorOnAllDevices = false
        }

        edgeConfig = Self.loadEdgeConfig(prefix: Key.edgePrefix, fallback: .default)
    }

    var shouldPresentEdgeIndicator: Bool {
        guard isEnabled, showsEdgeIndicator else { return false }
        if showsEdgeIndicatorOnAllDevices { return true }
        // Default audience: notch screens (iPhone 13 family). Also show on non-cutout
        // phones — the rim still works. Skip auto-enable only on hardware DI unless opted in.
        return DeviceDisplayCutout.current != .dynamicIsland
    }

    func isVisible(_ kind: String) -> Bool {
        guard isEnabled else { return false }
        switch kind {
        case IslandTaskKind.download:
            return showsDownload
        case IslandTaskKind.sign:
            return showsSign
        case IslandTaskKind.decrypt:
            return showsDecrypt
        case IslandTaskKind.install:
            return showsInstall
        default:
            return true
        }
    }

    func resetEdgeConfig() {
        edgeConfig = .default
    }

    private func persist() {
        defaults.set(isEnabled, forKey: Key.enabled)
        defaults.set(showsDownload, forKey: Key.download)
        defaults.set(showsSign, forKey: Key.sign)
        defaults.set(showsDecrypt, forKey: Key.decrypt)
        defaults.set(showsInstall, forKey: Key.install)
        defaults.set(showsEdgeIndicator, forKey: Key.edgeIndicator)
        defaults.set(showsEdgeIndicatorOnAllDevices, forKey: Key.edgeAlways)
    }

    private func notify() {
        NotificationCenter.default.post(name: .islandSettingsChanged, object: self)
    }

    // MARK: - Persistence

    private static func loadEdgeConfig(prefix: String, fallback: EdgeIndicatorConfig) -> EdgeIndicatorConfig {
        var config = fallback
        let defaults = UserDefaults.standard
        if let kindRaw = defaults.string(forKey: "\(prefix)_kind"),
           let kind = EdgeIndicatorKind(rawValue: kindRaw) {
            config.kind = kind.resolved
        } else {
            config.kind = .edge
        }
        if defaults.object(forKey: "\(prefix)_borderWidth") != nil {
            config.borderWidth = CGFloat(defaults.float(forKey: "\(prefix)_borderWidth"))
        }
        if defaults.object(forKey: "\(prefix)_cornerInset") != nil {
            config.cornerInset = CGFloat(defaults.float(forKey: "\(prefix)_cornerInset"))
        }
        if defaults.object(forKey: "\(prefix)_touchSlop") != nil {
            config.touchSlop = CGFloat(defaults.float(forKey: "\(prefix)_touchSlop"))
        }
        if defaults.object(forKey: "\(prefix)_opacity") != nil {
            config.opacity = CGFloat(defaults.float(forKey: "\(prefix)_opacity"))
        }
        if defaults.object(forKey: "\(prefix)_pulseEnabled") != nil {
            config.pulseEnabled = defaults.bool(forKey: "\(prefix)_pulseEnabled")
        }
        if defaults.object(forKey: "\(prefix)_progressTrimEnabled") != nil {
            config.progressTrimEnabled = defaults.bool(forKey: "\(prefix)_progressTrimEnabled")
        }
        if let animRaw = defaults.string(forKey: "\(prefix)_animationStyle"),
           let style = EdgeBorderAnimationStyle(rawValue: animRaw) {
            config.animationStyle = style
        } else if config.progressTrimEnabled {
            config.animationStyle = .progress
        } else if config.pulseEnabled {
            config.animationStyle = .pulse
        }
        if defaults.object(forKey: "\(prefix)_animationSpeed") != nil {
            config.animationSpeed = CGFloat(defaults.float(forKey: "\(prefix)_animationSpeed"))
        }
        if let modeRaw = defaults.string(forKey: "\(prefix)_colorMode"),
           let mode = EdgeBorderColorMode(rawValue: modeRaw) {
            config.colorMode = mode
        } else if defaults.object(forKey: "\(prefix)_useCustomTint") != nil {
            // Migrate legacy solid-vs-accent flag.
            config.colorMode = defaults.bool(forKey: "\(prefix)_useCustomTint") ? .solid : .accent
        }
        if defaults.object(forKey: "\(prefix)_tintRed") != nil {
            config.tintRed = CGFloat(defaults.float(forKey: "\(prefix)_tintRed"))
            config.tintGreen = CGFloat(defaults.float(forKey: "\(prefix)_tintGreen"))
            config.tintBlue = CGFloat(defaults.float(forKey: "\(prefix)_tintBlue"))
        }
        if defaults.object(forKey: "\(prefix)_secondRed") != nil {
            config.secondRed = CGFloat(defaults.float(forKey: "\(prefix)_secondRed"))
            config.secondGreen = CGFloat(defaults.float(forKey: "\(prefix)_secondGreen"))
            config.secondBlue = CGFloat(defaults.float(forKey: "\(prefix)_secondBlue"))
        }
        if defaults.object(forKey: "\(prefix)_rainbowSpeed") != nil {
            config.rainbowSpeed = CGFloat(defaults.float(forKey: "\(prefix)_rainbowSpeed"))
        }
        config.borderWidth = min(max(config.borderWidth, minBorderWidth), maxBorderWidth)
        config.cornerInset = min(max(config.cornerInset, minCornerInset), maxCornerInset)
        config.touchSlop = min(max(config.touchSlop, minTouchSlop), maxTouchSlop)
        config.opacity = min(max(config.opacity, minOpacity), maxOpacity)
        config.rainbowSpeed = min(
            max(config.rainbowSpeed, EdgeIndicatorConfig.minRainbowSpeed),
            EdgeIndicatorConfig.maxRainbowSpeed
        )
        config.animationSpeed = min(
            max(config.animationSpeed, EdgeIndicatorConfig.minAnimationSpeed),
            EdgeIndicatorConfig.maxAnimationSpeed
        )
        // Keep legacy toggles in sync with the selected animation style.
        config.pulseEnabled = (config.animationStyle == .pulse)
        config.progressTrimEnabled = (config.animationStyle == .progress)
        return config
    }

    private static var minBorderWidth: CGFloat { EdgeIndicatorConfig.minBorderWidth }
    private static var maxBorderWidth: CGFloat { EdgeIndicatorConfig.maxBorderWidth }
    private static var minCornerInset: CGFloat { EdgeIndicatorConfig.minCornerInset }
    private static var maxCornerInset: CGFloat { EdgeIndicatorConfig.maxCornerInset }
    private static var minTouchSlop: CGFloat { EdgeIndicatorConfig.minTouchSlop }
    private static var maxTouchSlop: CGFloat { EdgeIndicatorConfig.maxTouchSlop }
    private static var minOpacity: CGFloat { EdgeIndicatorConfig.minOpacity }
    private static var maxOpacity: CGFloat { EdgeIndicatorConfig.maxOpacity }

    private func saveEdgeConfig(_ config: EdgeIndicatorConfig) {
        let prefix = Key.edgePrefix
        defaults.set(config.kind.rawValue, forKey: "\(prefix)_kind")
        defaults.set(Float(config.borderWidth), forKey: "\(prefix)_borderWidth")
        defaults.set(Float(config.cornerInset), forKey: "\(prefix)_cornerInset")
        defaults.set(Float(config.touchSlop), forKey: "\(prefix)_touchSlop")
        defaults.set(Float(config.opacity), forKey: "\(prefix)_opacity")
        defaults.set(config.animationStyle == .pulse, forKey: "\(prefix)_pulseEnabled")
        defaults.set(config.animationStyle == .progress, forKey: "\(prefix)_progressTrimEnabled")
        defaults.set(config.animationStyle.rawValue, forKey: "\(prefix)_animationStyle")
        defaults.set(Float(config.animationSpeed), forKey: "\(prefix)_animationSpeed")
        defaults.set(config.colorMode.rawValue, forKey: "\(prefix)_colorMode")
        defaults.set(config.colorMode == .solid || config.colorMode == .mismatch, forKey: "\(prefix)_useCustomTint")
        defaults.set(Float(config.tintRed), forKey: "\(prefix)_tintRed")
        defaults.set(Float(config.tintGreen), forKey: "\(prefix)_tintGreen")
        defaults.set(Float(config.tintBlue), forKey: "\(prefix)_tintBlue")
        defaults.set(Float(config.secondRed), forKey: "\(prefix)_secondRed")
        defaults.set(Float(config.secondGreen), forKey: "\(prefix)_secondGreen")
        defaults.set(Float(config.secondBlue), forKey: "\(prefix)_secondBlue")
        defaults.set(Float(config.rainbowSpeed), forKey: "\(prefix)_rainbowSpeed")
    }
}
