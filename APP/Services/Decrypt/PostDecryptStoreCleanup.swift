import Foundation
import UIKit

/// After a successful decrypt, remove the App Store / on-device copy of the same
/// bundle so a signed IPA (with injections, entitlements, etc.) can install on
/// the Home Screen without colliding with the store build.
@MainActor
enum PostDecryptStoreCleanup {
    /// Best-effort uninstall. Never throws — decrypt already succeeded.
    /// - Parameter force: When true (AppStoreCTL just installed the store app), always attempt removal.
    ///   When false (FairPlay IPA decrypt), only remove if LaunchServices reports the app installed.
    static func removeStoreApp(
        bundleID: String,
        displayName: String,
        via: String,
        force: Bool = false,
        log: DecryptLog? = nil
    ) async {
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bid.isEmpty else { return }
        guard bid != Bundle.main.bundleIdentifier else {
            log?.append("▸ REMOVE SKIP  refusing to uninstall UNlicense", level: .warning)
            return
        }

        if !force && !isInstalled(bid) {
            return
        }

        log?.append("▸ REMOVE STORE  \(bid)", level: .phase)

        if uninstallViaLaunchServices(bid) {
            log?.append("▸ REMOVED  \(bid) (LaunchServices)", level: .success)
            recordActivity(name: displayName, bundleID: bid, via: via, method: "LaunchServices", success: true)
            NotificationCenter.default.post(name: NSNotification.Name("DecryptedFilesChanged"), object: nil)
            return
        }

        do {
            let manager = DeviceInstallationManager.shared
            try await manager.uninstall(bundleIdentifier: bid, mode: manager.mode)
            log?.append("▸ REMOVED  \(bid) (device)", level: .success)
            recordActivity(name: displayName, bundleID: bid, via: via, method: "device", success: true)
            NotificationCenter.default.post(name: NSNotification.Name("DecryptedFilesChanged"), object: nil)
        } catch {
            let detail = error.localizedDescription
            log?.append("▸ REMOVE SKIP  \(detail)", level: .warning)
            recordActivity(
                name: displayName,
                bundleID: bid,
                via: via,
                method: "skipped",
                success: false,
                detail: detail
            )
        }
    }

    private static func isInstalled(_ bundleID: String) -> Bool {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type else {
            return false
        }
        let defaultSel = NSSelectorFromString("defaultWorkspace")
        guard workspaceClass.responds(to: defaultSel),
              let workspace = workspaceClass.perform(defaultSel)?.takeUnretainedValue() as? NSObject else {
            return false
        }
        let sel = NSSelectorFromString("applicationIsInstalled:")
        guard workspace.responds(to: sel),
              let result = workspace.perform(sel, with: bundleID) else {
            return false
        }
        if let flag = result.takeUnretainedValue() as? Bool { return flag }
        if let num = result.takeUnretainedValue() as? NSNumber { return num.boolValue }
        return false
    }

    /// `LSApplicationWorkspace uninstallApplication:withOptions:` — works on
    /// jailbreak / elevated installs without needing the VPN pairing tunnel.
    private static func uninstallViaLaunchServices(_ bundleID: String) -> Bool {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type else {
            return false
        }
        let defaultSel = NSSelectorFromString("defaultWorkspace")
        guard workspaceClass.responds(to: defaultSel),
              let workspace = workspaceClass.perform(defaultSel)?.takeUnretainedValue() as? NSObject else {
            return false
        }

        let uninstallSel = NSSelectorFromString("uninstallApplication:withOptions:")
        guard workspace.responds(to: uninstallSel) else { return false }

        // perform:with:with: is unreliable for BOOL returns — invoke, then confirm via isInstalled.
        _ = workspace.perform(uninstallSel, with: bundleID, with: nil)
        if canQueryInstalled(workspace) {
            return !isInstalled(bundleID)
        }
        // Couldn't re-query; selector existed and we called it.
        return true
    }

    private static func canQueryInstalled(_ workspace: NSObject) -> Bool {
        workspace.responds(to: NSSelectorFromString("applicationIsInstalled:"))
    }

    private static func recordActivity(
        name: String,
        bundleID: String,
        via: String,
        method: String,
        success: Bool,
        detail: String = ""
    ) {
        ActivityLogStore.shared.installEvent(
            name: name,
            bundleID: bundleID,
            version: nil,
            method: method,
            phase: success ? "Removed store app" : "Store remove skipped",
            level: success ? .success : .warning,
            detail: detail.isEmpty
                ? (success
                   ? "Cleared Home Screen copy after \(via) decrypt so signed IPA can install"
                   : "Could not remove store copy after \(via) decrypt")
                : detail,
            extra: [
                "reason": "post_decrypt_cleanup",
                "decrypt_via": via,
                "success": success ? "true" : "false"
            ]
        )
    }
}
