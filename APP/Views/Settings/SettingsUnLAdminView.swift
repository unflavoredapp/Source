import SwiftUI

/// Settings › Administration — operator-only convenience console for unlicense.cc.
struct SettingsUnLAdminView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    @AppStorage("UnL.adminAPIToken.v1") private var adminToken = ""
    @State private var tokenDraft = ""
    @State private var showToken = false
    @State private var users: [UnLAPIClient.AdminUser] = []
    @State private var uniqueInstalls = 0
    @State private var appleBindings = 0
    @State private var search = ""
    @State private var busy = false
    @State private var banner: String?
    @State private var errorText: String?

    @State private var quickTarget = ""
    @State private var quickAmount = 3
    @State private var quickUnit = "days"

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private var filtered: [UnLAPIClient.AdminUser] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return users }
        return users.filter { user in
            let emails = (user.appleIds ?? []).compactMap(\.email).joined(separator: " ")
            let appleNames = (user.appleIds ?? []).compactMap(\.displayName).joined(separator: " ")
            let hay = [
                user.code,
                user.role,
                user.note,
                emails,
                appleNames,
                user.install?.deviceModel,
                user.install?.lastAppleID,
                user.install?.displayAppleName,
                user.install?.displayIP,
                user.install?.knownIPs.joined(separator: " ")
            ].compactMap { $0?.lowercased() }.joined(separator: " ")
            return hay.contains(q)
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header
                tokenCard
                if !adminToken.isEmpty {
                    statsRow
                    quickGrantCard
                    searchField
                    Text("settings_unl_admin_list_hint".localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    ForEach(filtered) { userCard($0) }
                }
                if let banner {
                    Text(banner).font(.caption).foregroundStyle(.secondary)
                }
                if let errorText {
                    Text(errorText).font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, tabBottomClearance)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("settings_unl_admin".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refresh() }
                } label: {
                    if busy {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(adminToken.isEmpty || busy)
            }
        }
        .onAppear {
            tokenDraft = adminToken
            if !adminToken.isEmpty {
                Task { await refresh() }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("settings_unl_admin_heading".localized)
                .font(.system(size: 17, weight: .semibold))
            Text("settings_unl_admin_hint".localized)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Link(destination: URL(string: "https://unlicense.cc/panel/")!) {
                Label("settings_unl_admin_open_web".localized, systemImage: "safari")
                    .font(.system(size: 14, weight: .semibold))
            }
            .tint(accent)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBackground)
    }

    private var tokenCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings_unl_admin_token".localized)
                .font(.system(size: 13, weight: .semibold))
            HStack {
                Group {
                    if showToken {
                        TextField("UNL_ADMIN_TOKEN", text: $tokenDraft)
                    } else {
                        SecureField("UNL_ADMIN_TOKEN", text: $tokenDraft)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 13, design: .monospaced))

                Button {
                    showToken.toggle()
                } label: {
                    Image(systemName: showToken ? "eye.slash" : "eye")
                }
                .buttonStyle(.plain)
            }
            HStack {
                Button("settings_unl_admin_save_token".localized) {
                    adminToken = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await refresh() }
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if !adminToken.isEmpty {
                    Button("settings_unl_admin_clear_token".localized, role: .destructive) {
                        adminToken = ""
                        tokenDraft = ""
                        users = []
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(14)
        .background(panelBackground)
    }

    private var statsRow: some View {
        HStack(spacing: 10) {
            statTile("settings_unl_admin_stat_installs".localized, "\(uniqueInstalls)")
            statTile("settings_unl_admin_stat_users".localized, "\(users.count)")
            statTile("settings_unl_admin_stat_apple".localized, "\(appleBindings)")
        }
    }

    private func statTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 22, weight: .bold).monospacedDigit())
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBackground)
    }

    private var quickGrantCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings_unl_admin_quick_grant".localized)
                .font(.system(size: 13, weight: .semibold))
            TextField("settings_unl_admin_target_placeholder".localized, text: $quickTarget)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 13, design: .monospaced))
            HStack {
                Stepper(value: $quickAmount, in: 1...3650) {
                    Text("\(quickAmount)")
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                }
                Picker("Unit", selection: $quickUnit) {
                    ForEach(["minutes", "hours", "days", "weeks", "months", "years", "lifetime"], id: \.self) { unit in
                        Text(unit).tag(unit)
                    }
                }
                .pickerStyle(.menu)
            }
            Button {
                Task { await quickGrant() }
            } label: {
                Text("settings_unl_admin_grant".localized)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(busy || quickTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(14)
        .background(panelBackground)
    }

    private var searchField: some View {
        TextField("settings_unl_admin_search".localized, text: $search)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(12)
            .background(panelBackground)
    }

    private func userCard(_ user: UnLAPIClient.AdminUser) -> some View {
        let emails = (user.appleIds ?? []).compactMap(\.email).joined(separator: ", ")
        let appleNames = (user.appleIds ?? []).compactMap(\.displayName).joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(user.code)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                Spacer()
                Text((user.role ?? "standard").uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
            }
            if !emails.isEmpty {
                Text(emails)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !appleNames.isEmpty {
                Text(appleNames)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            HStack(spacing: 8) {
                premiumLabel(user)
                if let device = user.install?.deviceModel {
                    Text(device).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if let install = user.install,
               install.displayAppleName != nil || install.displayIP != nil || !install.knownIPs.isEmpty {
                HStack(spacing: 8) {
                    if let name = install.displayAppleName {
                        infoChip("person.text.rectangle", name)
                    }
                    if let ip = install.displayIP {
                        infoChip("network", ip)
                    }
                    if install.knownIPs.count > 1 {
                        infoChip("list.bullet", "\(install.knownIPs.count) IPs")
                    }
                }
            }
            HStack {
                Menu {
                    ForEach(["standard", "vip", "licensed", "operator"], id: \.self) { role in
                        Button(role) {
                            Task { await setRole(user.code, role: role) }
                        }
                    }
                } label: {
                    Label("settings_unl_admin_set_role".localized, systemImage: "person.badge.key")
                }
                Button("settings_unl_admin_grant_3d".localized) {
                    Task { await grant(code: user.code, amount: 3, unit: "days") }
                }
                Button("settings_unl_admin_revoke".localized, role: .destructive) {
                    Task { await revoke(user.code) }
                }
            }
            .font(.caption)
        }
        .padding(14)
        .background(panelBackground)
    }

    private func premiumLabel(_ user: UnLAPIClient.AdminUser) -> some View {
        Group {
            if user.premiumLifetime == true {
                Text("Lifetime")
            } else if user.premium == true {
                if let sec = user.remainingSeconds {
                    Text("premium · \(formatRemaining(sec))")
                } else {
                    Text("premium")
                }
            } else {
                Text("standard")
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(user.premium == true ? Color.green : Color.secondary)
    }

    private func infoChip(_ systemImage: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
            Text(text)
                .lineLimit(1)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.04))
        .clipShape(Capsule())
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color(.secondarySystemBackground).opacity(0.92))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }

    private func formatRemaining(_ sec: Int) -> String {
        if sec < 60 { return "\(sec)s" }
        if sec < 3600 { return "\(sec / 60)m" }
        if sec < 86400 { return "\(sec / 3600)h" }
        return "\(sec / 86400)d"
    }

    @MainActor
    private func refresh() async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let payload = try await UnLAPIClient.adminUsers(token: token)
            users = payload.items ?? []
            uniqueInstalls = payload.uniqueInstalls ?? users.count
            appleBindings = payload.appleIdBindings ?? 0
            banner = "settings_unl_admin_refreshed".localized
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func quickGrant() async {
        let target = quickTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        if target.contains("@") {
            await grant(email: target, amount: quickAmount, unit: quickUnit)
        } else {
            await grant(code: target, amount: quickAmount, unit: quickUnit)
        }
    }

    @MainActor
    private func grant(code: String? = nil, email: String? = nil, amount: Int, unit: String) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let lifetime = unit == "lifetime"
            _ = try await UnLAPIClient.adminGrantPremium(
                token: token,
                code: code,
                email: email,
                amount: lifetime ? nil : amount,
                unit: lifetime ? nil : unit,
                lifetime: lifetime
            )
            banner = "settings_unl_admin_granted".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func revoke(_ code: String) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminGrantPremium(token: token, code: code, revoke: true)
            banner = "settings_unl_admin_revoked".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func setRole(_ code: String, role: String) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminSetRole(token: token, code: code, role: role)
            banner = "settings_unl_admin_role_saved".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
