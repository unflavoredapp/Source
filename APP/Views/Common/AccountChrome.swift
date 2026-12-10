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
        .onChangeCompat(of: showTwoFactorField) { active in
            accountChrome.blocksDismiss = active
        }
        .onDisappear {
            accountChrome.blocksDismiss = false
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
            if dropdownAppearance.tintOpacity > 0.01 {
                shape.fill(dropdownAppearance.tintColor)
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
                    keyboard: .emailAddress
                )

                HStack(alignment: .bottom, spacing: 8) {
                    field(
                        title: "password".localized,
                        text: $password,
                        placeholder: "enter_password".localized,
                        isSecure: !showPassword,
                        keyboard: .default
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
                        keyboard: .numberPad
                    )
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
            VStack(spacing: 10) {
                signedInHeader(account)

                HStack(alignment: .top, spacing: 8) {
                    roleCard
                    deviceCard(account)
                }

                unlCodeBar

                HStack(spacing: 0) {
                    compactStat("\(signsToday)", "today")
                    Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1, height: 22)
                    compactStat("\(history.records.count)", "total")
                }
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )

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
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.08))
                Image("AppLogo")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .frame(width: 40, height: 40)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))

            VStack(alignment: .leading, spacing: 2) {
                Text(account.fullName.isEmpty ? account.email : account.fullName)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Button {
                    showAccountSheet = true
                } label: {
                    Text(account.fullName.isEmpty
                         ? (flag(country: account.countryCode) + " " + countryName(account.countryCode))
                         : account.email)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(themeManager.accentColor)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 6)

            Button {
                SoundEffects.play(.dismiss)
                appStore.logoutAccount()
                resetLoginFields()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 12, weight: .bold))
                    Text("sign_out".localized)
                        .font(.system(size: 8, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    LinearGradient(
                        colors: [Color.orange, Color.red.opacity(0.92)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("sign_out".localized)
        }
    }

    private var roleCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("unl_role_current".localized)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            Text(fingerprint.privilege.title)
                .font(.system(size: roleCardFontSize, weight: .heavy, design: .monospaced))
                .foregroundStyle(fingerprint.privilege.titleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(fingerprint.privilege.titleColor.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(fingerprint.privilege.titleColor.opacity(0.45), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            UnLPremiumCountdown(compact: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelTile)
    }

    /// Longer roles (e.g. Administration) start smaller so the full word fits on one line.
    private var roleCardFontSize: CGFloat {
        let count = fingerprint.privilege.title.count
        if count > 12 { return 9 }
        if count > 8 { return 10 }
        if count > 5 { return 11 }
        return 12
    }

    private func deviceCard(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("DEVICE")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            compactChip(fingerprint.log.deviceModel)
            compactChip("iOS " + fingerprint.log.systemVersion)
            compactChip(flag(country: account.countryCode) + " " + account.countryCode.uppercased())
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelTile)
    }

    private var unlCodeBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "barcode")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(themeManager.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(fingerprint.code)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(copied ? "unl_copied".localized : "unl_copy_code".localized)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                fingerprint.copyCode()
                flashCopied()
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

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
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(refreshing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(themeManager.accentColor.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(themeManager.accentColor.opacity(0.45), lineWidth: 1)
                )
        )
    }

    private var signedInActionGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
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
            gridTile(systemImage: "gearshape.fill", title: "tab_settings".localized.uppercased(), tint: .pink) {
                accountChrome.panelShown = false
                TabRouter.shared.requested = .settings
            }
        }
    }

    private func gridTile(systemImage: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        gridTileBody(title: title, action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func gridTile(assetImage: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        gridTileBody(title: title, action: action) {
            Image(assetImage)
                .resizable()
                .scaledToFit()
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint.opacity(0.35), lineWidth: 1)
                )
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
            .padding(.vertical, 10)
            .background(panelTile)
        }
        .buttonStyle(.plain)
    }

    private var panelTile: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.white.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            )
    }

    private func compactChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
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
        if showTwoFactorField && code.count != 6 {
            errorMessage = "enter_6digit_code_verify".localized
            return
        }

        isLoading = true
        errorMessage = ""
        infoMessage = ""
        accountChrome.blocksDismiss = showTwoFactorField

        do {
            try await appStore.loginAccount(
                email: email,
                password: password,
                code: showTwoFactorField ? code : nil
            )
            SoundEffects.play(.success)
            isLoading = false
            accountChrome.blocksDismiss = false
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
                case .codeRequired:
                    handleTwoFactorAuthRequired()
                case .invalidVerificationCode:
                    if !showTwoFactorField { handleTwoFactorAuthRequired() }
                    errorMessage = "store_err_invalid_code".localized
                    infoMessage = "two_factor_code_intro".localized
                    code = ""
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
        keyboard: UIKeyboardType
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
            .font(.system(size: 14))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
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
