import Foundation
import SwiftUI
import UIKit

extension Notification.Name {
    static let islandSettingsChanged = Notification.Name("APP.island.settingsChanged")
    static let islandSnapshotsChanged = Notification.Name("APP.island.snapshotsChanged")
}

/// Soft Dynamic Island layout for notch screens (iPhone 13 family).
struct NotchIslandConfig: Equatable {
    var horizontalPadding: CGFloat
    var topOffset: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat
    var widthScale: CGFloat
    var appearance: FloatingChromeAppearance

    static let `default` = NotchIslandConfig(
        horizontalPadding: 72,
        topOffset: 2,
        height: 36,
        cornerRadius: 20,
        widthScale: 0.42,
        appearance: FloatingChromeAppearance(
            useMaterial: true,
            fillBrightness: 0.02,
            fillOpacity: 0.92,
            tintRed: 0,
            tintGreen: 0,
            tintBlue: 0,
            tintOpacity: 0,
            borderOpacity: 0.18,
            shadowOpacity: 0.35,
            shadowRadius: 10
        )
    )

    static let minHorizontalPadding: CGFloat = 24
    static let maxHorizontalPadding: CGFloat = 120
    static let minTopOffset: CGFloat = 0
    static let maxTopOffset: CGFloat = 24
    static let minHeight: CGFloat = 28
    static let maxHeight: CGFloat = 52
    static let minCornerRadius: CGFloat = 10
    static let maxCornerRadius: CGFloat = 28
    static let minWidthScale: CGFloat = 0.28
    static let maxWidthScale: CGFloat = 0.72
}

final class IslandSettings: ObservableObject {
    static let shared = IslandSettings()

    private enum Key {
        static let enabled = "APP.island.enabled"
        static let download = "APP.island.download"
        static let sign = "APP.island.sign"
        static let decrypt = "APP.island.decrypt"
        static let install = "APP.island.install"
        static let notchIsland = "APP.island.notchIsland"
        static let notchAlways = "APP.island.notchAlways"
        static let notchPrefix = "NotchIsland"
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

    /// In-app soft island under the notch (iPhone 13 / notch family).
    @Published var showsNotchIsland: Bool {
        didSet {
            persist()
            notify()
        }
    }

    /// When on, soft island also appears on Dynamic Island hardware (for preview / preference).
    @Published var showsNotchIslandOnAllDevices: Bool {
        didSet {
            persist()
            notify()
        }
    }

    @Published var notchConfig: NotchIslandConfig {
        didSet {
            saveNotchConfig(notchConfig)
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
        showsNotchIsland = defaults.object(forKey: Key.notchIsland) as? Bool ?? true
        showsNotchIslandOnAllDevices = defaults.object(forKey: Key.notchAlways) as? Bool ?? false
        notchConfig = Self.loadNotchConfig(prefix: Key.notchPrefix, fallback: .default)
    }

    var shouldPresentSoftIsland: Bool {
        guard isEnabled, showsNotchIsland else { return false }
        if showsNotchIslandOnAllDevices { return true }
        return DeviceDisplayCutout.current.prefersSoftIsland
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

    func resetNotchConfig() {
        notchConfig = .default
    }

    private func persist() {
        defaults.set(isEnabled, forKey: Key.enabled)
        defaults.set(showsDownload, forKey: Key.download)
        defaults.set(showsSign, forKey: Key.sign)
        defaults.set(showsDecrypt, forKey: Key.decrypt)
        defaults.set(showsInstall, forKey: Key.install)
        defaults.set(showsNotchIsland, forKey: Key.notchIsland)
        defaults.set(showsNotchIslandOnAllDevices, forKey: Key.notchAlways)
    }

    private func notify() {
        NotificationCenter.default.post(name: .islandSettingsChanged, object: self)
    }

    // MARK: - Notch config persistence

    private static func loadNotchConfig(prefix: String, fallback: NotchIslandConfig) -> NotchIslandConfig {
        var config = fallback
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "\(prefix)_horizontalPadding") != nil {
            config.horizontalPadding = CGFloat(defaults.float(forKey: "\(prefix)_horizontalPadding"))
        }
        if defaults.object(forKey: "\(prefix)_topOffset") != nil {
            config.topOffset = CGFloat(defaults.float(forKey: "\(prefix)_topOffset"))
        }
        if defaults.object(forKey: "\(prefix)_height") != nil {
            config.height = CGFloat(defaults.float(forKey: "\(prefix)_height"))
        }
        if defaults.object(forKey: "\(prefix)_cornerRadius") != nil {
            config.cornerRadius = CGFloat(defaults.float(forKey: "\(prefix)_cornerRadius"))
        }
        if defaults.object(forKey: "\(prefix)_widthScale") != nil {
            config.widthScale = CGFloat(defaults.float(forKey: "\(prefix)_widthScale"))
        }
        config.appearance = loadAppearance(prefix: prefix, fallback: fallback.appearance)
        config.horizontalPadding = min(
            max(config.horizontalPadding, NotchIslandConfig.minHorizontalPadding),
            NotchIslandConfig.maxHorizontalPadding
        )
        config.topOffset = min(max(config.topOffset, NotchIslandConfig.minTopOffset), NotchIslandConfig.maxTopOffset)
        config.height = min(max(config.height, NotchIslandConfig.minHeight), NotchIslandConfig.maxHeight)
        config.cornerRadius = min(
            max(config.cornerRadius, NotchIslandConfig.minCornerRadius),
            NotchIslandConfig.maxCornerRadius
        )
        config.widthScale = min(
            max(config.widthScale, NotchIslandConfig.minWidthScale),
            NotchIslandConfig.maxWidthScale
        )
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

    private func saveNotchConfig(_ config: NotchIslandConfig) {
        let prefix = Key.notchPrefix
        defaults.set(Float(config.horizontalPadding), forKey: "\(prefix)_horizontalPadding")
        defaults.set(Float(config.topOffset), forKey: "\(prefix)_topOffset")
        defaults.set(Float(config.height), forKey: "\(prefix)_height")
        defaults.set(Float(config.cornerRadius), forKey: "\(prefix)_cornerRadius")
        defaults.set(Float(config.widthScale), forKey: "\(prefix)_widthScale")
        let appearance = config.appearance
        defaults.set(appearance.useMaterial, forKey: "\(prefix)_useMaterial")
        defaults.set(Float(appearance.fillBrightness), forKey: "\(prefix)_fillBrightness")
        defaults.set(Float(appearance.fillOpacity), forKey: "\(prefix)_fillOpacity")
        defaults.set(Float(appearance.tintRed), forKey: "\(prefix)_tintRed")
        defaults.set(Float(appearance.tintGreen), forKey: "\(prefix)_tintGreen")
        defaults.set(Float(appearance.tintBlue), forKey: "\(prefix)_tintBlue")
        defaults.set(Float(appearance.tintOpacity), forKey: "\(prefix)_tintOpacity")
        defaults.set(Float(appearance.borderOpacity), forKey: "\(prefix)_borderOpacity")
        defaults.set(Float(appearance.shadowOpacity), forKey: "\(prefix)_shadowOpacity")
        defaults.set(Float(appearance.shadowRadius), forKey: "\(prefix)_shadowRadius")
    }
}
