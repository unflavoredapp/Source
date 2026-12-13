import SwiftUI

/// Admin-only Telegram store-bot (XIP) activity console.
struct SettingsXIPView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @AppStorage("UnL.adminAPIToken.v1") private var adminToken = ""

    @State private var stats: UnLAPIClient.XipStatsResponse?
    @State private var busy = false
    @State private var errorText: String?
    @State private var search = ""

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private var filteredChats: [UnLAPIClient.XipChat] {
        let rows = stats?.chats ?? []
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return rows }
        return rows.filter { chat in
            let hay = [
                chat.displayName,
                chat.username,
                chat.firstName,
                chat.lastName,
                chat.chatId.map(String.init),
                chat.lastText
            ].compactMap { $0?.lowercased() }.joined(separator: " ")
            return hay.contains(q)
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if adminToken.isEmpty {
                    tokenNeeded
                } else {
                    if let errorText, !errorText.isEmpty {
                        Text(errorText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.red)
                    }
                    botCard
                    totalsRow
                    chatsCard
                    logsCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, tabBottomClearance)
        }
        .background(Color.clear)
        .navigationTitle("XIP")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reload() }
                } label: {
                    if busy {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(busy || adminToken.isEmpty)
            }
        }
        .task { await reload() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Telegram store bot")
                .font(.system(size: 22, weight: .bold))
            Text("Live activity, account ids, usernames, and usage counts. Admins only.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private var tokenNeeded: some View {
        Text("Paste your admin API token in Settings › Admin first.")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private var botCard: some View {
        let bot = stats?.bot
        let active = bot?.active == true
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(active ? Color.green : Color.orange)
                    .frame(width: 10, height: 10)
                Text(active ? "Active" : "Idle / offline")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                if let username = bot?.username, !username.isEmpty {
                    Text("@\(username)")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent)
                }
            }
            if let id = bot?.id {
                labeled("Bot id", "\(id)")
            }
            if let first = bot?.firstName, !first.isEmpty {
                labeled("Name", first)
            }
            if let started = bot?.startedAt, !started.isEmpty {
                labeled("Started", started)
            }
            if let poll = bot?.lastPollAt, !poll.isEmpty {
                labeled("Last poll", poll)
            }
            if let activity = bot?.lastActivityAt, !activity.isEmpty {
                labeled("Last activity", activity)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private var totalsRow: some View {
        let totals = stats?.totals
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            metric("Users", totals?.users ?? 0)
            metric("Messages", totals?.messages ?? 0)
            metric("Downloads", totals?.downloads ?? 0)
            metric("Success", totals?.successes ?? 0)
            metric("Failed", totals?.failures ?? 0)
            metric("Chats", stats?.chats?.count ?? 0)
        }
    }

    private var chatsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Users")
                .font(.system(size: 16, weight: .bold))
            TextField("Search username / chat id", text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            if filteredChats.isEmpty {
                Text("No Telegram users recorded yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredChats) { chat in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(chat.displayName)
                                .font(.system(size: 15, weight: .semibold))
                            Spacer()
                            Text("\(chat.uses ?? 0)×")
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundStyle(accent)
                        }
                        if let chatId = chat.chatId {
                            Text("id \(chatId)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Text("Downloads \(chat.downloads ?? 0) · ok \(chat.successes ?? 0) · fail \(chat.failures ?? 0)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        if let last = chat.lastText, !last.isEmpty {
                            Text(last)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private var logsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Logs")
                .font(.system(size: 16, weight: .bold))
            let events = stats?.events ?? []
            if events.isEmpty {
                Text("No bot events yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(events.prefix(80)) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text((event.kind ?? "event").uppercased())
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(accent)
                            Spacer()
                            Text(event.at ?? "")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        let who: String = {
                            if let username = event.username, !username.isEmpty {
                                return "@\(username)"
                            }
                            if let chatId = event.chatId {
                                return "chat \(chatId)"
                            }
                            return "—"
                        }()
                        Text(who)
                            .font(.system(size: 12, weight: .semibold))
                        if let adam = event.adam, !adam.isEmpty {
                            Text("adam \(adam)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        if let text = event.text, !text.isEmpty {
                            Text(text)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.system(size: 22, weight: .bold, design: .rounded))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .multilineTextAlignment(.trailing)
        }
    }

    @MainActor
    private func reload() async {
        guard !adminToken.isEmpty else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            stats = try await UnLAPIClient.adminXipStats(token: adminToken)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
