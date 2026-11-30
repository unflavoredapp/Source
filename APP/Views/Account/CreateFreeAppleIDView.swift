import SwiftUI
import SafariServices

/// Guided flow to create a free Apple ID for App Store fetch (often a different storefront),
/// then sign it in so it can be switched for retrieval.
struct CreateFreeAppleIDView: View {
    @EnvironmentObject private var appStore: AppStore
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCountry = (Locale.current.region?.identifier ?? "US").uppercased()
    @State private var showSafari = false
    @State private var showAddAccount = false
    @State private var tipExpanded = true

    private var accent: Color { themeManager.accentColor }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }
    private var hairline: Color { Color.primary.opacity(0.08) }

    /// Common App Store countries for free-ID storefront picking.
    private static let storefrontCountries: [String] = [
        "US", "CA", "GB", "IE", "AU", "NZ",
        "DE", "FR", "IT", "ES", "NL", "BE", "AT", "CH", "SE", "NO", "DK", "FI", "PL",
        "JP", "KR", "CN", "HK", "TW", "SG", "MY", "TH", "VN", "ID", "PH", "IN",
        "BR", "MX", "AR", "CL", "CO", "AE", "SA", "TR", "IL", "ZA", "EG", "RU", "UA",
    ]

    private var createURL: URL {
        // Official Apple ID creation page. Country is chosen during Apple's signup;
        // we surface the target storefront so users pick the matching country there.
        URL(string: "https://account.apple.com/account")!
    }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    whyCard
                    countryCard
                    stepsCard
                    openCreateButton
                    signInButton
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
            .sheet(isPresented: $showSafari) {
                SafariWebView(url: createURL, isPresented: $showSafari)
            }
            .fullScreenCover(isPresented: $showAddAccount) {
                AddAccountView()
                    .environmentObject(appStore)
                    .environmentObject(themeManager)
            }
            .onChangeCompat(of: showAddAccount) { open in
                // After signing in the new ID, close this guide so Switch Account is visible.
                if !open, appStore.savedAccounts.count > 1 {
                    dismiss()
                }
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

    private var whyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { tipExpanded.toggle() }
            } label: {
                HStack {
                    Image(systemName: "lightbulb.fill")
                        .foregroundStyle(accent)
                    Text("create_free_apple_id_why_title".localized)
                        .font(.system(size: 15, weight: .bold))
                    Spacer()
                    Image(systemName: tipExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if tipExpanded {
                Text("create_free_apple_id_why_body".localized)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
            step(1, "create_free_apple_id_step1".localized)
            step(2, String(format: "create_free_apple_id_step2".localized, RegionNames.localizedName(for: selectedCountry)))
            step(3, "create_free_apple_id_step3".localized)
            step(4, "create_free_apple_id_step4".localized)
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

    private var openCreateButton: some View {
        Button {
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

    private var signInButton: some View {
        Button {
            showAddAccount = true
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
}
