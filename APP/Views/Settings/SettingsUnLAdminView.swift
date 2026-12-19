import SwiftUI

/// Settings › Admin — administrator-only convenience console for the license host.
struct SettingsUnLAdminView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    @AppStorage("UnL.adminAPIToken.v1") private var adminToken = ""
    @AppStorage("AirShare.admin.notifyMail.v2") private var notifyMailOnGrant = false
    @AppStorage("AirShare.admin.notifyPopup.v1") private var notifyPopupOnGrant = true
    @State private var tokenDraft = ""
    @State private var showToken = false
    @State private var users: [UnLAPIClient.AdminUser] = []
    @State private var uniqueInstalls = 0
    @State private var appleBindings = 0
    @State private var retention: UnLAPIClient.RetentionMetrics?
    @State private var funnel: UnLAPIClient.FunnelMetrics?
    @State private var people: [UnLAPIClient.PersonCluster] = []
    @State private var policies: [UnLAPIClient.PolicyPack] = []
    @State private var lastGrantToken: String?
    @State private var search = ""
    @State private var busy = false
    @State private var banner: String?
    @State private var errorText: String?
    @State private var matrixExpanded = false
    @State private var overnightPackOn = false

    @State private var quickTarget = ""
    @State private var quickAmount = 3
    @State private var quickUnit = "days"

    private static let featureKeys = ["decrypt", "sign", "inject", "certificates", "updates", "admin"]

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
                user.isStaff ? "staff" : nil,
                user.note,
                emails,
                appleNames,
                user.install?.deviceModel,
                user.install?.systemVersion,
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
                    NavigationLink {
                        SettingsMailAdminView()
                            .environmentObject(themeManager)
                            .environmentObject(tabBarStyleManager)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "envelope.badge.fill")
                                .foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("mail_admin_title".localized)
                                    .font(.system(size: 16, weight: .semibold))
                                Text("mail_admin_entry_hint".localized)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        SettingsXIPView()
                            .environmentObject(themeManager)
                            .environmentObject(tabBarStyleManager)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "paperplane.fill")
                                .foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("settings_xip".localized)
                                    .font(.system(size: 16, weight: .semibold))
                                Text("settings_xip_row_hint".localized)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        SettingsTelegramConnectView()
                            .environmentObject(themeManager)
                            .environmentObject(tabBarStyleManager)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "phone.badge.waveform.fill")
                                .foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("settings_telegram_connect".localized)
                                    .font(.system(size: 16, weight: .semibold))
                                Text("settings_telegram_connect_row_hint".localized)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)

                    statsRow
                    retentionDashboard
                    funnelCard
                    policyPackCard
                    featureMatrixCard
                    peopleCard
                    quickGrantCard
                    giftGrantCard
                    searchField
                    Text("settings_unl_admin_list_hint".localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    ForEach(filtered) { user in
                        UnLAdminUserCard(
                            user: user,
                            accent: accent,
                            onSetRole: { role in Task { await setRole(user.code, role: role) } },
                            onToggleStaff: { Task { await setStaff(user.code, staff: !user.isStaff) } },
                            onGrant3Days: { Task { await grant(code: user.code, amount: 3, unit: "days") } },
                            onRevoke: { Task { await revoke(user.code) } },
                            onToggleBan: { Task { await setBan(user.code, banned: !(user.banned == true)) } },
                            onDeleteAccount: { Task { await deleteAccount(user.code) } },
                            onToggleFeature: { key, enabled in
                                Task { await setFeature(user.code, key: key, enabled: enabled) }
                            },
                            onResetFeatures: { Task { await resetFeatures(user.code) } }
                        )
                    }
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
            Link(destination: AirShareBrand.adminPanelURL) {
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
                    // Match API cleanSecret — paste from `grep` often includes wrapping quotes.
                    var cleaned = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if (cleaned.hasPrefix("\"") && cleaned.hasSuffix("\"") && cleaned.count >= 2)
                        || (cleaned.hasPrefix("'") && cleaned.hasSuffix("'") && cleaned.count >= 2) {
                        cleaned = String(cleaned.dropFirst().dropLast())
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    adminToken = cleaned
                    tokenDraft = cleaned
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
                        retention = nil
                        funnel = nil
                        people = []
                        policies = []
                        lastGrantToken = nil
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

    private var retentionDashboard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("settings_unl_admin_retention_title".localized)
                .font(.system(size: 13, weight: .semibold))

            HStack(alignment: .bottom, spacing: 12) {
                ForEach(retention?.cohorts ?? defaultCohorts, id: \.id) { cohort in
                    retentionSpark(cohort)
                }
            }

            HStack(spacing: 8) {
                activityChip(
                    "settings_unl_admin_stat_active".localized,
                    retention?.activity?.active24h ?? users.filter { ($0.resolvedActivity.status ?? "") == "active" }.count,
                    .green
                )
                activityChip(
                    "settings_unl_admin_stat_idle".localized,
                    retention?.activity?.idle72h ?? 0,
                    .orange
                )
                activityChip(
                    "settings_unl_admin_stat_banned".localized,
                    retention?.totals?.banned ?? users.filter(\.isBanned).count,
                    .red
                )
            }
        }
        .padding(14)
        .background(panelBackground)
    }

    private func retentionSpark(_ cohort: UnLAPIClient.RetentionCohort) -> some View {
        let rate = cohort.rate ?? 0
        let pct = max(0, min(1, rate))
        return VStack(alignment: .leading, spacing: 6) {
            Text(cohort.label ?? "D?")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 56)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(accent.opacity(0.85))
                    .frame(height: max(4, 56 * pct))
            }
            Text(cohort.rate.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                .font(.system(size: 15, weight: .bold).monospacedDigit())
            if let eligible = cohort.eligible, let returned = cohort.returned {
                Text("\(returned)/\(eligible)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func activityChip(_ title: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.system(size: 13, weight: .bold).monospacedDigit())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }

    private var funnelCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings_unl_admin_funnel_title".localized)
                .font(.system(size: 13, weight: .semibold))
            if let stages = funnel?.stages, !stages.isEmpty {
                ForEach(stages) { stage in
                    HStack {
                        Text(stage.label ?? stage.id)
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Text("\(stage.count ?? 0)")
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                        if let rate = stage.rate {
                            Text(String(format: "%.0f%%", rate * 100))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
            } else {
                Text("settings_unl_admin_funnel_empty".localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(panelBackground)
    }

    private var policyPackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings_unl_admin_policy_title".localized)
                .font(.system(size: 13, weight: .semibold))
            Text("settings_unl_admin_policy_hint".localized)
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle(isOn: Binding(
                get: { overnightPackOn },
                set: { enabled in Task { await setOvernightPack(enabled) } }
            )) {
                Text("settings_unl_admin_policy_overnight".localized)
                    .font(.system(size: 13, weight: .semibold))
            }
            .tint(accent)
            if !policies.isEmpty {
                ForEach(policies) { policy in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(policy.name ?? policy.id)
                                .font(.system(size: 12, weight: .medium))
                            if let expiresAt = policy.expiresAt, !expiresAt.isEmpty {
                                Text(String(format: "settings_unl_admin_policy_expires_fmt".localized, expiresAt))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Text(policy.isLive ? "LIVE" : ((policy.expired == true) ? "EXPIRED" : "OFF"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(policy.isLive ? accent : .secondary)
                    }
                }
            }
        }
        .padding(14)
        .background(panelBackground)
    }

    private var featureMatrixCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { matrixExpanded.toggle() }
            } label: {
                HStack {
                    Text("settings_unl_admin_matrix_title".localized)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(matrixExpanded ? 180 : 0))
                }
            }
            .buttonStyle(.plain)

            if matrixExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Code")
                                .frame(width: 128, alignment: .leading)
                            ForEach(Self.featureKeys, id: \.self) { key in
                                Text(String(key.prefix(4)))
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .frame(width: 44)
                            }
                        }
                        .foregroundStyle(.secondary)

                        ForEach(filtered.prefix(40)) { user in
                            HStack(spacing: 8) {
                                Text(user.code)
                                    .font(.system(size: 10, design: .monospaced))
                                    .lineLimit(1)
                                    .frame(width: 128, alignment: .leading)
                                ForEach(Self.featureKeys, id: \.self) { key in
                                    let locked = user.isPolicyLocked(key)
                                    let on = user.features?.value(for: key) ?? false
                                    Button {
                                        guard !locked else { return }
                                        Task { await setFeature(user.code, key: key, enabled: !on) }
                                    } label: {
                                        Image(systemName: locked
                                              ? "lock.fill"
                                              : (on ? "checkmark.square.fill" : "square"))
                                            .foregroundStyle(locked ? Color.red.opacity(0.85) : (on ? accent : .secondary))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(locked)
                                    .frame(width: 44)
                                }
                            }
                        }
                    }
                }

                HStack {
                    Button("settings_unl_admin_matrix_disable_inject".localized) {
                        Task { await bulkFeatures(["inject": false]) }
                    }
                    Button("settings_unl_admin_matrix_disable_sign".localized) {
                        Task { await bulkFeatures(["sign": false]) }
                    }
                }
                .font(.caption.weight(.semibold))
            }
        }
        .padding(14)
        .background(panelBackground)
    }

    private var peopleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings_unl_admin_people_title".localized)
                .font(.system(size: 13, weight: .semibold))
            if people.isEmpty {
                Text("settings_unl_admin_people_empty".localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(people.prefix(8)) { cluster in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(cluster.key ?? cluster.id)
                            .font(.system(size: 12, weight: .semibold))
                        Text(String(format: "settings_unl_admin_people_codes_fmt".localized, cluster.codeCount ?? (cluster.codes?.count ?? 0)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let codes = cluster.codes, !codes.isEmpty {
                            Text(codes.joined(separator: " · "))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(14)
        .background(panelBackground)
    }

    private var giftGrantCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings_unl_admin_gift_title".localized)
                .font(.system(size: 13, weight: .semibold))
            Button {
                Task { await createGiftGrant() }
            } label: {
                Text("settings_unl_admin_gift_create".localized)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(busy)
            if let lastGrantToken {
                Text(lastGrantToken)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .foregroundStyle(accent)
            }
        }
        .padding(14)
        .background(panelBackground)
    }

    private var defaultCohorts: [UnLAPIClient.RetentionCohort] {
        [
            UnLAPIClient.RetentionCohort(label: "D1", windowDays: 1, eligible: nil, returned: nil, rate: nil),
            UnLAPIClient.RetentionCohort(label: "D7", windowDays: 7, eligible: nil, returned: nil, rate: nil),
            UnLAPIClient.RetentionCohort(label: "D30", windowDays: 30, eligible: nil, returned: nil, rate: nil)
        ]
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
            Toggle(isOn: $notifyMailOnGrant) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("mail_notify_on_grant".localized)
                        .font(.system(size: 13, weight: .medium))
                    Text("mail_notify_on_grant_hint".localized)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)
            Toggle(isOn: $notifyPopupOnGrant) {
                Text("mail_popup_on_grant".localized)
                    .font(.system(size: 13, weight: .medium))
            }
            .tint(accent)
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

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color(.secondarySystemBackground).opacity(0.92))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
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
            if let metrics = try? await UnLAPIClient.adminRetentionMetrics(token: token) {
                retention = metrics
            }
            if let funnelMetrics = try? await UnLAPIClient.adminFunnelMetrics(token: token) {
                funnel = funnelMetrics
            }
            if let peoplePayload = try? await UnLAPIClient.adminPeople(token: token) {
                people = peoplePayload.people ?? []
            }
            if let policyPayload = try? await UnLAPIClient.adminPolicies(token: token) {
                policies = policyPayload.items ?? []
                overnightPackOn = policies.contains {
                    ($0.policyID == "overnight_lock" || $0.id == "overnight_lock") && $0.isLive
                }
            }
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
                lifetime: lifetime,
                notifyMail: notifyMailOnGrant,
                notifyPopup: notifyPopupOnGrant
            )
            banner = notifyMailOnGrant || notifyPopupOnGrant
                ? "settings_unl_admin_granted_notified".localized
                : "settings_unl_admin_granted".localized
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
            _ = try await UnLAPIClient.adminGrantPremium(
                token: token,
                code: code,
                revoke: true,
                notifyMail: notifyMailOnGrant,
                notifyPopup: notifyPopupOnGrant
            )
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
            _ = try await UnLAPIClient.adminSetRole(
                token: token,
                code: code,
                role: role,
                notifyMail: notifyMailOnGrant,
                notifyPopup: notifyPopupOnGrant
            )
            banner = notifyMailOnGrant || notifyPopupOnGrant
                ? "settings_unl_admin_role_notified".localized
                : "settings_unl_admin_role_saved".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func setStaff(_ code: String, staff: Bool) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminSetStaff(
                token: token,
                code: code,
                staff: staff,
                notifyMail: notifyMailOnGrant,
                notifyPopup: notifyPopupOnGrant
            )
            banner = staff
                ? "settings_unl_admin_staff_enabled".localized
                : "settings_unl_admin_staff_removed".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func setBan(_ code: String, banned: Bool) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminSetBan(token: token, code: code, banned: banned)
            banner = banned
                ? "settings_unl_admin_banned".localized
                : "settings_unl_admin_unbanned".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func deleteAccount(_ code: String) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminDeleteAccount(token: token, code: code)
            banner = String(format: "settings_unl_admin_deleted_fmt".localized, code)
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func setFeature(_ code: String, key: String, enabled: Bool) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminSetFeatures(
                token: token,
                code: code,
                features: [key: enabled]
            )
            banner = "settings_unl_admin_features_saved".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func resetFeatures(_ code: String) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminSetFeatures(token: token, code: code, reset: true)
            banner = "settings_unl_admin_features_reset".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func bulkFeatures(_ features: [String: Bool]) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminBulkFeatures(token: token, all: true, features: features)
            banner = "settings_unl_admin_features_saved".localized
            await refresh()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func setOvernightPack(_ enabled: Bool) async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await UnLAPIClient.adminUpsertPolicy(
                token: token,
                id: "overnight_lock",
                name: "Overnight lock",
                active: enabled,
                features: ["inject": false, "sign": false],
                applyAll: true,
                durationHours: enabled ? 8 : nil,
                clearExpiry: !enabled
            )
            overnightPackOn = enabled
            banner = enabled
                ? "settings_unl_admin_policy_on".localized
                : "settings_unl_admin_policy_off".localized
            await refresh()
        } catch {
            overnightPackOn = !enabled
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func createGiftGrant() async {
        let token = adminToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let lifetime = quickUnit == "lifetime"
            let response = try await UnLAPIClient.adminCreateGrant(
                token: token,
                amount: lifetime ? nil : quickAmount,
                unit: lifetime ? nil : quickUnit,
                lifetime: lifetime,
                maxUses: 1,
                note: "admin gift"
            )
            lastGrantToken = response.grant?.token
            banner = "settings_unl_admin_gift_created".localized
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// One install/code card with expandable terminal activity log + kind filter.
private struct UnLAdminUserCard: View {
    private var roleBadgeLabel: String {
        switch (user.role ?? "standard").lowercased() {
        case "operator", "admin", "administration", "administrator":
            return "ADMINISTRATOR"
        case "mod", "moderator":
            return "MODERATOR"
        case "licensed":
            return "LICENSED"
        case "vip":
            return "VIP"
        default:
            return "STANDARD"
        }
    }

    let user: UnLAPIClient.AdminUser
    let accent: Color
    let onSetRole: (String) -> Void
    let onToggleStaff: () -> Void
    let onGrant3Days: () -> Void
    let onRevoke: () -> Void
    let onToggleBan: () -> Void
    let onDeleteAccount: () -> Void
    let onToggleFeature: (String, Bool) -> Void
    let onResetFeatures: () -> Void

    @State private var expanded = false
    @State private var confirmDelete = false
    @State private var logFilter: LogFilter = .notable

    private static let featureKeys = ["decrypt", "sign", "inject", "certificates", "updates", "admin"]

    private enum LogFilter: String, CaseIterable, Identifiable {
        case notable, all, mint, register, heartbeat, worker, deviceAction = "device_action", appleid, role, staff, roleGroup = "role_group", premium, ban, features, ip
        var id: String { rawValue }

        var title: String {
            switch self {
            case .notable: return "settings_unl_admin_log_filter_notable".localized
            case .all: return "settings_unl_admin_log_filter_all".localized
            case .mint: return "settings_unl_admin_log_filter_mint".localized
            case .register: return "settings_unl_admin_log_filter_register".localized
            case .heartbeat: return "settings_unl_admin_log_filter_heartbeat".localized
            case .worker: return "settings_unl_admin_log_filter_worker".localized
            case .deviceAction: return "settings_unl_admin_log_filter_device_action".localized
            case .appleid: return "settings_unl_admin_log_filter_appleid".localized
            case .role: return "settings_unl_admin_log_filter_role".localized
            case .staff: return "settings_unl_admin_log_filter_staff".localized
            case .roleGroup: return "settings_unl_admin_log_filter_role_group".localized
            case .premium: return "settings_unl_admin_log_filter_premium".localized
            case .ban: return "settings_unl_admin_log_filter_ban".localized
            case .features: return "settings_unl_admin_log_filter_features".localized
            case .ip: return "settings_unl_admin_log_filter_ip".localized
            }
        }
    }

    private var emails: String {
        (user.appleIds ?? []).compactMap(\.email).joined(separator: ", ")
    }

    private var displayPersonName: String? {
        let fromApple = (user.appleIds ?? [])
            .compactMap(\.displayName)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        if let fromApple { return fromApple }
        return user.install?.displayAppleName
    }

    private var deviceModel: String? {
        let model = user.install?.deviceModel?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let model, !model.isEmpty else { return nil }
        return model
    }

    private var activity: UnLAPIClient.AdminActivity {
        let base = user.resolvedActivity
        // Client-side fallback when the API hasn't been redeployed yet.
        if base.daysInstalled != nil, base.status != nil, base.activityLevel != nil {
            return base
        }
        return Self.computeActivity(
            firstSeenAt: base.firstSeenAt ?? user.install?.firstSeenAt,
            lastSeenAt: base.lastSeenAt ?? user.install?.lastSeenAt,
            heartbeatCount: base.heartbeatCount ?? user.install?.heartbeatCount ?? 0
        )
    }

    private static func computeActivity(
        firstSeenAt: String?,
        lastSeenAt: String?,
        heartbeatCount: Int
    ) -> UnLAPIClient.AdminActivity {
        let now = Date()
        let first = parseISO(firstSeenAt)
        let last = parseISO(lastSeenAt)
        let days: Int
        if let first {
            days = max(1, Int(now.timeIntervalSince(first) / 86_400) + 1)
        } else {
            days = 1
        }
        let ageHours = last.map { now.timeIntervalSince($0) / 3_600 }
        let status: String
        let active: Bool
        if let ageHours {
            if ageHours <= 24 {
                status = "active"; active = true
            } else if ageHours <= 72 {
                status = "idle"; active = false
            } else {
                status = "stale"; active = false
            }
        } else {
            status = "unknown"; active = false
        }
        let rate = Double(heartbeatCount) / Double(days)
        let level: String
        if status == "stale", let ageHours, ageHours > 168 {
            level = "inactive"
        } else if rate >= 30 {
            level = "very_active"
        } else if rate >= 10 {
            level = "high"
        } else if rate >= 3 {
            level = "moderate"
        } else if rate >= 1 {
            level = "low"
        } else {
            level = status == "stale" ? "inactive" : "quiet"
        }
        return UnLAPIClient.AdminActivity(
            active: active,
            status: status,
            daysInstalled: days,
            heartbeatCount: heartbeatCount,
            heartbeatsPerDay: rate,
            activityLevel: level,
            firstSeenAt: firstSeenAt,
            lastSeenAt: lastSeenAt
        )
    }

    private static func parseISO(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }

    private var daysInstalledLabel: String {
        let days = max(activity.daysInstalled ?? 0, 0)
        if days <= 0 {
            return "settings_unl_admin_days_unknown".localized
        }
        if days == 1 {
            return "settings_unl_admin_days_one".localized
        }
        return String(format: "settings_unl_admin_days_fmt".localized, days)
    }

    private var activityLevelLabel: String {
        switch (activity.activityLevel ?? "").lowercased() {
        case "very_active": return "settings_unl_admin_activity_very_active".localized
        case "high": return "settings_unl_admin_activity_high".localized
        case "moderate": return "settings_unl_admin_activity_moderate".localized
        case "low": return "settings_unl_admin_activity_low".localized
        case "inactive": return "settings_unl_admin_activity_inactive".localized
        case "quiet": return "settings_unl_admin_activity_quiet".localized
        default: return "settings_unl_admin_activity_unknown".localized
        }
    }

    private var workerSummary: String? {
        guard let worker = user.install?.worker, worker.lastBeatAt != nil else { return nil }
        var bits: [String] = ["settings_unl_admin_worker_title".localized]
        bits.append((worker.online == true)
            ? "settings_unl_admin_worker_online".localized
            : "settings_unl_admin_worker_offline".localized)
        if worker.armed == true { bits.append("settings_unl_admin_worker_armed".localized) }
        if worker.busy == true { bits.append("settings_unl_admin_worker_busy".localized) }
        if let link = worker.link, !link.isEmpty { bits.append(link) }
        if let state = worker.appState, !state.isEmpty { bits.append(state) }
        if let battery = worker.battery, battery >= 0 { bits.append("\(battery)%") }
        if worker.lowPower == true { bits.append("settings_unl_admin_worker_low_power".localized) }
        if let disk = worker.freeDiskMB { bits.append("\(disk) MB") }
        if let job = worker.jobId, !job.isEmpty { bits.append(job) }
        return bits.joined(separator: " · ")
    }

    private var heartbeatSummaryLabel: String {
        let count = activity.heartbeatCount ?? user.install?.heartbeatCount ?? 0
        let rate = activity.heartbeatsPerDay ?? user.install?.heartbeatsPerDay ?? 0
        return String(format: "settings_unl_admin_heartbeat_fmt".localized, count, rate)
    }

    private var filteredEvents: [UnLAPIClient.AdminEvent] {
        let events = user.timeline
        switch logFilter {
        case .notable:
            // Hide routine heartbeats — IP/version changes still show under Heartbeat filter.
            // Worker check-ins stay visible so phone health shows in the audit log.
            return events.filter { event in
                let kind = (event.kind ?? "").lowercased()
                return kind != "heartbeat"
            }
        case .deviceAction:
            return events.filter { event in
                let kind = (event.kind ?? "").lowercased()
                return kind == "device_action" || kind == "device_action_ack"
            }
        case .all:
            return events
        case .ip:
            return events.filter { event in
                let kind = (event.kind ?? "").lowercased()
                return kind == "ip" || !(event.ip ?? "").isEmpty
            }
        default:
            return events.filter { ($0.kind ?? "").lowercased() == logFilter.rawValue }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(user.code)
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            if user.isStaff {
                                Text("settings_unl_admin_staff_badge".localized)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.blue.opacity(0.9)))
                            }
                            Text(roleBadgeLabel)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(accent)
                        }

                        // Primary identity: Apple name + device next to the license.
                        if let name = displayPersonName {
                            Label(name, systemImage: "person.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)
                                .labelStyle(.titleAndIcon)
                        } else if !emails.isEmpty {
                            Label(emails, systemImage: "envelope.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .labelStyle(.titleAndIcon)
                        } else {
                            Text("settings_unl_admin_unnamed_install".localized)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }

                        if let name = displayPersonName, !emails.isEmpty {
                            Text(emails)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 8) {
                            if let deviceModel {
                                infoChip("iphone", deviceModel)
                            } else {
                                infoChip("iphone", "settings_unl_admin_unknown_device".localized)
                            }
                            if let ip = user.install?.displayIP {
                                infoChip("network", ip)
                            }
                            if let install = user.install, install.knownIPs.count > 1 {
                                infoChip("list.bullet", "\(install.knownIPs.count) IPs")
                            }
                        }

                        // Heartbeat activity: live status, days owned, how active.
                        HStack(spacing: 8) {
                            activityStatusChip
                            infoChip("calendar", daysInstalledLabel)
                            infoChip("waveform.path.ecg", activityLevelLabel)
                        }

                        if let workerSummary {
                            Text(workerSummary)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 8) {
                            if user.isBanned {
                                Text("settings_unl_admin_banned_badge".localized)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.red.opacity(0.9)))
                            }
                            premiumLabel
                            Text(heartbeatSummaryLabel)
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(String(format: "settings_unl_admin_log_count_fmt".localized, user.timeline.count))
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        if user.isBanned, let reason = user.banReason, !reason.isEmpty {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.red.opacity(0.85))
                        }
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .padding(.top, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("settings_unl_admin_toggle_log".localized)

            HStack {
                Menu {
                    ForEach(["standard", "administrator", "moderator", "vip", "licensed"], id: \.self) { role in
                        Button(role) { onSetRole(role) }
                    }
                } label: {
                    Label("settings_unl_admin_set_role".localized, systemImage: "person.badge.key")
                }
                Button(
                    user.isStaff
                        ? "settings_unl_admin_remove_staff".localized
                        : "settings_unl_admin_make_staff".localized,
                    action: onToggleStaff
                )
                Button("settings_unl_admin_grant_3d".localized, action: onGrant3Days)
                Button("settings_unl_admin_revoke".localized, role: .destructive, action: onRevoke)
                Button(
                    user.isBanned
                        ? "settings_unl_admin_unban".localized
                        : "settings_unl_admin_ban".localized,
                    role: user.isBanned ? nil : .destructive,
                    action: onToggleBan
                )
                Button("settings_unl_admin_delete".localized, role: .destructive) {
                    confirmDelete = true
                }
            }
            .font(.caption)
            .confirmationDialog(
                "settings_unl_admin_delete_title".localized,
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button("settings_unl_admin_delete_confirm".localized, role: .destructive, action: onDeleteAccount)
                Button("cancel".localized, role: .cancel) {}
            } message: {
                Text(String(format: "settings_unl_admin_delete_message_fmt".localized, user.code))
            }

            if expanded {
                featuresSection
                terminalSection
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemBackground).opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
    }

    private var featuresSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("settings_unl_admin_features_title".localized)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("settings_unl_admin_features_reset_btn".localized, action: onResetFeatures)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                    .disabled(user.isBanned)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(Self.featureKeys, id: \.self) { key in
                    let locked = user.isPolicyLocked(key)
                    let enabled = user.features?.value(for: key) ?? false
                    Button {
                        guard !locked else { return }
                        onToggleFeature(key, !enabled)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: locked
                                  ? "lock.fill"
                                  : (enabled ? "checkmark.circle.fill" : "circle"))
                                .foregroundStyle(locked ? Color.red.opacity(0.85) : (enabled ? accent : Color.secondary))
                            Text(key)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(enabled || locked ? 0.08 : 0.04))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(user.isBanned || locked)
                }
            }
        }
        .padding(.top, 2)
    }

    private var terminalSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("settings_unl_admin_terminal_title".localized)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(LogFilter.allCases) { filter in
                        Button(filter.title) { logFilter = filter }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(logFilter.title)
                            .font(.system(size: 11, weight: .semibold))
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if filteredEvents.isEmpty {
                        Text("settings_unl_admin_log_empty".localized)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(filteredEvents, id: \.resolvedID) { event in
                            terminalLine(event)
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 220)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.88))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .padding(.top, 4)
    }

    private func terminalLine(_ event: UnLAPIClient.AdminEvent) -> some View {
        let kindRaw = (event.kind ?? "info").lowercased()
        let kind = kindRaw.uppercased()
        let stamp = shortStamp(event.at)
        // Card header already shows device + last IP — only repeat them when
        // the event is about connectivity / identity changes.
        let showNetwork = ["ip", "heartbeat", "register", "mint", "appleid"].contains(kindRaw)
        var parts: [String] = []
        if let message = event.message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty {
            parts.append(message)
        }
        if showNetwork {
            if let ip = event.ip?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty {
                parts.append(ip)
            }
            if let device = event.deviceModel?.trimmingCharacters(in: .whitespacesAndNewlines), !device.isEmpty {
                // Avoid "Heartbeat · iPhone · iPhone" style duplication.
                let already = parts.contains(where: { $0.localizedCaseInsensitiveContains(device) })
                if !already { parts.append(device) }
            }
        }
        let detail = parts.joined(separator: " · ")

        return Text("\(stamp) [\(kind)] \(detail)")
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(kindColor(event.kind))
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    private var premiumLabel: some View {
        Group {
            if user.premiumLifetime == true {
                Text("lifetime")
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

    private var activityStatusChip: some View {
        let status = (activity.status ?? "").lowercased()
        let title: String
        let color: Color
        switch status {
        case "active":
            title = "settings_unl_admin_status_active".localized
            color = .green
        case "idle":
            title = "settings_unl_admin_status_idle".localized
            color = .orange
        case "stale":
            title = "settings_unl_admin_status_stale".localized
            color = .secondary
        default:
            title = "settings_unl_admin_status_unknown".localized
            color = .secondary
        }
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
                .lineLimit(1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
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

    private func kindColor(_ kind: String?) -> Color {
        switch (kind ?? "").lowercased() {
        case "mint", "register": return Color(red: 0.45, green: 0.85, blue: 1.0)
        case "heartbeat": return Color.white.opacity(0.55)
        case "appleid": return Color(red: 0.55, green: 0.95, blue: 0.65)
        case "role", "role_group": return accent
        case "staff": return Color(red: 0.45, green: 0.75, blue: 1.0)
        case "premium": return Color(red: 1.0, green: 0.78, blue: 0.35)
        case "ban", "revoke": return Color(red: 1.0, green: 0.45, blue: 0.45)
        case "features", "policy": return Color(red: 0.75, green: 0.65, blue: 1.0)
        default: return Color.white.opacity(0.82)
        }
    }

    private func shortStamp(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "--:--:--" }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let date = fractional.date(from: raw) ?? plain.date(from: raw)
        guard let date else { return String(raw.suffix(8)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private func formatRemaining(_ sec: Int) -> String {
        if sec < 60 { return "\(sec)s" }
        if sec < 3600 { return "\(sec / 60)m" }
        if sec < 86400 { return "\(sec / 3600)h" }
        return "\(sec / 86400)d"
    }
}
