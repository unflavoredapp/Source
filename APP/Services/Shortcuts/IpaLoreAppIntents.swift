import AppIntents
import Foundation

/// Loopback Shortcuts action — run the VPN reconnect shortcut after a native install.
struct RestoreVPNAfterInstallIntent: AppIntent {
    static var title: LocalizedStringResource = "Restore VPN After Install"
    static var description = IntentDescription(
        "Runs your configured FairDump VPN reconnect shortcut (loopback handoff after native install)."
    )
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await MainActor.run {
            Task { await VPNReconnectCoordinator.shared.testShortcut() }
        }
        let name = UserDefaults.standard.string(forKey: VPNReconnectCoordinator.shortcutNameKey)
            ?? VPNReconnectCoordinator.defaultShortcutName
        return .result(dialog: IntentDialog("Handing off to shortcut “\(name)”…"))
    }
}

/// Opens Install Method so you can pair / start a cellular-friendly native install.
struct OpenNativeInstallSettingsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Native Install Settings"
    static var description = IntentDescription(
        "Opens FairDump Install Method for cellular-friendly native installs (no airplane mode required)."
    )
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationCenter.default.post(name: .ipaloreOpenInstallMethod, object: nil)
            TabRouter.shared.select(.settings)
        }
        return .result()
    }
}

extension Notification.Name {
    static let ipaloreOpenInstallMethod = Notification.Name("ipaloreOpenInstallMethod")
}

struct IpaLoreAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RestoreVPNAfterInstallIntent(),
            phrases: [
                "Restore VPN with \(.applicationName)",
                "Run VPN reconnect in \(.applicationName)",
            ],
            shortTitle: "Restore VPN",
            systemImageName: "lock.shield"
        )
        AppShortcut(
            intent: OpenNativeInstallSettingsIntent(),
            phrases: [
                "Open native install in \(.applicationName)",
                "Cellular install settings in \(.applicationName)",
            ],
            shortTitle: "Native Install",
            systemImageName: "iphone.and.arrow.forward"
        )
    }
}
