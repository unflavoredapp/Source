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
        var admin: Bool?

        var isMine: Bool { mine == true }
        var isAdmin: Bool { admin == true }
    }

    struct MessageMeta: Codable, Equatable {
        var requester: String?
        var roleGroupId: String?
        var roleGroupName: String?
        var joinRequest: Bool?
        var accepted: Bool?
        var acceptedAt: String?
        var acceptedBy: String?
    }

    struct RoleGroup: Codable, Identifiable, Equatable {
        var id: String
        var name: String?
        var description: String?
        var features: [String: Bool]?
        var joinable: Bool?
        var member: Bool?

        var displayName: String {
            let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return n.isEmpty ? id : n
        }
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
        var meta: MessageMeta?
        var read: Bool
        var readAt: String?
        var notified: Bool?
        var replies: [Reply]?

        var canReply: Bool { allowReply != false }

        var kindLabel: String {
            switch (kind ?? "").lowercased() {
            case "premium": return "Premium"
            case "role": return "Role"
            case "system": return "System"
            case "request": return "Request"
            case "group_join": return "Group"
            case "beta": return "Beta"
            case "staff": return "Staff"
            case "staff_application": return "Staff"
            default: return "Mail"
            }
        }

        var isRequest: Bool {
            let k = (kind ?? "").lowercased()
            return k == "request" || k == "group_join"
        }

        var isGroupJoin: Bool { (kind ?? "").lowercased() == "group_join" }

        var canAcceptGroup: Bool {
            isGroupJoin && meta?.accepted != true && !(meta?.roleGroupId ?? "").isEmpty
        }

        enum CodingKeys: String, CodingKey {
            case id, subject, body, from, createdAt, priority, url
            case allowReply, kind, templateId, trigger, meta, read, readAt, notified, replies
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            subject = try c.decodeIfPresent(String.self, forKey: .subject) ?? ""
            body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
            from = try c.decodeIfPresent(String.self, forKey: .from)
            createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
            priority = try c.decodeIfPresent(Int.self, forKey: .priority)
            // Empty / invalid URL strings must not fail the whole inbox decode.
            if let raw = try c.decodeIfPresent(String.self, forKey: .url)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                url = URL(string: raw)
            } else {
                url = nil
            }
            allowReply = try c.decodeIfPresent(Bool.self, forKey: .allowReply)
            kind = try c.decodeIfPresent(String.self, forKey: .kind)
            templateId = try c.decodeIfPresent(String.self, forKey: .templateId)
            trigger = try c.decodeIfPresent(String.self, forKey: .trigger)
            meta = try c.decodeIfPresent(MessageMeta.self, forKey: .meta)
            read = try c.decodeIfPresent(Bool.self, forKey: .read) ?? false
            readAt = try c.decodeIfPresent(String.self, forKey: .readAt)
            notified = try c.decodeIfPresent(Bool.self, forKey: .notified)
            replies = try c.decodeIfPresent([Reply].self, forKey: .replies)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(subject, forKey: .subject)
            try c.encode(body, forKey: .body)
            try c.encodeIfPresent(from, forKey: .from)
            try c.encodeIfPresent(createdAt, forKey: .createdAt)
            try c.encodeIfPresent(priority, forKey: .priority)
            try c.encodeIfPresent(url?.absoluteString, forKey: .url)
            try c.encodeIfPresent(allowReply, forKey: .allowReply)
            try c.encodeIfPresent(kind, forKey: .kind)
            try c.encodeIfPresent(templateId, forKey: .templateId)
            try c.encodeIfPresent(trigger, forKey: .trigger)
            try c.encodeIfPresent(meta, forKey: .meta)
            try c.encode(read, forKey: .read)
            try c.encodeIfPresent(readAt, forKey: .readAt)
            try c.encodeIfPresent(notified, forKey: .notified)
            try c.encodeIfPresent(replies, forKey: .replies)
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

    /// Ask for alert permission only when still undetermined.
    /// Never call this from a push/navigation critical path without yielding first —
    /// awaiting the system prompt on the main actor during a transition freezes UI.
    func requestNotificationPermission() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            // Yield so navigation/push can finish before the system alert appears.
            await Task.yield()
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        case .authorized, .provisional, .ephemeral:
            break
        default:
            return
        }

        let refreshed = await center.notificationSettings()
        guard refreshed.authorizationStatus == .authorized
            || refreshed.authorizationStatus == .provisional
            || refreshed.authorizationStatus == .ephemeral
        else { return }

        UIApplication.shared.registerForRemoteNotifications()
    }

    func sync(force: Bool = false) async {
        guard !syncing || force else { return }
        syncing = true
        // Keep the inbox interactive on background refresh; show spinner for empty/forced pulls.
        let showSpinner = force || messages.isEmpty
        if showSpinner { isLoading = true }
        defer {
            syncing = false
            if showSpinner { isLoading = false }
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

            // Hop off the main actor for the network round-trip so a stalled
            // session can never pin the UI thread while Mail is opening.
            let (data, response) = try await Self.fetch(request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            // Older API builds lacked /v1/mail — treat as empty inbox, not NSURLError -1011.
            if http.statusCode == 404 {
                messages = []
                unreadCount = 0
                lastError = "mail_err_unavailable".localized
                await updateAppBadge()
                return
            }
            guard (200...299).contains(http.statusCode) else {
                throw MailAPIError.http(http.statusCode, Self.serverMessage(from: data))
            }
            let inbox = try JSONDecoder().decode(Inbox.self, from: data)
            let previousIDs = Set(messages.map(\.id))
            messages = inbox.messages
            unreadCount = inbox.unread
            lastError = nil
            UserDefaults.standard.set(data, forKey: Self.cachedKey)
            await updateAppBadge()
            await notifyNewMessages(previousIDs: previousIDs, inbox: inbox)
        } catch is CancellationError {
            // View disappeared mid-sync — keep cache, no error banner.
        } catch let error as MailAPIError {
            lastError = error.localizedDescription
        } catch let error as DecodingError {
            lastError = "mail_err_decode".localized
            #if DEBUG
            print("AirMail decode failed: \(error)")
            #endif
        } catch {
            lastError = Self.friendlyNetworkError(error)
        }
    }

    private enum MailAPIError: LocalizedError {
        case http(Int, String?)

        var errorDescription: String? {
            switch self {
            case .http(let code, let message):
                if let message, !message.isEmpty { return message }
                return "mail_err_http".localized(arguments: ["code": "\(code)"])
            }
        }
    }

    private static func serverMessage(from data: Data) -> String? {
        guard
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        for key in ["message", "error", "detail"] {
            if let value = obj[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    private static func friendlyNetworkError(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorBadServerResponse:
                return "mail_err_bad_response".localized
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return "mail_err_offline".localized
            case NSURLErrorTimedOut:
                return "mail_err_timeout".localized
            default:
                break
            }
        }
        return error.localizedDescription
    }

    nonisolated private static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await URLSession.shared.data(for: request)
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
            let (_, response) = try await Self.fetch(request)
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

    /// Soft-delete from this device inbox (server keeps the thread for admin/staff).
    @discardableResult
    func delete(_ message: Message) async -> Bool {
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else {
            lastError = "AS License not ready"
            return false
        }
        // Optimistic local remove so swipe/delete feels instant.
        messages.removeAll { $0.id == message.id }
        unreadCount = messages.filter { !$0.read }.count
        if let encoded = try? JSONEncoder().encode(Inbox(messages: messages, unread: unreadCount)) {
            UserDefaults.standard.set(encoded, forKey: Self.cachedKey)
        }
        await updateAppBadge()

        do {
            let url = AirShareBrand.mailURL.appendingPathComponent(message.id)
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            AirShareBrand.applyLicenseHeaders(to: &request, code: code)
            let vendor = InstallFingerprintStore.shared.log.vendorID
            if !vendor.isEmpty, vendor != "unknown" {
                request.setValue(vendor, forHTTPHeaderField: "X-AirShare-Vendor")
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code])
            let (_, response) = try await Self.fetch(request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            // Resync so a failed delete doesn't leave a permanently missing row.
            await sync(force: true)
            return false
        }
    }

    @discardableResult
    func submitRequest(subject: String, body: String, groupId: String? = nil) async -> Message? {
        let sub = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = groupId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sub.isEmpty, !text.isEmpty else { return nil }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else {
            lastError = "AS License not ready"
            return nil
        }
        isReplying = true
        defer { isReplying = false }
        do {
            let url = AirShareBrand.mailURL.appendingPathComponent("request")
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            AirShareBrand.applyLicenseHeaders(to: &request, code: code)
            var payload: [String: Any] = [
                "code": code,
                "subject": sub,
                "body": text
            ]
            if !group.isEmpty { payload["groupId"] = group }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await Self.fetch(request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            struct RequestEnvelope: Codable {
                var ok: Bool?
                var message: Message?
            }
            let envelope = try JSONDecoder().decode(RequestEnvelope.self, from: data)
            lastError = nil
            await sync(force: true)
            return envelope.message
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func fetchRoleGroups() async -> [RoleGroup] {
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return [] }
        do {
            let url = AirShareBrand.apiBaseURL.appendingPathComponent("v1/role-groups")
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            AirShareBrand.applyLicenseHeaders(to: &request, code: code)
            let (data, response) = try await Self.fetch(request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            struct Envelope: Codable {
                var items: [RoleGroup]?
            }
            return try JSONDecoder().decode(Envelope.self, from: data).items ?? []
        } catch {
            return []
        }
    }

    @discardableResult
    func acceptGroupJoin(message: Message, note: String? = nil) async -> Bool {
        guard message.canAcceptGroup else { return false }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else {
            lastError = "AS License not ready"
            return false
        }
        isReplying = true
        defer { isReplying = false }
        do {
            let url = AirShareBrand.mailURL
                .appendingPathComponent(message.id)
                .appendingPathComponent("accept-group")
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            AirShareBrand.applyLicenseHeaders(to: &request, code: code)
            var payload: [String: Any] = ["staffCode": code]
            if let staffUsername = staffReplyUsername(), !staffUsername.isEmpty {
                payload["staffUsername"] = staffUsername
            }
            if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                payload["body"] = note.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (_, response) = try await Self.fetch(request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            lastError = nil
            await sync(force: true)
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func reply(to message: Message, body: String, asStaff: Bool = false) async -> Reply? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, message.canReply || asStaff else { return nil }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else {
            lastError = "AS License not ready"
            return nil
        }
        isReplying = true
        defer { isReplying = false }

        do {
            let path = asStaff ? "staff-reply" : "reply"
            let url = AirShareBrand.mailURL
                .appendingPathComponent(message.id)
                .appendingPathComponent(path)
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
            var payload: [String: Any] = ["body": text]
            if asStaff {
                payload["staffCode"] = code
                if let staffUsername = staffReplyUsername(), !staffUsername.isEmpty {
                    payload["staffUsername"] = staffUsername
                }
                if message.isRequest, let requester = message.from, !requester.isEmpty {
                    payload["targetCode"] = requester
                }
            } else {
                payload["code"] = code
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await Self.fetch(request)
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

    private func staffReplyUsername() -> String? {
        let account = AppStore.this.selectedAccount
        let full = account?.fullName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !full.isEmpty { return full }
        let name = account?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        return nil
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
        _ = try? await Self.fetch(request)
    }

    private func updateAppBadge() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral
        else { return }

        if #available(iOS 16.0, *) {
            try? await center.setBadgeCount(unreadCount)
        } else {
            UIApplication.shared.applicationIconBadgeNumber = unreadCount
        }
    }
}
