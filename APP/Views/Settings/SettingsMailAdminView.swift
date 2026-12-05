import SwiftUI

/// Operator + admin-token console: send mail to devices and review replies.
struct SettingsMailAdminView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @AppStorage("UnL.adminAPIToken.v1") private var adminToken = ""

    @State private var subject = ""
    @State private var bodyText = ""
    @State private var targetCodes = ""
    @State private var targetRoles = ""
    @State private var broadcast = true
    @State private var allowReply = true
    @State private var busy = false
    @State private var banner: String?
    @State private var errorText: String?
    @State private var messages: [UnLAPIClient.AdminMailMessage] = []

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                Text("mail_admin_blurb".localized)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)

                if adminToken.isEmpty {
                    Text("mail_admin_token_needed".localized)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.orange)
                } else {
                    composeCard
                    sentCard
                }

                if let banner {
                    Text(banner)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(accent)
                }
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, tabBottomClearance)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("mail_admin_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refresh() }
                } label: {
                    if busy {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(busy || adminToken.isEmpty)
            }
        }
        .task {
            await refresh()
        }
    }

    private var composeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("mail_admin_compose".localized.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(.secondary)

            TextField("mail_admin_subject".localized, text: $subject)
                .textInputAutocapitalization(.sentences)
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Divider() }

            TextField("mail_admin_body".localized, text: $bodyText, axis: .vertical)
                .lineLimit(4...10)
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Divider() }

            Toggle(isOn: $broadcast) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("mail_admin_broadcast".localized)
                        .font(.system(size: 15, weight: .medium))
                    Text("mail_admin_broadcast_hint".localized)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            if !broadcast {
                TextField("mail_admin_codes".localized, text: $targetCodes)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { Divider() }
                TextField("mail_admin_roles".localized, text: $targetRoles)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { Divider() }
            }

            Toggle(isOn: $allowReply) {
                Text("mail_admin_allow_reply".localized)
                    .font(.system(size: 15, weight: .medium))
            }
            .tint(accent)

            Button {
                Task { await send() }
            } label: {
                HStack {
                    Spacer()
                    if busy {
                        ProgressView().tint(.black)
                    } else {
                        Text("mail_admin_send".localized)
                            .font(.system(size: 15, weight: .semibold))
                    }
                    Spacer()
                }
                .foregroundStyle(.black)
                .padding(.vertical, 13)
                .background(Capsule().fill(accent))
            }
            .disabled(busy || subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .buttonStyle(.plain)
        }
    }

    private var sentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("mail_admin_sent".localized.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(.secondary)

            if messages.isEmpty {
                Text("mail_admin_sent_empty".localized)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(messages) { message in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(message.subject ?? "(no subject)")
                            .font(.system(size: 16, weight: .semibold))
                        Text(message.body ?? "")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                        HStack {
                            Text(audienceLabel(message))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(accent)
                            Spacer()
                            Text("mail_admin_reply_count".localized(arguments: [
                                "count": "\(message.replyCount ?? message.replies?.count ?? 0)"
                            ]))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        }
                        if let replies = message.replies, !replies.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(replies) { reply in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(reply.code ?? reply.from ?? "—")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(accent)
                                        Text(reply.body ?? "")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.primary.opacity(0.9))
                                    }
                                    .padding(.leading, 10)
                                    .overlay(alignment: .leading) {
                                        Rectangle()
                                            .fill(accent.opacity(0.5))
                                            .frame(width: 2)
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                    }
                }
            }
        }
    }

    private func audienceLabel(_ message: UnLAPIClient.AdminMailMessage) -> String {
        if let codes = message.codes, !codes.isEmpty {
            return codes.joined(separator: ", ")
        }
        if let roles = message.roles, !roles.isEmpty {
            return "roles: " + roles.joined(separator: ", ")
        }
        return "mail_admin_audience_all".localized
    }

    private func refresh() async {
        guard !adminToken.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let list = try await UnLAPIClient.adminListMail(token: adminToken)
            messages = list.messages ?? []
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func send() async {
        let sub = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sub.isEmpty, !body.isEmpty, !adminToken.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let codes: [String]
            let roles: [String]
            if broadcast {
                codes = []
                roles = []
            } else {
                codes = targetCodes
                    .split(whereSeparator: { ",;\n".contains($0) })
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
                    .filter { !$0.isEmpty }
                roles = targetRoles
                    .split(whereSeparator: { ",;\n".contains($0) })
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    .filter { !$0.isEmpty }
            }
            _ = try await UnLAPIClient.adminSendMail(
                token: adminToken,
                subject: sub,
                body: body,
                codes: codes,
                roles: roles,
                allowReply: allowReply
            )
            subject = ""
            bodyText = ""
            banner = "mail_admin_sent_ok".localized
            errorText = nil
            await refresh()
        } catch {
            errorText = error.localizedDescription
            banner = nil
        }
    }
}
