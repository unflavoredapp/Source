import SwiftUI
import SafariServices

/// Create Free Apple ID → Apple’s official create/verify flow → existing Add Apple ID sign-in.
/// New accounts are saved through `AppStore.loginAccount` / AuthenticationManager and appear under Switch Account.
struct CreateFreeAppleIDView: View {
    @EnvironmentObject private var appStore: AppStore
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    /// When true (chrome dropdown), finish by returning to the open Apple ID panel instead of full-screen Add Account.
    var prefersExternalSignIn: Bool = false

    @State private var selectedCountry = (Locale.current.region?.identifier ?? "US").uppercased()
    @State private var showSafari = false
    @State private var showAddAccount = false
    @State private var accountsBeforeSignIn = 0
    @State private var openedCreateFlow = false

    private var accent: Color { themeManager.accentColor }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }
    private var hairline: Color { Color.primary.opacity(0.08) }

    private static let storefrontCountries: [String] = [
        "US", "CA", "GB", "IE", "AU", "NZ",
        "DE", "FR", "IT", "ES", "NL", "BE", "AT", "CH", "SE", "NO", "DK", "FI", "PL",
        "JP", "KR", "CN", "HK", "TW", "SG", "MY", "TH", "VN", "ID", "PH", "IN",
        "BR", "MX", "AR", "CL", "CO", "AE", "SA", "TR", "IL", "ZA", "EG", "RU", "UA",
    ]

    /// Official Apple Account creation URL with locale matching the selected storefront country.
    private var createURL: URL {
        var components = URLComponents(string: "https://account.apple.com/account")!
        components.queryItems = [
            URLQueryItem(name: "locale", value: Self.localeIdentifier(for: selectedCountry)),
        ]
        return components.url ?? URL(string: "https://account.apple.com/account")!
    }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    countryCard
                    stepsCard
                    primaryButton
                    if openedCreateFlow {
                        continueSignInButton
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(themeManager.backgroundColor.ignoresSafeArea())
            .navigationTitle("create_free_apple_id".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("cancel".localized) { dismiss() }
                        .foregroundStyle(accent)
                }
            }
            .fullScreenCover(isPresented: $showSafari, onDismiss: {
                // After create + verification on Apple’s site, return to existing Add Apple ID flow.
                openedCreateFlow = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    presentAddAccount()
                }
            }) {
                SafariWebView(url: createURL, isPresented: $showSafari)
            }
            .fullScreenCover(isPresented: $showAddAccount, onDismiss: {
                // loginAccount already persisted the session; if a new ID was added, show Switch Account.
                if appStore.savedAccounts.count > accountsBeforeSignIn {
                    SoundEffects.play(.rise)
                    dismiss()
                }
            }) {
                AddAccountView()
                    .environmentObject(appStore)
                    .environmentObject(themeManager)
            }
        }
        .navigationViewStyle(.stack)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("create_free_apple_id_title".localized)
                .font(.system(size: 22, weight: .bold))
            Text("create_free_apple_id_subtitle".localized)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private var countryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("create_free_apple_id_storefront".localized)
                .font(.system(size: 15, weight: .bold))
            Text("create_free_apple_id_storefront_hint".localized)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Picker("create_free_apple_id_storefront".localized, selection: $selectedCountry) {
                ForEach(Self.storefrontCountries, id: \.self) { code in
                    Text("\(flag(code))  \(RegionNames.localizedName(for: code))")
                        .tag(code)
                }
            }
            .pickerStyle(.menu)
            .tint(accent)

            HStack(spacing: 8) {
                Text(flag(selectedCountry))
                    .font(.system(size: 22))
                VStack(alignment: .leading, spacing: 2) {
                    Text(RegionNames.localizedName(for: selectedCountry))
                        .font(.system(size: 15, weight: .semibold))
                    Text(String(format: "create_free_apple_id_country_code".localized, selectedCountry))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panel)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(hairline, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("create_free_apple_id_steps_title".localized)
                .font(.system(size: 15, weight: .bold))
            step(1, String(format: "create_free_apple_id_step_country".localized, RegionNames.localizedName(for: selectedCountry)))
            step(2, "create_free_apple_id_step_apple".localized)
            step(3, "create_free_apple_id_step_verify".localized)
            step(4, "create_free_apple_id_step_signin".localized)
            step(5, "create_free_apple_id_step_switch".localized)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panel)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(hairline, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(accent))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var primaryButton: some View {
        Button {
            UserDefaults.standard.set(selectedCountry, forKey: "createFreeAppleIDPreferredCountry")
            showSafari = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "safari")
                Text("create_free_apple_id_open".localized)
                    .fontWeight(.bold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(accent)
            .foregroundStyle(.black)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var continueSignInButton: some View {
        Button {
            presentAddAccount()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "person.badge.plus")
                Text("create_free_apple_id_sign_in".localized)
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(panel)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func presentAddAccount() {
        if prefersExternalSignIn {
            dismiss()
            AccountChromeController.shared.panelShown = true
            return
        }
        accountsBeforeSignIn = appStore.savedAccounts.count
        showAddAccount = true
    }

    private func flag(_ country: String) -> String {
        let base: UInt32 = 127397
        var s = ""
        for v in country.uppercased().unicodeScalars {
            if let scalar = UnicodeScalar(base + v.value) {
                s.unicodeScalars.append(scalar)
            }
        }
        return s
    }

    /// BCP-47 locale Apple’s create page accepts for country/region defaults.
    private static func localeIdentifier(for country: String) -> String {
        let cc = country.uppercased()
        let languageByCountry: [String: String] = [
            "US": "en", "CA": "en", "GB": "en", "IE": "en", "AU": "en", "NZ": "en",
            "DE": "de", "AT": "de", "CH": "de",
            "FR": "fr", "BE": "fr",
            "IT": "it", "ES": "es", "NL": "nl", "SE": "sv", "NO": "nb", "DK": "da", "FI": "fi", "PL": "pl",
            "JP": "ja", "KR": "ko", "CN": "zh-CN", "HK": "zh-HK", "TW": "zh-TW",
            "SG": "en", "MY": "en", "TH": "th", "VN": "vi", "ID": "id", "PH": "en", "IN": "en",
            "BR": "pt-BR", "MX": "es", "AR": "es", "CL": "es", "CO": "es",
            "AE": "ar", "SA": "ar", "TR": "tr", "IL": "he", "ZA": "en", "EG": "ar", "RU": "ru", "UA": "uk",
        ]
        let lang = languageByCountry[cc] ?? "en"
        if lang.contains("-") { return lang }
        return "\(lang)_\(cc)"
    }
}
