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
    @State private var showAdminCompose = false
    @State private var showRequest = false

    private var accent: Color { themeManager.accentColor }
    private var isOperator: Bool { fingerprint.privilege == .operatorRole }
    /// Administration + AS Staff (stackable flag) can respond as staff — not VIP/premium.
    private var isMailStaff: Bool {
        fingerprint.privilege == .operatorRole || fingerprint.isStaff
    }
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
            VStack(alignment: .leading, spacing: 20) {
                hero
                controls
                inbox
                if let err = mail.lastError, !err.isEmpty {
                    Text(err)
                        .font(contentLook.look.bodyFont(size: 12))
                        .foregroundStyle(.orange)
                }
                UnLCreditFooter(
                    accent: themeManager.accentColor,
                    titleColor: metaColor.opacity(0.85),
                    titleSize: 11,
                    subtitleSize: 9,
                    compact: true
                )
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
        .navigationDestinationCompat(isPresented: $showAdminCompose) {
            SettingsMailAdminView()
                .environmentObject(themeManager)
                .environmentObject(tabBarStyleManager)
        }
        .sheet(isPresented: $showRequest) {
            MailRequestSheet { showRequest = false }
                .environmentObject(themeManager)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showRequest = true
                } label: {
                    Image(systemName: "plus.message")
                }
                .accessibilityLabel("mail_request_title".localized)

                if isOperator {
                    Button {
                        showAdminCompose = true
                    } label: {
                        Image(systemName: "megaphone")
                    }
                    .accessibilityLabel("mail_admin_title".localized)
                }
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
            // Sync first so the inbox paints immediately. Permission prompts during
            // the NavigationLink push can freeze the UI on the main actor.
            await mail.sync(force: false)
            await Task.yield()
            await mail.requestNotificationPermission()
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.35)) { appear = true }
        }
        .sheet(item: $selected) { message in
            MailMessageSheet(message: message, isMailStaff: isMailStaff) { selected = nil }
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
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { mail.notificationsEnabled },
                set: { mail.setNotificationsEnabled($0) }
            )) {
                Text("mail_notifications".localized)
                    .font(contentLook.look.bodyFont(size: 15, weight: .medium))
                    .foregroundStyle(titleColor)
            }
            .tint(accent)

            if mail.unreadCount > 0 {
                Button {
                    Task { await mail.markAllRead() }
                } label: {
                    Text("mail_mark_all_read".localized)
                        .font(contentLook.look.bodyFont(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
        .padding(.bottom, 2)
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
                        .contextMenu {
                            if message.canReply {
                                Button {
                                    selected = message
                                } label: {
                                    Label("mail_row_reply".localized, systemImage: "arrowshape.turn.up.left")
                                }
                            }
                            Button(role: .destructive) {
                                Task {
                                    if selected?.id == message.id { selected = nil }
                                    _ = await mail.delete(message)
                                }
                            } label: {
                                Label("mail_delete".localized, systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                Task {
                                    if selected?.id == message.id { selected = nil }
                                    _ = await mail.delete(message)
                                }
                            } label: {
                                Label("mail_delete".localized, systemImage: "trash")
                            }
                        }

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
        let replyCount = message.replies?.count ?? 0
        return HStack(alignment: .top, spacing: 12) {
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
                HStack(spacing: 8) {
                    Text(message.subject)
                        .font(contentLook.look.bodyFont(size: 16, weight: message.read ? .medium : .semibold))
                        .foregroundStyle(titleColor)
                        .lineLimit(1)
                    if let kind = message.kind, kind != "custom" {
                        Text(message.kindLabel.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(0.14)))
                    }
                }
                Text(message.body)
                    .font(contentLook.look.bodyFont(size: 13))
                    .foregroundStyle(metaColor)
                    .lineLimit(2)
                if replyCount > 0 || message.canReply {
                    HStack(spacing: 6) {
                        Image(systemName: replyCount > 0 ? "arrowshape.turn.up.left.fill" : "bubble.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text(replyCount > 0
                              ? "mail_row_replied".localized(arguments: ["count": "\(replyCount)"])
                              : "mail_row_reply".localized)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(accent.opacity(0.9))
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .opacity(message.read ? 0.78 : 1)
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let displayDate: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func shortDate(_ raw: String) -> String {
        let date = isoFractional.date(from: raw) ?? isoBasic.date(from: raw)
        guard let date else { return raw }
        return displayDate.string(from: date)
    }
}

/// Conversation-style message reader with pinned reply composer.
struct MailMessageSheet: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var mail = AirMailStore.shared
    let message: AirMailStore.Message
    var isMailStaff: Bool = false
    var onDismiss: () -> Void

    @State private var reveal = false
    @State private var replyText = ""
    @State private var localReplies: [AirMailStore.Reply] = []
    @State private var replyError: String?
    @State private var justSent = false
    @State private var acceptingGroup = false
    @State private var acceptError: String?
    @FocusState private var replyFocused: Bool
    @Namespace private var threadNS

    private var accent: Color { themeManager.accentColor }
    private var liveMessage: AirMailStore.Message {
        mail.messages.first(where: { $0.id == message.id }) ?? message
    }
    private var threadReplies: [AirMailStore.Reply] {
        localReplies.isEmpty ? (liveMessage.replies ?? []) : localReplies
    }

    private var replyAsStaff: Bool {
        isMailStaff && (liveMessage.isRequest || liveMessage.from != InstallFingerprintStore.shared.code)
    }
    private var canAcceptGroup: Bool {
        isMailStaff && liveMessage.canAcceptGroup
    }
    private var canComposeReply: Bool {
        liveMessage.canReply || replyAsStaff
    }
    private var canSend: Bool {
        canComposeReply
            && !mail.isReplying
            && !replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        incomingBubble
                        if canAcceptGroup {
                            acceptGroupButton
                        } else if liveMessage.isGroupJoin, liveMessage.meta?.accepted == true {
                            Text("mail_accept_group_done".localized)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(accent.opacity(0.85))
                        }
                        if !threadReplies.isEmpty {
                            ForEach(threadReplies) { reply in
                                Group {
                                    if reply.isAdmin {
                                        adminBubble(reply)
                                    } else {
                                        outgoingBubble(reply)
                                    }
                                }
                                .id(reply.id)
                            }
                        }
                        if justSent {
                            Text("mail_reply_sent".localized)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                        Color.clear.frame(height: 8).id("thread-end")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                    .opacity(reveal ? 1 : 0)
                    .offset(y: reveal ? 0 : 10)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if canComposeReply {
                        replyDock
                    } else {
                        disabledDock
                    }
                }
                .onChangeCompat(of: threadReplies.count) { _ in
                    withAnimation(.easeOut(duration: 0.28)) {
                        proxy.scrollTo("thread-end", anchor: .bottom)
                    }
                }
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
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .destructive) {
                        Task {
                            let ok = await mail.delete(liveMessage)
                            if ok { onDismiss() }
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                    .accessibilityLabel("mail_delete".localized)
                }
                ToolbarItem(placement: .principal) {
                    Text("mail_conversation".localized)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onDismiss) {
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AirShareBrand.displayName.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(2)
                .foregroundStyle(accent)
            HStack(spacing: 8) {
                Text(liveMessage.subject)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                if let kind = liveMessage.kind, !kind.isEmpty {
                    Text(liveMessage.kindLabel.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(accent))
                }
            }
            if let created = liveMessage.createdAt {
                Text(SettingsMailView.shortDate(created))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.bottom, 4)
    }

    private var incomingBubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(accent.opacity(0.25))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: "airplane")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(accent)
                    )
                Text(liveMessage.from?.isEmpty == false ? liveMessage.from! : AirShareBrand.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
            }
            Text(liveMessage.body)
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.92))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let url = liveMessage.url {
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Text("popup_learn_more".localized)
                            .font(.system(size: 13, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(accent)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .matchedGeometryEffect(id: "incoming", in: threadNS)
    }

    private func adminBubble(_ reply: AirMailStore.Reply) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(accent.opacity(0.25))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: "airplane")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(accent)
                    )
                Text(reply.from?.isEmpty == false ? reply.from! : AirShareBrand.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
            }
            Text(reply.body)
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.92))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let created = reply.createdAt {
                Text(SettingsMailView.shortDate(created))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func outgoingBubble(_ reply: AirMailStore.Reply) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(reply.body)
                        .font(.system(size: 15))
                        .foregroundStyle(.black.opacity(0.92))
                        .multilineTextAlignment(.trailing)
                    if let created = reply.createdAt {
                        Text(SettingsMailView.shortDate(created))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.black.opacity(0.45))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(accent)
                )
            }
            Text("mail_you".localized)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.trailing, 4)
        }
    }

    private var replyDock: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
            VStack(alignment: .leading, spacing: 8) {
                Text(replyAsStaff
                     ? "mail_reply_as_staff".localized
                     : "mail_reply_to_airshare".localized)
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.4))

                HStack(alignment: .bottom, spacing: 10) {
                    TextField(
                        replyAsStaff
                            ? "mail_staff_reply_placeholder".localized
                            : "mail_reply_placeholder".localized,
                        text: $replyText,
                        axis: .vertical
                    )
                        .lineLimit(1...5)
                        .focused($replyFocused)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Color.white.opacity(0.1))
                        )

                    Button {
                        Task { await sendReply() }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(canSend ? accent : Color.white.opacity(0.12))
                                .frame(width: 42, height: 42)
                            if mail.isReplying {
                                ProgressView().tint(canSend ? .black : .white)
                            } else {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(canSend ? .black : .white.opacity(0.35))
                            }
                        }
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("mail_reply_send".localized)
                }

                if let replyError {
                    Text(replyError)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(Color.black.opacity(0.92))
        }
    }

    private var disabledDock: some View {
        Text("mail_replies_disabled".localized)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.black.opacity(0.9))
    }

    private var acceptGroupButton: some View {
        Button {
            Task { await acceptGroup() }
        } label: {
            HStack(spacing: 8) {
                if acceptingGroup || mail.isReplying {
                    ProgressView().tint(.black)
                }
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 13, weight: .bold))
                Text("mail_accept_group".localized)
                    .font(.system(size: 14, weight: .semibold))
                if let name = liveMessage.meta?.roleGroupName, !name.isEmpty {
                    Text("· \(name)")
                        .font(.system(size: 13, weight: .medium))
                        .opacity(0.8)
                }
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Capsule().fill(accent))
        }
        .disabled(acceptingGroup || mail.isReplying)
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private func acceptGroup() async {
        acceptingGroup = true
        defer { acceptingGroup = false }
        if await mail.acceptGroupJoin(message: liveMessage) {
            acceptError = nil
            localReplies = mail.messages.first(where: { $0.id == liveMessage.id })?.replies ?? localReplies
        } else {
            acceptError = mail.lastError ?? "mail_accept_group_failed".localized
            replyError = acceptError
        }
    }

    private func sendReply() async {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let reply = await mail.reply(to: liveMessage, body: text, asStaff: replyAsStaff) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                localReplies.append(reply)
                justSent = true
            }
            replyText = ""
            replyError = nil
            replyFocused = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation { justSent = false }
            }
        } else {
            replyError = mail.lastError ?? "mail_reply_failed".localized
        }
    }
}

/// User → AirShare support / role-group join request (never peer-to-peer).
struct MailRequestSheet: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var mail = AirMailStore.shared
    var onDismiss: () -> Void

    @State private var subject = ""
    @State private var bodyText = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var groups: [AirMailStore.RoleGroup] = []
    @State private var selectedGroupId: String = ""
    @FocusState private var focused: Field?

    private enum Field { case subject, body }
    private var accent: Color { themeManager.accentColor }
    private var selectedGroup: AirMailStore.RoleGroup? {
        groups.first(where: { $0.id == selectedGroupId })
    }
    private var canSend: Bool {
        !busy
            && !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(
                        selectedGroup == nil
                            ? "mail_request_blurb".localized
                            : "mail_request_group_blurb".localized
                    )
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.55))

                    if !groups.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("mail_request_group_label".localized)
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(.white.opacity(0.4))
                            Picker("", selection: $selectedGroupId) {
                                Text("mail_request_group_none".localized).tag("")
                                ForEach(groups) { group in
                                    Text(group.member == true
                                         ? "\(group.displayName) · joined"
                                         : group.displayName)
                                        .tag(group.member == true ? "" : group.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                            if let group = selectedGroup, let desc = group.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                        }
                    }

                    TextField("mail_request_subject_placeholder".localized, text: $subject)
                        .focused($focused, equals: .subject)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )

                    TextField("mail_request_body_placeholder".localized, text: $bodyText, axis: .vertical)
                        .lineLimit(5...12)
                        .focused($focused, equals: .body)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(.orange)
                    }

                    Button {
                        focused = nil
                        Task { await send() }
                    } label: {
                        HStack {
                            if busy { ProgressView().tint(.black) }
                            Text(
                                selectedGroup == nil
                                    ? "mail_request_send".localized
                                    : "mail_request_send_join".localized
                            )
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Capsule().fill(canSend ? accent : accent.opacity(0.35)))
                    }
                    .disabled(!canSend)
                    .buttonStyle(.plain)
                }
                .padding(20)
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
            .navigationTitle("mail_request_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel".localized, action: onDismiss)
                        .foregroundStyle(.white)
                }
            }
            .task {
                let items = await mail.fetchRoleGroups()
                groups = items.filter { $0.member != true }
                if let group = selectedGroup, subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    subject = "Join · \(group.displayName)"
                }
            }
            .onChangeCompat(of: selectedGroupId) { newId in
                guard let group = groups.first(where: { $0.id == newId }) else { return }
                let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("Join ·") {
                    subject = "Join · \(group.displayName)"
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func send() async {
        guard canSend else { return }
        busy = true
        defer { busy = false }
        let groupId = selectedGroupId.isEmpty ? nil : selectedGroupId
        if await mail.submitRequest(subject: subject, body: bodyText, groupId: groupId) != nil {
            onDismiss()
        } else {
            errorText = mail.lastError ?? "mail_request_failed".localized
        }
    }
}
