import SwiftUI
import UIKit

/// Toggles the AS License account dropdown from any chrome chip (AirShare `ZefvAccount.panelShown`).
@MainActor
final class AccountChromeController: ObservableObject {
    static let shared = AccountChromeController()
    @Published var panelShown = false
    /// When true (e.g. mid-2FA), tapping the dim scrim must not dismiss the panel.
    @Published var blocksDismiss = false
    @Published var presentInstallLog = false
    @Published var presentMail = false
    @Published var presentAppearance = false
    @Published var presentCertificates = false
    @Published var presentInstallMethod = false
    private init() {}

    func closeIfAllowed() {
        guard !blocksDismiss else { return }
        panelShown = false
    }
}

/// Compact AS License / Apple ID dropdown — sign-in lives here; local AS details appear after Apple ID sign-in.
struct AccountDropdownPanel: View {
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared
    @ObservedObject private var history = SigningHistoryStore.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appStore: AppStore
    @ObservedObject private var accountChrome = AccountChromeController.shared
    @ObservedObject private var tabBarStyleManager = TabBarStyleManager.shared
    @ObservedObject private var barGiphy = ChromeBarGiphyStore.shared

    @State private var refreshing = false
    @State private var copied = false
    @State private var showCreateFree = false
    @State private var showAccountSheet = false

    // Inline Apple ID login
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var showPassword = false
    @State private var showTwoFactorField = false
    @State private var isLoading = false
    @State private var errorMessage = ""
    @State private var infoMessage = ""
    @State private var keyboardLift: CGFloat = 0
    @FocusState private var focusedField: AccountLoginField?

    private var signsToday: Int {
        let cal = Calendar.current
        return history.records.filter { cal.isDateInToday($0.date) }.count
    }

    private var isSignedIn: Bool { appStore.selectedAccount != nil }

    private var dropdownConfig: AccountDropdownConfig { tabBarStyleManager.accountDropdownConfig }
    private var dropdownAppearance: FloatingChromeAppearance { dropdownConfig.appearance }

    var body: some View {
        // Hug content — never scroll, never stretch into an empty gap.
        VStack(spacing: 0) {
            Rectangle()
                .fill(themeManager.accentColor)
                .frame(height: 2)

            if isSignedIn {
                signedInContent
            } else {
                // Signed-out: Apple ID Login + Create Free only (no AS License / admin rows).
                signInContent
            }
        }
        .frame(width: 300, alignment: .top)
        .background { dropdownChromeBackground }
        .clipShape(RoundedRectangle(cornerRadius: dropdownConfig.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: dropdownConfig.cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(dropdownAppearance.borderOpacity), lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(dropdownAppearance.shadowOpacity),
            radius: dropdownAppearance.shadowRadius,
            y: 8
        )
        .fixedSize(horizontal: true, vertical: true)
        .offset(y: -keyboardLift)
        .animation(.interpolatingSpring(stiffness: 260, damping: 28), value: keyboardLift)
        .onChangeCompat(of: showTwoFactorField) { active in
            accountChrome.blocksDismiss = active
            if active {
                focusedField = .code
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            updateKeyboardLift(from: note)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.interpolatingSpring(stiffness: 280, damping: 32)) {
                keyboardLift = 0
            }
        }
        .onDisappear {
            accountChrome.blocksDismiss = false
            keyboardLift = 0
            focusedField = nil
        }
        .fullScreenCover(isPresented: $showCreateFree) {
            CreateFreeAppleIDView(prefersExternalSignIn: true)
                .environmentObject(appStore)
                .environmentObject(themeManager)
        }
        .fullScreenCover(isPresented: $showAccountSheet) {
            AccountSheetView()
                .environmentObject(appStore)
                .environmentObject(themeManager)
        }
    }

    private var dropdownChromeBackground: some View {
        let shape = RoundedRectangle(cornerRadius: dropdownConfig.cornerRadius, style: .continuous)
        let gif = barGiphy.account
        return ZStack {
            if dropdownAppearance.useMaterial {
                shape.fill(.ultraThinMaterial)
            }
            shape.fill(dropdownAppearance.fillColor)
            if gif.isActive {
                ChromeBarGIFFill(media: gif)
                    .clipShape(shape)
            }
            if dropdownAppearance.matchAccent || dropdownAppearance.tintOpacity > 0.01 {
                shape.fill(dropdownAppearance.resolvedTintColor(accent: themeManager.accentColor))
            }
        }
    }

    // MARK: - Signed out

    private var signInContent: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("apple_id_login_chip".localized)
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .kerning(1)
                    .foregroundStyle(.secondary)

                field(
                    title: "apple_id".localized,
                    text: $email,
                    placeholder: "enter_apple_id".localized,
                    isSecure: false,
                    keyboard: .emailAddress,
                    contentType: .username,
                    focus: .email
                )

                HStack(alignment: .bottom, spacing: 8) {
                    field(
                        title: "password".localized,
                        text: $password,
                        placeholder: "enter_password".localized,
                        isSecure: !showPassword,
                        keyboard: .default,
                        contentType: .password,
                        focus: .password
                    )
                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 40)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 1)
                }

                if showTwoFactorField {
                    field(
                        title: "two_factor_code".localized,
                        text: $code,
                        placeholder: "enter_6digit_code".localized,
                        isSecure: false,
                        keyboard: .numberPad,
                        contentType: .oneTimeCode,
                        focus: .code
                    )
                    .onChangeCompat(of: code) { value in
                        if value.count == 6, !isLoading {
                            Task { await authenticate() }
                        }
                    }
                    Text("check_trusted_device".localized)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if !infoMessage.isEmpty {
                    Text(infoMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    Task { await authenticate() }
                } label: {
                    HStack(spacing: 8) {
                        if isLoading {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(isLoading ? "verifying".localized : "add_account".localized)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(themeManager.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isLoading || email.isEmpty || password.isEmpty)

                Text("apple_id_more_storefronts_hint".localized)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                showCreateFree = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .foregroundStyle(themeManager.accentColor)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("create_free_apple_id".localized)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("create_free_apple_id_row_hint".localized)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                accountChrome.panelShown = false
                accountChrome.presentMail = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.fill")
                        .foregroundStyle(themeManager.accentColor)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("mail_title".localized)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("mail_hero_blurb".localized)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            }
            .buttonStyle(.plain)

            Text(fingerprint.log.bundleID)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.38))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
    }

    // MARK: - Signed in (compact / blended with local AS License data)

    @ViewBuilder
    private var signedInContent: some View {
        if let account = appStore.selectedAccount {
            VStack(spacing: 14) {
                signedInHeader(account)

                HStack(alignment: .top, spacing: 12) {
                    roleCard
                    deviceCard(account)
                }

                HStack(spacing: 0) {
                    compactStat("\(signsToday)", "today")
                    Text("·")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.25))
                        .padding(.horizontal, 6)
                    compactStat("\(history.records.count)", "total")
                }

                if !appStore.otherAccounts().isEmpty {
                    quickAccountSwitcher
                }

                signedInActionGrid

                Text(fingerprint.log.bundleID)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.38))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            }
            .padding(12)
        }
    }

    private func signedInHeader(_ account: Account) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image("AppLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 40, height: 40)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(account.fullName.isEmpty ? account.email : account.fullName)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                // DBID = username — keep compact so it clears the top-right icons.
                HStack(spacing: 5) {
                    Text(fingerprint.code)
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundStyle(themeManager.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    Button {
                        fingerprint.copyCode()
                        flashCopied()
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(themeManager.accentColor.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(copied ? "unl_copied".localized : "unl_copy_code".localized)

                    Button {
                        Task {
                            refreshing = true
                            await fingerprint.syncWithServer(
                                appleIDEmail: appStore.selectedAccount?.email
                            )
                            refreshing = false
                        }
                    } label: {
                        Group {
                            if refreshing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                        }
                        .foregroundStyle(themeManager.accentColor.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                    .disabled(refreshing)
                    .accessibilityLabel("settings_support_refresh_license".localized)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 14) {
                Button {
                    accountChrome.panelShown = false
                    TabRouter.shared.requested = .settings
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("tab_settings".localized)

                Button {
                    SoundEffects.play(.dismiss)
                    appStore.logoutAccount()
                    resetLoginFields()
                } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.orange)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("sign_out".localized)
            }
            .padding(.top, 2)
        }
    }

    private var quickAccountSwitcher: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Switch Apple ID")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            ForEach(appStore.otherAccounts(), id: \.email) { account in
                Button {
                    SoundEffects.play(.tap)
                    appStore.switchToAccount(account)
                } label: {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(themeManager.accentColor.opacity(0.2))
                            .frame(width: 28, height: 28)
                            .overlay(
                                Text(String(account.email.prefix(1)).uppercased())
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(themeManager.accentColor)
                            )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.email)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(account.countryCode.uppercased())
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(themeManager.accentColor.opacity(0.85))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var roleCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("unl_role_current".localized)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            Text(fingerprint.privilege.title)
                .font(.system(size: roleCardFontSize, weight: .heavy, design: .monospaced))
                .foregroundStyle(fingerprint.privilege.titleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .fixedSize(horizontal: false, vertical: true)
            UnLPremiumCountdown(compact: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Longer roles (e.g. Administrator) start smaller so the full word fits on one line.
    private var roleCardFontSize: CGFloat {
        let count = fingerprint.privilege.title.count
        if count > 12 { return 9 }
        if count > 8 { return 10 }
        if count > 5 { return 11 }
        return 12
    }

    private func deviceCard(_ account: Account) -> some View {
        let storefronts = appStore.loggedInStorefrontCountries
        return VStack(alignment: .leading, spacing: 3) {
            Text("DEVICE")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            Text(fingerprint.log.deviceModel)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("iOS " + fingerprint.log.systemVersion)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if storefronts.isEmpty {
                Text(flag(country: account.countryCode) + " " + account.countryCode.uppercased())
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text(appStore.loggedInStorefrontsSummary)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.65)
                    .accessibilityLabel(
                        String(
                            format: "storefronts_from_accounts_a11y".localized,
                            storefronts.map { RegionNames.localizedName(for: $0) }.joined(separator: ", ")
                        )
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var signedInActionGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 12) {
            gridTile(systemImage: "envelope.fill", title: "mail_title".localized.uppercased(), tint: .blue) {
                accountChrome.panelShown = false
                accountChrome.presentMail = true
            }
            gridTile(systemImage: "list.bullet.rectangle", title: "INSTALL LOG", tint: .cyan) {
                accountChrome.panelShown = false
                ActivityLogStore.shared.markAllSeen()
                accountChrome.presentInstallLog = true
            }
            gridTile(systemImage: "person.crop.circle", title: "apple_id".localized.uppercased(), tint: themeManager.accentColor) {
                showAccountSheet = true
            }
            gridTile(systemImage: "paintbrush.fill", title: "settings_appearance_color".localized.uppercased(), tint: .purple) {
                accountChrome.panelShown = false
                accountChrome.presentAppearance = true
            }
            gridTile(assetImage: "CertSeal", title: "settings_signing_certificates".localized.uppercased(), tint: .green) {
                accountChrome.panelShown = false
                accountChrome.presentCertificates = true
            }
            gridTile(systemImage: "iphone.and.arrow.forward", title: "install_method_title".localized.uppercased(), tint: .orange) {
                accountChrome.panelShown = false
                accountChrome.presentInstallMethod = true
            }
        }
    }

    private func gridTile(systemImage: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        gridTileBody(title: title, action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
        }
    }

    private func gridTile(assetImage: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        gridTileBody(title: title, action: action) {
            Image(assetImage)
                .resizable()
                .scaledToFit()
                .frame(width: 28, height: 28)
        }
    }

    private func gridTileBody<Glyph: View>(
        title: String,
        action: @escaping () -> Void,
        @ViewBuilder glyph: () -> Glyph
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                glyph()
                Text(title)
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private func compactStat(_ value: String, _ title: String) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundStyle(themeManager.accentColor)
            Text(title.uppercased())
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Login

    private func authenticate() async {
        guard !isLoading else { return }
        if email.isEmpty || password.isEmpty {
            errorMessage = "enter_full_credentials".localized
            return
        }

        isLoading = true
        errorMessage = ""
        infoMessage = ""
        accountChrome.blocksDismiss = showTwoFactorField

        // Always try a silent (no-code) verification first. Only send the OTP once
        // Apple has already asked for it — avoids bouncing the keyboard / dismiss.
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldSendCode = showTwoFactorField && trimmedCode.count == 6
        if showTwoFactorField && !shouldSendCode {
            isLoading = false
            errorMessage = "enter_6digit_code_verify".localized
            focusedField = .code
            return
        }

        do {
            if shouldSendCode {
                // Silent password verification first; only send OTP if Apple still requires it.
                do {
                    try await appStore.loginAccount(email: email, password: password, code: nil)
                } catch let storeError as StoreError {
                    switch storeError {
                    case .codeRequired, .invalidVerificationCode:
                        try await appStore.loginAccount(email: email, password: password, code: trimmedCode)
                    default:
                        throw storeError
                    }
                }
            } else {
                try await appStore.loginAccount(email: email, password: password, code: nil)
            }
            SoundEffects.play(.success)
            isLoading = false
            accountChrome.blocksDismiss = false
            focusedField = nil
            resetLoginFields()
            // Stay open so the meshed signed-in panel is visible.
            accountChrome.panelShown = true
        } catch {
            SoundEffects.play(.error)
            isLoading = false
            if let storeError = error as? StoreError {
                switch storeError {
                case .invalidCredentials:
                    errorMessage = "wrong_credentials".localized
                    focusedField = .password
                case .codeRequired:
                    handleTwoFactorAuthRequired()
                case .invalidVerificationCode:
                    if !showTwoFactorField { handleTwoFactorAuthRequired() }
                    errorMessage = "store_err_invalid_code".localized
                    infoMessage = "two_factor_code_intro".localized
                    code = ""
                    focusedField = .code
                case .lockedAccount:
                    errorMessage = "account_locked".localized
                case .networkError:
                    errorMessage = "network_error_retry".localized
                case .authenticationFailed:
                    errorMessage = "auth_failed".localized
                case .invalidResponse:
                    errorMessage = "invalid_server_response".localized
                case .unknownError:
                    errorMessage = "unknown_error".localized
                default:
                    errorMessage = String(format: "auth_error".localized, storeError.localizedDescription)
                }
            } else {
                errorMessage = String(format: "auth_error".localized, error.localizedDescription)
            }
        }
    }

    private func updateKeyboardLift(from note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let screen = UIScreen.main.bounds
        let overlap = max(0, screen.maxY - frame.minY)
        // Lift just enough for the 2FA field on iPad; damp bounce with spring animation.
        let target = showTwoFactorField ? min(overlap * 0.55, 220) : min(overlap * 0.35, 140)
        withAnimation(.interpolatingSpring(stiffness: 260, damping: 28)) {
            keyboardLift = target
        }
    }

    private func handleTwoFactorAuthRequired() {
        errorMessage = ""
        withAnimation(.easeInOut(duration: 0.25)) {
            showTwoFactorField = true
            infoMessage = "two_factor_code_intro".localized
        }
        accountChrome.blocksDismiss = true
        accountChrome.panelShown = true
    }

    private func resetLoginFields() {
        email = ""
        password = ""
        code = ""
        showPassword = false
        showTwoFactorField = false
        errorMessage = ""
        infoMessage = ""
        accountChrome.blocksDismiss = false
    }

    // MARK: - Bits

    private func field(
        title: String,
        text: Binding<String>,
        placeholder: String,
        isSecure: Bool,
        keyboard: UIKeyboardType,
        contentType: UITextContentType? = nil,
        focus: AccountLoginField? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Group {
                if isSecure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                        .keyboardType(keyboard)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .textContentType(contentType)
            .font(.system(size: 14))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .applyAccountLoginFocus($focusedField, field: focus)
        }
    }

    private func flashCopied() {
        withAnimation { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation { copied = false }
        }
    }

    private func flag(country: String) -> String {
        let base: UInt32 = 127397
        var s = ""
        for v in country.uppercased().unicodeScalars {
            if let scalar = UnicodeScalar(base + v.value) {
                s.unicodeScalars.append(scalar)
            }
        }
        return s
    }

    private func countryName(_ code: String) -> String {
        LanguageManager.shared.locale.localizedString(forRegionCode: code) ?? code.uppercased()
    }
}

private enum AccountLoginField: Hashable {
    case email, password, code
}

private extension View {
    @ViewBuilder
    func applyAccountLoginFocus(
        _ focusedField: FocusState<AccountLoginField?>.Binding,
        field: AccountLoginField?
    ) -> some View {
        if let field {
            self.focused(focusedField, equals: field)
        } else {
            self
        }
    }
}
