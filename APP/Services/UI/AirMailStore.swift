import Foundation
import UserNotifications
import UIKit

/// In-app AirShare mail inbox + local notifications for new messages.
@MainActor
final class AirMailStore: ObservableObject {
    static let shared = AirMailStore()

    struct Reply: Codable, Identifiable, Equatable {
        var id: String
        var body: String
        var createdAt: String?
        var from: String?
        var mine: Bool?
    }

    struct Message: Codable, Identifiable, Equatable {
        var id: String
        var subject: String
        var body: String
        var from: String?
        var createdAt: String?
        var priority: Int?
        var url: URL?
        var allowReply: Bool?
        var kind: String?
        var templateId: String?
        var trigger: String?
        var read: Bool
        var readAt: String?
        var notified: Bool?
        var replies: [Reply]?

        var canReply: Bool { allowReply != false }

        var kindLabel: String {
            switch (kind || "").lowercased() {
            case "premium": return "Premium"
            case "role": return "Role"
            case "system": return "System"
            default: return "Mail"
            }
        }
    }

    struct Inbox: Codable {
        var messages: [Message]
        var unread: Int
    }

    @Published private(set) var messages: [Message] = []
    @Published private(set) var unreadCount = 0
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published private(set) var isReplying = false
    @Published var notificationsEnabled = true

    private static let notificationsKey = "AirShare.mail.notificationsEnabled.v1"
    private static let cachedKey = "AirShare.mail.cache.v1"
    private var syncing = false

    private init() {
        if UserDefaults.standard.object(forKey: Self.notificationsKey) != nil {
            notificationsEnabled = UserDefaults.standard.bool(forKey: Self.notificationsKey)
        }
        if let data = UserDefaults.standard.data(forKey: Self.cachedKey),
           let inbox = try? JSONDecoder().decode(Inbox.self, from: data) {
            messages = inbox.messages
            unreadCount = inbox.unread
        }
    }

    var hasUnread: Bool { unreadCount > 0 }

    func setNotificationsEnabled(_ on: Bool) {
        notificationsEnabled = on
        UserDefaults.standard.set(on, forKey: Self.notificationsKey)
        if on {
            Task { await requestNotificationPermission() }
        }
    }

    func requestNotificationPermission() async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await MainActor.run {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func sync(force: Bool = false) async {
        guard !syncing || force else { return }
        syncing = true
        isLoading = true
        defer {
            syncing = false
            isLoading = false
        }

        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else {
            lastError = "AS License not ready"
            return
        }

        do {
            var request = URLRequest(url: AirShareBrand.mailURL)
            request.timeoutInterval = 20
            request.cachePolicy = force ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("\(AirShareBrand.userAgentPrefix)/Mail", forHTTPHeaderField: "User-Agent")
            AirShareBrand.applyLicenseHeaders(to: &request, code: code)
            let vendor = InstallFingerprintStore.shared.log.vendorID
            if !vendor.isEmpty, vendor != "unknown" {
                request.setValue(vendor, forHTTPHeaderField: "X-AirShare-Vendor")
            }

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let inbox = try JSONDecoder().decode(Inbox.self, from: data)
            let previousIDs = Set(messages.map(\.id))
            messages = inbox.messages
            unreadCount = inbox.unread
            lastError = nil
            UserDefaults.standard.set(data, forKey: Self.cachedKey)
            await updateAppBadge()
            await notifyNewMessages(previousIDs: previousIDs, inbox: inbox)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func markRead(_ message: Message) async {
        guard !message.read else { return }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return }

        if let idx = messages.firstIndex(where: { $0.id == message.id }) {
            messages[idx].read = true
            messages[idx].readAt = ISO8601DateFormatter().string(from: Date())
            unreadCount = messages.filter { !$0.read }.count
            await updateAppBadge()
        }

        do {
            let url = AirShareBrand.mailURL
                .appendingPathComponent(message.id)
                .appendingPathComponent("read")
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            AirShareBrand.applyLicenseHeaders(to: &request, code: code)
            request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code])
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            if let encoded = try? JSONEncoder().encode(Inbox(messages: messages, unread: unreadCount)) {
                UserDefaults.standard.set(encoded, forKey: Self.cachedKey)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func markAllRead() async {
        let unread = messages.filter { !$0.read }
        for message in unread {
            await markRead(message)
        }
    }

    @discardableResult
    func reply(to message: Message, body: String) async -> Reply? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, message.canReply else { return nil }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else {
            lastError = "AS License not ready"
            return nil
        }
        isReplying = true
        defer { isReplying = false }

        do {
            let url = AirShareBrand.mailURL
                .appendingPathComponent(message.id)
                .appendingPathComponent("reply")
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            AirShareBrand.applyLicenseHeaders(to: &request, code: code)
            let vendor = InstallFingerprintStore.shared.log.vendorID
            if !vendor.isEmpty, vendor != "unknown" {
                request.setValue(vendor, forHTTPHeaderField: "X-AirShare-Vendor")
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "code": code,
                "body": text
            ])
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            struct ReplyEnvelope: Codable {
                var ok: Bool?
                var reply: Reply
            }
            let envelope = try JSONDecoder().decode(ReplyEnvelope.self, from: data)
            if let idx = messages.firstIndex(where: { $0.id == message.id }) {
                var replies = messages[idx].replies ?? []
                replies.append(envelope.reply)
                messages[idx].replies = replies
                if let encoded = try? JSONEncoder().encode(Inbox(messages: messages, unread: unreadCount)) {
                    UserDefaults.standard.set(encoded, forKey: Self.cachedKey)
                }
            }
            lastError = nil
            return envelope.reply
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func notifyNewMessages(previousIDs: Set<String>, inbox: Inbox) async {
        guard notificationsEnabled else { return }
        let fresh = inbox.messages.filter { msg in
            !msg.read && (msg.notified != true) && !previousIDs.contains(msg.id)
        }
        guard !fresh.isEmpty else {
            // Still notify unread that never got a local alert (reinstall / first sync).
            let unseen = inbox.messages.filter { !$0.read && ($0.notified != true) && previousIDs.isEmpty }
            for message in unseen.prefix(3) {
                await postLocalNotification(for: message)
                await markNotified(message.id)
            }
            return
        }
        for message in fresh.prefix(5) {
            await postLocalNotification(for: message)
            await markNotified(message.id)
        }
    }

    private func postLocalNotification(for message: Message) async {
        let content = UNMutableNotificationContent()
        content.title = message.from?.isEmpty == false ? message.from! : "AirShare Mail"
        content.subtitle = message.subject
        content.body = String(message.body.prefix(180))
        content.sound = .default
        content.badge = NSNumber(value: unreadCount)
        content.userInfo = ["airMailId": message.id]

        let request = UNNotificationRequest(
            identifier: "airmail-\(message.id)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    private func markNotified(_ id: String) async {
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return }
        if let idx = messages.firstIndex(where: { $0.id == id }) {
            messages[idx].notified = true
        }
        let url = AirShareBrand.mailURL
            .appendingPathComponent(id)
            .appendingPathComponent("notified")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["code": code])
        _ = try? await URLSession.shared.data(for: request)
    }

    private func updateAppBadge() async {
        let center = UNUserNotificationCenter.current()
        if #available(iOS 16.0, *) {
            try? await center.setBadgeCount(unreadCount)
        } else {
            await MainActor.run {
                UIApplication.shared.applicationIconBadgeNumber = unreadCount
            }
        }
    }
}
