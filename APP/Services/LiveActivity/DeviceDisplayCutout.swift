import UIKit

/// Front-camera cutout style — used to decide when the soft notch island applies.
enum DeviceDisplayCutout: Equatable {
    case none
    case notch
    case dynamicIsland

    static var current: DeviceDisplayCutout {
        let id = machineIdentifier
        if dynamicIslandModels.contains(id) { return .dynamicIsland }
        if notchModels.contains(id) { return .notch }
        // Fall back to safe-area heuristics for unknown future devices.
        let top = ScreenSafeArea.top
        if top >= 59 { return .dynamicIsland }
        if top >= 44 { return .notch }
        return .none
    }

    /// Soft in-app island targets notch phones (iPhone 13 / 14 non-Pro family).
    var prefersSoftIsland: Bool { self == .notch }

    private static var machineIdentifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }

    /// iPhone X → 14 / 14 Plus (notch, no hardware Dynamic Island).
    private static let notchModels: Set<String> = [
        "iPhone10,3", "iPhone10,6", // X
        "iPhone11,2", "iPhone11,4", "iPhone11,6", "iPhone11,8", // XS / XR
        "iPhone12,1", "iPhone12,3", "iPhone12,5", // 11 / 11 Pro
        "iPhone13,1", "iPhone13,2", "iPhone13,3", "iPhone13,4", // 12 mini / 12 / Pro
        "iPhone14,2", "iPhone14,3", "iPhone14,4", "iPhone14,5", // 13 Pro / Pro Max / mini / 13
        "iPhone14,7", "iPhone14,8", // 14 / 14 Plus
        "iPhone17,5", // 16e (notch)
    ]

    /// Hardware Dynamic Island models.
    private static let dynamicIslandModels: Set<String> = [
        "iPhone15,2", "iPhone15,3", // 14 Pro / Pro Max
        "iPhone15,4", "iPhone15,5", // 15 / 15 Plus
        "iPhone16,1", "iPhone16,2", // 15 Pro / Pro Max
        "iPhone17,1", "iPhone17,2", "iPhone17,3", "iPhone17,4", // 16 Pro / Pro Max / 16 / Plus
        "iPhone18,1", "iPhone18,2", "iPhone18,3", "iPhone18,4", // 17 Pro / Pro Max / 17 / Air
    ]
}
