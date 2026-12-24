import Foundation
import UIKit
import UserNotifications

/// Handles admin-queued device actions delivered via heartbeat and the decrypt SSE wake channel.
@MainActor
final class DeviceActionService {
    static let shared = DeviceActionService()

    private var handling = Set<String>()

    private init() {}

    func handle(actions: [UnLAPIClient.DeviceAction]) async {
        guard !actions.isEmpty else { return }
        for action in actions {
            await handle(action)
        }
    }

    func pollPending() async {
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return }
        guard let items = await UnLAPIClient.fetchDeviceActions(code: code), !items.isEmpty else { return }
        await handle(actions: items)
    }

    private func handle(_ action: UnLAPIClient.DeviceAction) async {
        let id = action.id
        guard !id.isEmpty, !handling.contains(id) else { return }
        handling.insert(id)
        defer { handling.remove(id) }

        switch (action.type ?? "").lowercased() {
        case "force_update":
            await UpdateChecker.shared.check()
            notify(
                title: action.title ?? "Update check",
                body: action.body ?? "Checking for the latest FairDump build…"
            )
            // Surface Settings update UI when something is available.
            if case .available = UpdateChecker.shared.state {
                NotificationCenter.default.post(name: .deviceActionForceUpdate, object: nil)
            }

        case "popup":
            let title = (action.title?.isEmpty == false) ? (action.title ?? "FairDump") : "FairDump"
            let body = action.body ?? ""
            if !body.isEmpty {
                InAppPopupStore.shared.enqueueAdminPopup(
                    id: id,
                    title: title,
                    body: body,
                    url: action.url.flatMap { URL(string: $0) }
                )
            }
            // Also refresh remote feed in case admin wrote a targeted popup.
            await InAppPopupStore.shared.refreshRemote(force: true)

        case "retry_job":
            if !RemoteDecryptWorker.isEnabled {
                RemoteDecryptWorker.shared.setEnabled(true)
            }
            RemoteDecryptWorker.shared.start()
            await RemoteDecryptWorker.shared.tick()
            notify(
                title: action.title ?? "Decrypt retry",
                body: action.body ?? "Retrying the last failed website decrypt job…"
            )

        case "ping":
            RemoteDecryptWorker.shared.start()
            await RemoteDecryptWorker.shared.pingNow()
            notify(
                title: action.title ?? "FairDump ping",
                body: action.body ?? "fairdump.com asked this phone to check in."
            )

        case "wake":
            if !RemoteDecryptWorker.isEnabled {
                RemoteDecryptWorker.shared.setEnabled(true)
            }
            RemoteDecryptWorker.shared.start()
            await RemoteDecryptWorker.shared.tick()
            notify(
                title: action.title ?? "Worker wake",
                body: action.body ?? "fairdump.com asked this phone to pick up waiting jobs."
            )

        case "cancel_job":
            RemoteDecryptWorker.shared.requestCancel(jobId: action.jobId)
            notify(
                title: action.title ?? "Job cancelled",
                body: action.body ?? "fairdump.com cancelled the website decrypt job."
            )

        default:
            break
        }

        let code = InstallFingerprintStore.shared.code
        _ = await UnLAPIClient.ackDeviceAction(id: id, code: code)
    }

    private func notify(title: String, body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if #available(iOS 15.0, *) { content.interruptionLevel = .passive }
        let request = UNNotificationRequest(
            identifier: "app.device-action.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
}

extension Notification.Name {
    static let deviceActionForceUpdate = Notification.Name("APP.deviceAction.forceUpdate")
}
