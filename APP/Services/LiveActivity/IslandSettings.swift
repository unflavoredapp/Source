import Foundation
import SwiftUI
import UIKit

extension Notification.Name {
    static let islandSettingsChanged = Notification.Name("APP.island.settingsChanged")
    static let islandSnapshotsChanged = Notification.Name("APP.island.snapshotsChanged")
}

/// Screen-edge process rim — visible while a task runs; touch the border to reveal details.
struct EdgeIndicatorConfig: Equatable {
    var borderWidth: CGFloat
    var cornerInset: CGFloat
    var touchSlop: CGFloat
    var opacity: CGFloat
    var pulseEnabled: Bool
    var progressTrimEnabled: Bool
    /// 0…1 RGB tint (opacity uses `opacity`).
    var tintRed: CGFloat
    var tintGreen: CGFloat
    var tintBlue: CGFloat
    /// When false, uses the app accent color.
    var useCustomTint: Bool

    /// Defaults match the continuous glowing rim mockup (full loop, wraps notch).
    static let `default` = EdgeIndicatorConfig(
        borderWidth: 2.5,
        cornerInset: 1,
        touchSlop: 20,
        opacity: 0.95,
        pulseEnabled: false,
        progressTrimEnabled: false,
        tintRed: 0.20,
        tintGreen: 0.55,
        tintBlue: 1.0,
        useCustomTint: false
    )

    static let minBorderWidth: CGFloat = 1
    static let maxBorderWidth: CGFloat = 8
    static let minCornerInset: CGFloat = 0
    static let maxCornerInset: CGFloat = 10
    static let minTouchSlop: CGFloat = 10
    static let maxTouchSlop: CGFloat = 36
    static let minOpacity: CGFloat = 0.25
    static let maxOpacity: CGFloat = 1

    var tintColor: Color {
        Color(
            red: Double(tintRed),
            green: Double(tintGreen),
            blue: Double(tintBlue)
        )
    }

    mutating func setTint(_ color: Color) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        tintRed = r
        tintGreen = g
        tintBlue = b
        useCustomTint = true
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
        if defaults.object(forKey: "\(prefix)_useCustomTint") != nil {
            config.useCustomTint = defaults.bool(forKey: "\(prefix)_useCustomTint")
            config.tintRed = CGFloat(defaults.float(forKey: "\(prefix)_tintRed"))
            config.tintGreen = CGFloat(defaults.float(forKey: "\(prefix)_tintGreen"))
            config.tintBlue = CGFloat(defaults.float(forKey: "\(prefix)_tintBlue"))
        }
        config.borderWidth = min(max(config.borderWidth, minBorderWidth), maxBorderWidth)
        config.cornerInset = min(max(config.cornerInset, minCornerInset), maxCornerInset)
        config.touchSlop = min(max(config.touchSlop, minTouchSlop), maxTouchSlop)
        config.opacity = min(max(config.opacity, minOpacity), maxOpacity)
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
        defaults.set(Float(config.borderWidth), forKey: "\(prefix)_borderWidth")
        defaults.set(Float(config.cornerInset), forKey: "\(prefix)_cornerInset")
        defaults.set(Float(config.touchSlop), forKey: "\(prefix)_touchSlop")
        defaults.set(Float(config.opacity), forKey: "\(prefix)_opacity")
        defaults.set(config.pulseEnabled, forKey: "\(prefix)_pulseEnabled")
        defaults.set(config.progressTrimEnabled, forKey: "\(prefix)_progressTrimEnabled")
        defaults.set(config.useCustomTint, forKey: "\(prefix)_useCustomTint")
        defaults.set(Float(config.tintRed), forKey: "\(prefix)_tintRed")
        defaults.set(Float(config.tintGreen), forKey: "\(prefix)_tintGreen")
        defaults.set(Float(config.tintBlue), forKey: "\(prefix)_tintBlue")
    }
}
