import SwiftUI

/// Admin-only: connect Telegram Premium via API id/hash + phone OTP.
struct SettingsTelegramConnectView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @AppStorage("UnL.adminAPIToken.v1") private var adminToken = ""

    @State private var apiId = ""
    @State private var apiHash = ""
    @State private var phone = ""
    @State private var channel = ""
    @State private var code = ""
    @State private var password = ""
    @State private var status: UnLAPIClient.TelegramConnectStatus?
    @State private var busy = false
    @State private var banner: String?
    @State private var errorText: String?

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private var needsCode: Bool {
        status?.status == "code_sent" || status?.pendingCode == true
    }

    private var needs2FA: Bool {
        status?.status == "need_2fa"
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if adminToken.isEmpty {
                    tokenNeeded
                } else {
                    statusCard
                    if let errorText, !errorText.isEmpty {
                        Text(errorText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.red)
                    }
                    if let banner, !banner.isEmpty {
                        Text(banner)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(accent)
                    }
                    credentialsCard
                    if needsCode || needs2FA {
                        verifyCard
                    }
                    actions
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, tabBottomClearance)
        }
        .background(Color.clear)
        .navigationTitle("Telegram")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refresh() }
                } label: {
                    if busy { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(busy || adminToken.isEmpty)
            }
        }
        .task { await refresh() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connect Premium account")
                .font(.system(size: 22, weight: .bold))
            Text("Use your Telegram API id/hash and phone (+country code). Login codes arrive in the Telegram app (not SMS). The VPS keeps the session and uploads IPAs to your channel.")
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

    private var statusCard: some View {
        let authorized = status?.authorized == true
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(authorized ? Color.green : (needsCode || needs2FA ? Color.orange : Color.secondary))
                    .frame(width: 10, height: 10)
                Text(statusLabel)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            if let phone = status?.phoneMasked, !phone.isEmpty {
                labeled("Phone", phone)
            }
            if let username = status?.username, !username.isEmpty {
                labeled("User", "@\(username)")
            }
            if let channel = status?.channel, !channel.isEmpty {
                labeled("Channel", channel)
            }
            if let premium = status?.premium {
                labeled("Premium", premium ? "yes" : "no")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private var statusLabel: String {
        switch status?.status {
        case "authorized": return "Connected"
        case "code_sent": return "Code sent — enter OTP"
        case "need_2fa": return "Enter 2FA password"
        case "configured": return "Configured · not signed in"
        case "error": return "Error"
        default: return "Not connected"
        }
    }

    private var credentialsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Telegram API")
                .font(.system(size: 16, weight: .bold))
            field("API id", text: $apiId, keyboard: .numberPad)
            secureField("API hash", text: $apiHash)
            field("Phone (+country code)", text: $phone, keyboard: .phonePad)
            field("Channel (-100… or @name)", text: $channel, keyboard: .default)
            Link("Get api_id / api_hash at my.telegram.org", destination: URL(string: "https://my.telegram.org")!)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private var verifyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(needs2FA ? "Two-step password" : "Login code")
                .font(.system(size: 16, weight: .bold))
            if needs2FA {
                secureField("Cloud password", text: $password)
            } else {
                field("Code from Telegram", text: $code, keyboard: .numberPad)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if needsCode || needs2FA {
                Button {
                    Task { await submitCode() }
                } label: {
                    actionLabel(needs2FA ? "Confirm 2FA" : "Verify code")
                }
                .buttonStyle(.plain)
                .disabled(busy)
            } else {
                Button {
                    Task { await connect() }
                } label: {
                    actionLabel(status?.authorized == true ? "Reconnect / send new code" : "Send login code")
                }
                .buttonStyle(.plain)
                .disabled(busy || apiId.isEmpty || apiHash.isEmpty || phone.isEmpty)
            }
            if status?.authorized == true || status?.apiIdSet == true {
                Button {
                    Task { await disconnect() }
                } label: {
                    Text("Disconnect")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.red.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
        }
    }

    private func actionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent))
    }

    private func field(_ title: String, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
    }

    private func secureField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            SecureField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, design: .monospaced))
        }
    }

    @MainActor
    private func refresh() async {
        guard !adminToken.isEmpty else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await UnLAPIClient.adminTelegramStatus(token: adminToken)
            status = result
            if let channel = result.channel, self.channel.isEmpty {
                self.channel = channel
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func connect() async {
        guard !adminToken.isEmpty else { return }
        busy = true
        errorText = nil
        banner = nil
        defer { busy = false }
        do {
            let result = try await UnLAPIClient.adminTelegramConnect(
                token: adminToken,
                apiId: Int(apiId) ?? 0,
                apiHash: apiHash,
                phone: phone,
                channel: channel
            )
            status = UnLAPIClient.TelegramConnectStatus(
                ok: result.ok,
                authorized: result.status == "authorized",
                status: result.status,
                apiIdSet: true,
                apiHashSet: true,
                channel: channel.isEmpty ? nil : channel,
                phoneMasked: result.phoneMasked,
                premium: result.premium,
                username: result.username,
                userId: result.userId,
                pendingCode: result.status == "code_sent",
                error: result.error
            )
            if result.status == "code_sent" {
                if let message = result.message, !message.isEmpty {
                    banner = message
                } else {
                    banner = "Open Telegram on your phone — login code is an in-app message (not SMS) for \(result.phoneMasked ?? "your number")."
                }
            } else if result.status == "authorized" {
                banner = "Already connected."
            } else if let err = result.error {
                errorText = err
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func submitCode() async {
        guard !adminToken.isEmpty else { return }
        busy = true
        errorText = nil
        banner = nil
        defer { busy = false }
        do {
            let result = try await UnLAPIClient.adminTelegramCode(
                token: adminToken,
                code: needs2FA ? "" : code,
                password: needs2FA ? password : ""
            )
            if result.status == "need_2fa" {
                status = UnLAPIClient.TelegramConnectStatus(
                    ok: true,
                    authorized: false,
                    status: "need_2fa",
                    apiIdSet: true,
                    apiHashSet: true,
                    channel: channel.isEmpty ? nil : channel,
                    phoneMasked: result.phoneMasked,
                    premium: nil,
                    username: nil,
                    userId: nil,
                    pendingCode: false,
                    error: nil
                )
                banner = "This account has 2FA — enter your cloud password."
                return
            }
            await refresh()
            if result.status == "authorized" {
                banner = "Connected\(result.premium == true ? " · Premium" : "")."
                code = ""
                password = ""
            } else if let err = result.error {
                errorText = err
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func disconnect() async {
        guard !adminToken.isEmpty else { return }
        busy = true
        errorText = nil
        banner = nil
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminTelegramDisconnect(token: adminToken)
            await refresh()
            banner = "Disconnected."
        } catch {
            errorText = error.localizedDescription
        }
    }
}
