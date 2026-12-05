import SwiftUI

/// Settings › Mail — in-app inbox with unread badges and notification toggle.
struct SettingsMailView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var mail = AirMailStore.shared
    @State private var selected: AirMailStore.Message?

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(
                    get: { mail.notificationsEnabled },
                    set: { mail.setNotificationsEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("mail_notifications".localized)
                        Text("mail_notifications_hint".localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(accent)

                if mail.unreadCount > 0 {
                    Button {
                        Task { await mail.markAllRead() }
                    } label: {
                        Label("mail_mark_all_read".localized, systemImage: "envelope.open")
                    }
                }
            } footer: {
                Text("mail_inbox_footer".localized)
                    .font(.caption)
            }

            Section {
                if mail.isLoading && mail.messages.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView().tint(accent)
                        Text("mail_loading".localized).foregroundStyle(.secondary)
                    }
                } else if mail.messages.isEmpty {
                    Text("mail_empty".localized)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(mail.messages) { message in
                        Button {
                            selected = message
                            Task { await mail.markRead(message) }
                        } label: {
                            messageRow(message)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                HStack {
                    Text("mail_inbox".localized)
                    if mail.unreadCount > 0 {
                        Text("\(mail.unreadCount)")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent))
                            .foregroundStyle(.white)
                    }
                }
            }

            if let err = mail.lastError, !err.isEmpty {
                Section {
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("mail_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await mail.sync(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(mail.isLoading)
            }
        }
        .refreshable { await mail.sync(force: true) }
        .task {
            await mail.requestNotificationPermission()
            await mail.sync(force: false)
        }
        .sheet(item: $selected) { message in
            mailDetail(message)
                .environmentObject(themeManager)
        }
    }

    private func messageRow(_ message: AirMailStore.Message) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(message.read ? Color.clear : accent)
                .frame(width: 9, height: 9)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(message.from?.isEmpty == false ? message.from! : "AirShare")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                    Spacer()
                    if let created = message.createdAt {
                        Text(Self.shortDate(created))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(message.subject)
                    .font(.system(size: 15, weight: message.read ? .medium : .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(message.body)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func mailDetail(_ message: AirMailStore.Message) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(message.subject)
                        .font(.system(size: 22, weight: .bold))
                    HStack {
                        Text(message.from ?? "AirShare")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                        Spacer()
                        if let created = message.createdAt {
                            Text(Self.shortDate(created))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    Text(message.body)
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let url = message.url {
                        Link(destination: url) {
                            Label("popup_learn_more".localized, systemImage: "arrow.up.right.square")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .tint(accent)
                    }
                }
                .padding(20)
            }
            .background {
                ContentCanvasBackground()
                    .environmentObject(themeManager)
            }
            .navigationTitle("mail_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("done".localized) { selected = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private static func shortDate(_ raw: String) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = iso.date(from: raw) ?? {
            iso.formatOptions = [.withInternetDateTime]
            return iso.date(from: raw)
        }()
        guard let date else { return raw }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
