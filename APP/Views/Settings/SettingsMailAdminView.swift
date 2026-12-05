import SwiftUI

/// Operator + admin-token console: send mail to devices and review replies.
struct SettingsMailAdminView: View {
    enum Audience: String, CaseIterable, Identifiable {
        case everyone, codes, roles
        var id: String { rawValue }
    }

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var contentLook = ContentLookStore.shared
    @AppStorage("UnL.adminAPIToken.v1") private var adminToken = ""

    @State private var subject = ""
    @State private var bodyText = ""
    @State private var targetCodes = ""
    @State private var targetRoles = ""
    @State private var audience: Audience = .everyone
    @State private var allowReply = true
    @State private var withPopup = true
    @State private var busy = false
    @State private var sending = false
    @State private var banner: String?
    @State private var errorText: String?
    @State private var messages: [UnLAPIClient.AdminMailMessage] = []
    @State private var expandedID: String?
    @State private var showPreview = false
    @State private var selectedTemplate: String?
    @FocusState private var focusedField: Field?

    private enum Field { case subject, body, codes, roles }

    private var accent: Color { themeManager.accentColor }
    private var titleColor: Color { contentLook.look.titleColor(accent: accent, fallback: .primary) }
    private var metaColor: Color { contentLook.look.metadataColor(accent: accent) }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private var canSend: Bool {
        !sending
            && !adminToken.isEmpty
            && !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (audience == .everyone
                || (audience == .codes && !parsedCodes.isEmpty)
                || (audience == .roles && !parsedRoles.isEmpty))
    }

    private var parsedCodes: [String] {
        targetCodes
            .split(whereSeparator: { ",;\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }
    }

    private var parsedRoles: [String] {
        targetRoles
            .split(whereSeparator: { ",;\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    private var replyTotal: Int {
        messages.reduce(0) { $0 + ($1.replyCount ?? $1.replies?.count ?? 0) }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                hero
                if adminToken.isEmpty {
                    tokenNeeded
                } else {
                    compose
                    if showPreview { preview }
                    threads
                }
                if let banner {
                    Text(banner)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                }
                Text(AirShareBrand.creditLine)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(metaColor.opacity(0.7))
                    .frame(maxWidth: .infinity)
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
        .scrollDismissesKeyboard(.interactively)
        .task { await refresh() }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(accent.opacity(0.16))
                        .frame(width: 48, height: 48)
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("mail_admin_hero".localized)
                        .font(contentLook.look.titleFont(size: 24))
                        .foregroundStyle(titleColor)
                    Text("mail_admin_blurb".localized)
                        .font(contentLook.look.bodyFont(size: 13))
                        .foregroundStyle(metaColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !messages.isEmpty {
                HStack(spacing: 16) {
                    metric(value: "\(messages.count)", label: "mail_admin_metric_sent".localized)
                    metric(value: "\(replyTotal)", label: "mail_admin_metric_replies".localized)
                }
            }
        }
    }

    private func metric(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(titleColor)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(metaColor)
        }
    }

    private var tokenNeeded: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("mail_admin_token_needed".localized)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.orange)
            Text("mail_admin_token_path".localized)
                .font(.system(size: 12))
                .foregroundStyle(metaColor)
        }
        .padding(.vertical, 8)
    }

    private var compose: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("mail_admin_compose".localized.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(metaColor)

            audiencePicker

            fieldLabel("mail_admin_subject".localized)
            TextField("mail_admin_subject_placeholder".localized, text: $subject)
                .focused($focusedField, equals: .subject)
                .textInputAutocapitalization(.sentences)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(fieldChrome)

            fieldLabel("mail_admin_body".localized)
            TextField("mail_admin_body_placeholder".localized, text: $bodyText, axis: .vertical)
                .lineLimit(5...12)
                .focused($focusedField, equals: .body)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(fieldChrome)

            if audience == .codes {
                fieldLabel("mail_admin_codes".localized)
                TextField("mail_admin_codes_placeholder".localized, text: $targetCodes, axis: .vertical)
                    .lineLimit(2...4)
                    .focused($focusedField, equals: .codes)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(fieldChrome)
            }

            if audience == .roles {
                fieldLabel("mail_admin_roles".localized)
                TextField("mail_admin_roles_placeholder".localized, text: $targetRoles)
                    .focused($focusedField, equals: .roles)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(fieldChrome)
            }

            Toggle(isOn: $allowReply) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("mail_admin_allow_reply".localized)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(titleColor)
                    Text("mail_admin_allow_reply_hint".localized)
                        .font(.system(size: 12))
                        .foregroundStyle(metaColor)
                }
            }
            .tint(accent)

            Toggle(isOn: $withPopup) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("mail_admin_with_popup".localized)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(titleColor)
                    Text("mail_admin_with_popup_hint".localized)
                        .font(.system(size: 12))
                        .foregroundStyle(metaColor)
                }
            }
            .tint(accent)

            templateChips

            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showPreview.toggle() }
                } label: {
                    Text(showPreview ? "mail_admin_hide_preview".localized : "mail_admin_preview".localized)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            Capsule().strokeBorder(accent.opacity(0.5), lineWidth: 1.5)
                        )
                }
                .buttonStyle(.plain)

                Button {
                    focusedField = nil
                    Task { await send() }
                } label: {
                    HStack(spacing: 8) {
                        if sending {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "paperplane.fill")
                            Text("mail_admin_send".localized)
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(canSend ? accent : accent.opacity(0.35)))
                }
                .disabled(!canSend)
                .buttonStyle(.plain)
            }
        }
    }

    private var templateChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("mail_admin_templates".localized.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(metaColor)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["premium_granted", "role_changed", "welcome"], id: \.self) { id in
                        Button {
                            applyTemplate(id)
                        } label: {
                            Text(templateLabel(id))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(selectedTemplate == id ? .black : titleColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule().fill(selectedTemplate == id ? accent : Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func templateLabel(_ id: String) -> String {
        switch id {
        case "premium_granted": return "mail_template_premium".localized
        case "role_changed": return "mail_template_role".localized
        case "welcome": return "mail_template_welcome".localized
        default: return id
        }
    }

    private func applyTemplate(_ id: String) {
        selectedTemplate = id
        switch id {
        case "premium_granted":
            subject = "Premium unlocked"
            bodyText = "Premium is live on this device. Certificates and premium features are unlocked."
        case "role_changed":
            subject = "Role updated"
            bodyText = "Your AirShare role on this device was updated. Reply here if you need anything."
        case "welcome":
            subject = "Welcome to AirShare"
            bodyText = "Thanks for installing AirShare. Mail from us lands here — roles, premium, certs, and heads-ups."
        default:
            break
        }
        showPreview = true
    }

    private var audiencePicker: some View {
        HStack(spacing: 0) {
            ForEach(Audience.allCases) { option in
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { audience = option }
                } label: {
                    Text(audienceTitle(option))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(audience == option ? .black : titleColor.opacity(0.7))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            Capsule().fill(audience == option ? accent : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule().fill(Color.primary.opacity(0.06))
        )
    }

    private func audienceTitle(_ option: Audience) -> String {
        switch option {
        case .everyone: return "mail_admin_audience_all".localized
        case .codes: return "mail_admin_audience_codes".localized
        case .roles: return "mail_admin_audience_roles".localized
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("mail_admin_preview".localized.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(metaColor)
            VStack(alignment: .leading, spacing: 8) {
                Text(subject.isEmpty ? "mail_admin_subject_placeholder".localized : subject)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                Text(AirShareBrand.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text(bodyText.isEmpty ? "mail_admin_body_placeholder".localized : bodyText)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.85))
                Text(previewAudience)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 0.06, green: 0.09, blue: 0.16))
            )
        }
    }

    private var previewAudience: String {
        switch audience {
        case .everyone: return "mail_admin_audience_all".localized
        case .codes: return parsedCodes.isEmpty ? "mail_admin_codes".localized : parsedCodes.joined(separator: ", ")
        case .roles: return parsedRoles.isEmpty ? "mail_admin_roles".localized : parsedRoles.joined(separator: ", ")
        }
    }

    private var threads: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("mail_admin_sent".localized.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(metaColor)

            if messages.isEmpty {
                Text("mail_admin_sent_empty".localized)
                    .font(.system(size: 14))
                    .foregroundStyle(metaColor)
                    .padding(.vertical, 8)
            } else {
                ForEach(messages) { message in
                    threadRow(message)
                }
            }
        }
    }

    private func threadRow(_ message: UnLAPIClient.AdminMailMessage) -> some View {
        let replies = message.replies ?? []
        let count = message.replyCount ?? replies.count
        let open = expandedID == message.id
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    expandedID = open ? nil : message.id
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(count > 0 ? accent : Color.primary.opacity(0.15))
                        .frame(width: 3, height: 42)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(message.subject ?? "(no subject)")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(titleColor)
                            .multilineTextAlignment(.leading)
                        Text(message.body ?? "")
                            .font(.system(size: 13))
                            .foregroundStyle(metaColor)
                            .lineLimit(open ? 8 : 2)
                            .multilineTextAlignment(.leading)
                        HStack {
                            Text(audienceLabel(message))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accent)
                            Spacer()
                            Label(
                                "mail_admin_reply_count".localized(arguments: ["count": "\(count)"]),
                                systemImage: "bubble.left.fill"
                            )
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(metaColor)
                        }
                    }
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(metaColor)
                        .padding(.top, 4)
                }
            }
            .buttonStyle(.plain)

            if open && !replies.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("mail_admin_replies_header".localized.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(metaColor)
                    ForEach(replies) { reply in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(reply.code ?? reply.from ?? "—")
                                    .font(.system(.caption, design: .monospaced).weight(.bold))
                                    .foregroundStyle(accent)
                                Spacer()
                                if let created = reply.createdAt {
                                    Text(SettingsMailView.shortDate(created))
                                        .font(.system(size: 10))
                                        .foregroundStyle(metaColor)
                                }
                            }
                            Text(reply.body ?? "")
                                .font(.system(size: 14))
                                .foregroundStyle(titleColor)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                    }
                }
                .padding(.leading, 15)
            } else if open && replies.isEmpty {
                Text("mail_admin_no_replies".localized)
                    .font(.system(size: 13))
                    .foregroundStyle(metaColor)
                    .padding(.leading, 15)
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        }
    }

    private var fieldChrome: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(0.05))
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(metaColor)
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
        guard canSend else { return }
        sending = true
        defer { sending = false }
        do {
            let codes = audience == .codes ? parsedCodes : []
            let roles = audience == .roles ? parsedRoles : []
            _ = try await UnLAPIClient.adminSendMail(
                token: adminToken,
                subject: sub,
                body: body,
                codes: codes,
                roles: roles,
                allowReply: allowReply,
                withPopup: withPopup,
                templateId: selectedTemplate
            )
            subject = ""
            bodyText = ""
            targetCodes = ""
            targetRoles = ""
            selectedTemplate = nil
            showPreview = false
            banner = withPopup ? "mail_admin_sent_popup_ok".localized : "mail_admin_sent_ok".localized
            errorText = nil
            await refresh()
        } catch {
            errorText = error.localizedDescription
            banner = nil
        }
    }
}
