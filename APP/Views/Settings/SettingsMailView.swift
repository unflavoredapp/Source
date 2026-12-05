import SwiftUI

/// Settings › Mail — AirShare canvas inbox (no grey list cards).
struct SettingsMailView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var mail = AirMailStore.shared
    @ObservedObject private var contentLook = ContentLookStore.shared
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared
    @State private var selected: AirMailStore.Message?
    @State private var appear = false

    private var accent: Color { themeManager.accentColor }
    private var isOperator: Bool { fingerprint.privilege == .operatorRole }
    private var titleColor: Color { contentLook.look.titleColor(accent: accent, fallback: .primary) }
    private var metaColor: Color { contentLook.look.metadataColor(accent: accent) }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                hero
                if isOperator {
                    NavigationLink {
                        SettingsMailAdminView()
                            .environmentObject(themeManager)
                            .environmentObject(tabBarStyleManager)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "paperplane.fill")
                                .foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("mail_admin_title".localized)
                                    .font(contentLook.look.bodyFont(size: 15, weight: .semibold))
                                    .foregroundStyle(titleColor)
                                Text("mail_admin_entry_hint".localized)
                                    .font(contentLook.look.bodyFont(size: 12))
                                    .foregroundStyle(metaColor)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(metaColor)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
                controls
                inbox
                if let err = mail.lastError, !err.isEmpty {
                    Text(err)
                        .font(contentLook.look.bodyFont(size: 12))
                        .foregroundStyle(.orange)
                }
                Text(AirShareBrand.creditLine)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(metaColor.opacity(0.7))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, tabBottomClearance)
            .opacity(appear ? 1 : 0)
            .offset(y: appear ? 0 : 10)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("mail_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await mail.sync(force: true) }
                } label: {
                    if mail.isLoading {
                        ProgressView().tint(accent)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(mail.isLoading)
                .accessibilityLabel("mail_refresh".localized)
            }
        }
        .refreshable { await mail.sync(force: true) }
        .task {
            await mail.requestNotificationPermission()
            await mail.sync(force: false)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.35)) { appear = true }
        }
        .sheet(item: $selected) { message in
            MailMessageSheet(message: message) { selected = nil }
                .environmentObject(themeManager)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(accent.opacity(0.16))
                        .frame(width: 52, height: 52)
                    Image(systemName: "envelope.open.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(accent)
                        .pulseSymbolEffect(isActive: mail.unreadCount > 0)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(AirShareBrand.displayName)
                        .font(contentLook.look.bodyFont(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                        .textCase(.uppercase)
                        .tracking(1.1)
                    Text("mail_title".localized)
                        .font(contentLook.look.titleFont(size: 28))
                        .foregroundStyle(titleColor)
                }

                Spacer(minLength: 8)

                if mail.unreadCount > 0 {
                    Text("\(mail.unreadCount)")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(accent))
                        .accessibilityLabel("mail_unread_count".localized(arguments: ["count": "\(mail.unreadCount)"]))
                }
            }

            Text("mail_hero_blurb".localized)
                .font(contentLook.look.bodyFont(size: 14))
                .foregroundStyle(metaColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(
                get: { mail.notificationsEnabled },
                set: { mail.setNotificationsEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("mail_notifications".localized)
                        .font(contentLook.look.bodyFont(size: 15, weight: .medium))
                        .foregroundStyle(titleColor)
                    Text("mail_notifications_hint".localized)
                        .font(contentLook.look.bodyFont(size: 12))
                        .foregroundStyle(metaColor)
                }
            }
            .tint(accent)

            if mail.unreadCount > 0 {
                Button {
                    Task { await mail.markAllRead() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "envelope.open")
                        Text("mail_mark_all_read".localized)
                            .font(contentLook.look.bodyFont(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }

            Text("mail_inbox_footer".localized)
                .font(contentLook.look.bodyFont(size: 11))
                .foregroundStyle(metaColor.opacity(0.85))
        }
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
        .padding(.bottom, 4)
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("mail_inbox".localized.uppercased())
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(metaColor)
                .tracking(1.2)

            if mail.isLoading && mail.messages.isEmpty {
                HStack(spacing: 12) {
                    ProgressView().tint(accent)
                    Text("mail_loading".localized)
                        .font(contentLook.look.bodyFont(size: 14))
                        .foregroundStyle(metaColor)
                }
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            } else if mail.messages.isEmpty {
                emptyState
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(mail.messages.enumerated()), id: \.element.id) { index, message in
                        Button {
                            selected = message
                            Task { await mail.markRead(message) }
                        } label: {
                            messageRow(message)
                        }
                        .buttonStyle(.plain)

                        if index < mail.messages.count - 1 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 1)
                                .padding(.leading, 18)
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(accent.opacity(0.7))
            Text("mail_empty".localized)
                .font(contentLook.look.bodyFont(size: 15, weight: .medium))
                .foregroundStyle(titleColor)
            Text("mail_empty_hint".localized)
                .font(contentLook.look.bodyFont(size: 13))
                .foregroundStyle(metaColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 20)
    }

    private func messageRow(_ message: AirMailStore.Message) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(message.read ? Color.clear : accent)
                .frame(width: 3, height: 46)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(message.from?.isEmpty == false ? message.from! : AirShareBrand.displayName)
                        .font(contentLook.look.bodyFont(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                    Spacer(minLength: 8)
                    if let created = message.createdAt {
                        Text(Self.shortDate(created))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(metaColor)
                    }
                }
                Text(message.subject)
                    .font(contentLook.look.bodyFont(size: 16, weight: message.read ? .medium : .semibold))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                Text(message.body)
                    .font(contentLook.look.bodyFont(size: 13))
                    .foregroundStyle(metaColor)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .opacity(message.read ? 0.78 : 1)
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

/// Branded message reader — deep canvas chrome matching in-app popups.
struct MailMessageSheet: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var mail = AirMailStore.shared
    let message: AirMailStore.Message
    var onDismiss: () -> Void

    @State private var reveal = false
    @State private var replyText = ""
    @State private var localReplies: [AirMailStore.Reply] = []
    @State private var replyError: String?
    @FocusState private var replyFocused: Bool

    private var accent: Color { themeManager.accentColor }
    private var liveMessage: AirMailStore.Message {
        mail.messages.first(where: { $0.id == message.id }) ?? message
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(AirShareBrand.displayName.uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .tracking(2)
                        .foregroundStyle(accent)

                    Text(liveMessage.subject)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Text(liveMessage.from?.isEmpty == false ? liveMessage.from! : AirShareBrand.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                        if let created = liveMessage.createdAt {
                            Text("·")
                                .foregroundStyle(.white.opacity(0.35))
                            Text(SettingsMailView.shortDatePublic(created))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }

                    Rectangle()
                        .fill(accent.opacity(0.35))
                        .frame(height: 1)

                    Text(liveMessage.body)
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let url = liveMessage.url {
                        Link(destination: url) {
                            HStack(spacing: 8) {
                                Text("popup_learn_more".localized)
                                    .font(.system(size: 15, weight: .semibold))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 13, weight: .bold))
                            }
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Capsule().fill(accent))
                        }
                        .padding(.top, 6)
                    }

                    repliesBlock

                    if liveMessage.canReply {
                        replyComposer
                    } else {
                        Text("mail_replies_disabled".localized)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                    }

                    Text(AirShareBrand.creditLine)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                        .padding(.top, 12)
                }
                .padding(22)
                .padding(.bottom, 16)
                .opacity(reveal ? 1 : 0)
                .offset(y: reveal ? 0 : 12)
            }
            .background {
                LinearGradient(
                    colors: [
                        Color(red: 0.04, green: 0.07, blue: 0.14),
                        Color.black
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onDismiss()
                    } label: {
                        Text("done".localized)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            localReplies = liveMessage.replies ?? []
            withAnimation(.easeOut(duration: 0.32)) { reveal = true }
        }
    }

    private var repliesBlock: some View {
        let replies = localReplies.isEmpty ? (liveMessage.replies ?? []) : localReplies
        return Group {
            if !replies.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("mail_your_replies".localized.uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.45))
                    ForEach(replies) { reply in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(reply.from ?? "You")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(accent)
                                Spacer()
                                if let created = reply.createdAt {
                                    Text(SettingsMailView.shortDatePublic(created))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.white.opacity(0.4))
                                }
                            }
                            Text(reply.body)
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(0.88))
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )
                    }
                }
            }
        }
    }

    private var replyComposer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("mail_reply_title".localized.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.45))

            TextField("mail_reply_placeholder".localized, text: $replyText, axis: .vertical)
                .lineLimit(3...6)
                .focused($replyFocused)
                .padding(12)
                .foregroundStyle(.white)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )

            if let replyError {
                Text(replyError)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }

            Button {
                Task { await sendReply() }
            } label: {
                HStack(spacing: 8) {
                    if mail.isReplying {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "arrowshape.turn.up.left.fill")
                        Text("mail_reply_send".localized)
                            .font(.system(size: 15, weight: .semibold))
                    }
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Capsule().fill(accent))
            }
            .disabled(mail.isReplying || replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .buttonStyle(.plain)

            Text("mail_reply_hint".localized)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(.top, 4)
    }

    private func sendReply() async {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let reply = await mail.reply(to: liveMessage, body: text) {
            localReplies.append(reply)
            replyText = ""
            replyError = nil
            replyFocused = false
        } else {
            replyError = mail.lastError ?? "mail_reply_failed".localized
        }
    }
}

private extension SettingsMailView {
    static func shortDatePublic(_ raw: String) -> String {
        shortDate(raw)
    }
}
