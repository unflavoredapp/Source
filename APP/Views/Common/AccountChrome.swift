import SwiftUI
import UIKit

/// Toggles the UnL account dropdown from any chrome chip (AirShare `ZefvAccount.panelShown`).
@MainActor
final class AccountChromeController: ObservableObject {
    static let shared = AccountChromeController()
    @Published var panelShown = false
    /// When true (e.g. mid-2FA), tapping the dim scrim must not dismiss the panel.
    @Published var blocksDismiss = false
    @Published var presentInstallLog = false
    @Published var presentAppearance = false
    @Published var presentCertificates = false
    @Published var presentInstallMethod = false
    private init() {}

    func closeIfAllowed() {
        guard !blocksDismiss else { return }
        panelShown = false
    }
}

/// Compact UnL / Apple ID dropdown — sign-in lives here; local UnL details appear after Apple ID sign-in.
struct AccountDropdownPanel: View {
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared
    @ObservedObject private var history = SigningHistoryStore.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appStore: AppStore
    @ObservedObject private var accountChrome = AccountChromeController.shared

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

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(themeManager.accentColor)
                    .frame(height: 2)

                if isSignedIn {
                    signedInContent
                } else {
                    signInContent
                }
            }
        }
        .frame(width: 300)
        .frame(maxHeight: 520)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color(white: 0.10).opacity(0.94))
                )
        }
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

            // UnL license always visible under Apple ID login.
            localAccountBlock
                .padding(14)

            Divider().overlay(Color.white.opacity(0.12))

            signedOutUtilityActions
        }
    }

    private var signedOutUtilityActions: some View {
        VStack(spacing: 0) {
            Button {
                accountChrome.panelShown = false
                accountChrome.presentAppearance = true
            } label: {
                actionRow(
                    systemImage: "paintbrush.fill",
                    title: "settings_appearance_color".localized.uppercased(),
                    subtitle: "settings_appearance_hint".localized
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                accountChrome.panelShown = false
                accountChrome.presentCertificates = true
            } label: {
                actionRow(
                    systemImage: "checkmark.seal.fill",
                    title: "settings_signing_certificates".localized.uppercased(),
                    subtitle: "settings_signing_import_hint".localized
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                accountChrome.panelShown = false
                accountChrome.presentInstallMethod = true
            } label: {
                actionRow(
                    systemImage: "iphone.and.arrow.forward",
                    title: "install_method_title".localized.uppercased(),
                    subtitle: InstallMethod.current.subtitle
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Signed in (Apple ID + UnL meshed)

    @ViewBuilder
    private var signedInContent: some View {
        if let account = appStore.selectedAccount {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("apple_id".localized.uppercased())
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .kerning(1)
                            .foregroundStyle(.secondary)
                        Text(account.fullName.isEmpty ? account.email : account.fullName)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if !account.fullName.isEmpty {
                            Text(account.email)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(flag(country: account.countryCode) + "  " + countryName(account.countryCode))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                Divider().overlay(Color.white.opacity(0.12))

                localAccountBlock
            }
            .padding(14)

            Divider().overlay(Color.white.opacity(0.12))

            signedInActions
        }
    }

    private var signedInActions: some View {
        VStack(spacing: 0) {
            Button {
                accountChrome.panelShown = false
                accountChrome.presentInstallLog = true
            } label: {
                actionRow(
                    systemImage: "list.bullet.rectangle",
                    title: "INSTALL LOG",
                    subtitle: "Full UnL fingerprint details"
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                showAccountSheet = true
            } label: {
                actionRow(
                    systemImage: "person.crop.circle",
                    title: "apple_id".localized.uppercased(),
                    subtitle: "apple_id_more_storefronts_hint".localized
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                accountChrome.panelShown = false
                accountChrome.presentAppearance = true
            } label: {
                actionRow(
                    systemImage: "paintbrush.fill",
                    title: "settings_appearance_color".localized.uppercased(),
                    subtitle: "settings_appearance_hint".localized
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                accountChrome.panelShown = false
                accountChrome.presentCertificates = true
            } label: {
                actionRow(
                    systemImage: "checkmark.seal.fill",
                    title: "settings_signing_certificates".localized.uppercased(),
                    subtitle: "settings_signing_import_hint".localized
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                accountChrome.panelShown = false
                accountChrome.presentInstallMethod = true
            } label: {
                actionRow(
                    systemImage: "iphone.and.arrow.forward",
                    title: "install_method_title".localized.uppercased(),
                    subtitle: InstallMethod.current.subtitle
                )
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                SoundEffects.play(.dismiss)
                appStore.logoutAccount()
                resetLoginFields()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                        .frame(width: 22)
                    Text("sign_out".localized.uppercased())
                        .font(.system(size: 13, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.red)
                    Spacer()
                }
                .padding(14)
            }
            .buttonStyle(.plain)
        }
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

    private var localAccountBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LOCAL ACCOUNT")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .kerning(1)
                        .foregroundStyle(.secondary)
                    Text(fingerprint.code)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(themeManager.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 8)
                if fingerprint.privilege != .standard {
                    Text(fingerprint.privilege.title.uppercased())
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundStyle(fingerprint.privilege.titleColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(fingerprint.privilege.titleColor.opacity(0.14))
                        .overlay(Capsule().stroke(fingerprint.privilege.titleColor.opacity(0.55), lineWidth: 1))
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                Button {
                    fingerprint.copyCode()
                    flashCopied()
                } label: {
                    Label(copied ? "unl_copied".localized : "unl_copy_code".localized, systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(themeManager.accentColor)

                Button {
                    Task {
                        refreshing = true
                        await fingerprint.refreshPrivilegeFromServer()
                        refreshing = false
                    }
                } label: {
                    if refreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(refreshing)
            }

            VStack(alignment: .leading, spacing: 6) {
                row("DEVICE", fingerprint.log.deviceModel)
                row("iOS", fingerprint.log.systemVersion)
                row("BUNDLE", fingerprint.log.bundleID)
            }

            HStack {
                stat("\(signsToday)", "today")
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 30)
                stat("\(history.records.count)", "total")
            }
        }
    }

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

    private func actionRow(systemImage: String, title: String, subtitle: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(themeManager.accentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.white)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .padding(14)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundStyle(themeManager.accentColor)
            Text(title.uppercased())
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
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
