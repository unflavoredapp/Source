import Foundation
import SwiftUI
import Combine

@MainActor
class AppStore: ObservableObject {

    static let this = AppStore()

    private static let selectedIndexDefaultsKey = "ipatool.swift.selectedAccountIndex"

    @Published var savedAccounts: [Account] = []

    @Published var selectedAccount: Account? = nil

    @Published var selectedAccountIndex: Int = 0

    /// Last successful silent password reauth per email (avoid hammering Apple mid-queue).
    private var lastSilentReauthAt: [String: Date] = [:]
    private let silentReauthCooldown: TimeInterval = 90
    /// Emails whose Store passwordToken was rejected mid-flight — force reauth next time.
    private var invalidatedEmails: Set<String> = []

    private init() {
        loadAccounts()
        Task { await restoreSessionIfNeeded() }
    }

    /// Call when purchase/download returns `passwordTokenExpired` so the warm cookie path cannot reuse a dead token.
    func markStoreSessionInvalid(for email: String? = nil) {
        let key = (email ?? selectedAccount?.email)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        guard !key.isEmpty else { return }
        invalidatedEmails.insert(key)
        lastSilentReauthAt.removeValue(forKey: email ?? selectedAccount?.email ?? key)
    }

    private func loadAccounts() {

        let allAccounts = AuthenticationManager.shared.loadAllSavedAccounts()
        savedAccounts = allAccounts

        if !allAccounts.isEmpty {
            let storedIndex = UserDefaults.standard.integer(forKey: Self.selectedIndexDefaultsKey)
            let safeIndex = (storedIndex >= 0 && storedIndex < allAccounts.count) ? storedIndex : 0
            selectedAccount = allAccounts[safeIndex]
            selectedAccountIndex = safeIndex
        } else {
            selectedAccount = nil
            selectedAccountIndex = 0
            UserDefaults.standard.removeObject(forKey: Self.selectedIndexDefaultsKey)
        }
    }

    func persistSelectedIndex() {
        if savedAccounts.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.selectedIndexDefaultsKey)
        } else {
            UserDefaults.standard.set(selectedAccountIndex, forKey: Self.selectedIndexDefaultsKey)
        }
    }

    private func restoreSessionIfNeeded() async {
        guard let account = selectedAccount else { return }
        AuthenticationManager.shared.hydrateCookies(for: account)
        let isValid = await AuthenticationManager.shared.validateAccount(account)
        if isValid {
            let refreshed = AuthenticationManager.shared.refreshCookies(for: account)
            selectedAccount = refreshed
            if let idx = savedAccounts.firstIndex(where: { $0.email == refreshed.email }) {
                savedAccounts[idx] = refreshed
            }
            try? AuthenticationManager.shared.saveAllAccounts(savedAccounts)
            _ = SessionManager.shared
            return
        }
        // Cookie jar empty / stale — silent password reauth. Never delete the account for this.
        if let refreshed = try? await ensureFreshStoreSession(force: true) {
            selectedAccount = refreshed
            _ = SessionManager.shared
            return
        }
        // Keep the saved account; UI may prompt for interactive sign-in if Apple needs 2FA.
        NotificationCenter.default.post(name: .sessionInvalid, object: nil)
        _ = SessionManager.shared
    }

    func loginAccount(email: String, password: String, code: String?) async throws {
        let account: Account
        if let c = code, !c.isEmpty {

            account = try await AuthenticationManager.shared.authenticateWith2FA(
                email: email,
                password: password,
                code: c
            )
        } else {
            account = try await AuthenticationManager.shared.authenticate(
                email: email,
                password: password,
                mfa: nil
            )
        }

        if let existingIndex = savedAccounts.firstIndex(where: { $0.email == account.email }) {
            savedAccounts[existingIndex] = account
            selectedAccountIndex = existingIndex
        } else {
            savedAccounts.append(account)
            selectedAccountIndex = savedAccounts.count - 1
        }
        // Capture cookies from the auth response jar onto the saved account.
        let withCookies = AuthenticationManager.shared.refreshCookies(for: account)
        if let idx = savedAccounts.firstIndex(where: { $0.email == withCookies.email }) {
            savedAccounts[idx] = withCookies
        }
        selectedAccount = withCookies
        persistSelectedIndex()
        StoreRequest.shared.savePassword(password, for: withCookies.email)
        try? AuthenticationManager.shared.saveAllAccounts(savedAccounts)
        SessionManager.shared.resetSessionState()
        // After Apple ID login: link this email to the already-registered AS License.
        Task { @MainActor in
            _ = await InstallFingerprintStore.shared.bindAppleID(
                withCookies.email,
                appleName: withCookies.fullName,
                firstName: withCookies.firstName,
                lastName: withCookies.lastName
            )
        }
    }

    func logoutAccount() {
        guard let currentAccount = selectedAccount else { return }
        deleteAccount(currentAccount)
    }

    func deleteAccount(_ account: Account) {
        let email = account.email
        let dsid = account.dsPersonId
        if let index = savedAccounts.firstIndex(where: { $0.email == email }) {
            savedAccounts.remove(at: index)

            if savedAccounts.isEmpty {
                selectedAccount = nil
                selectedAccountIndex = 0
            } else {
                selectedAccountIndex = min(index, savedAccounts.count - 1)
                selectedAccount = savedAccounts[selectedAccountIndex]
            }
        }
        // Drop all cached store credentials for this Apple ID so the next sign-in
        // is a fresh Configurator auth (can surface 2FA) instead of a silent token reuse.
        StoreRequest.shared.clearPassword(for: email)
        AuthCookieCache.shared.clear(dsid: dsid)
        AuthCookieCache.clearPersistedCookie(for: dsid)
        AccountPodCache.shared.clear(dsid: dsid)
        lastSilentReauthAt.removeValue(forKey: email)
        AuthenticationManager.shared.resetAuthSession()
        try? AuthenticationManager.shared.saveAllAccounts(savedAccounts)
        persistSelectedIndex()
    }

    func refreshAccount() {
        loadAccounts()
        objectWillChange.send()
    }

    func switchToAccount(at index: Int) {
        guard index >= 0 && index < savedAccounts.count else { return }
        selectedAccountIndex = index
        let account = savedAccounts[index]
        selectedAccount = account
        persistSelectedIndex()
        let email = account.email
        Task {
            await restoreSessionIfNeeded()
            await InstallFingerprintStore.shared.bindAppleID(
                email,
                appleName: account.fullName,
                firstName: account.firstName,
                lastName: account.lastName
            )
        }
    }

    func switchToAccount(_ account: Account) {
        if let index = savedAccounts.firstIndex(where: { $0.email == account.email }) {
            switchToAccount(at: index)
        }
    }

    /// Prefer an Apple ID whose storefront matches `countryCode` (e.g. before App Store fetch).
    @discardableResult
    func selectAccountMatching(countryCode: String) -> Bool {
        let want = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !want.isEmpty else { return false }
        guard let index = savedAccounts.firstIndex(where: {
            $0.countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == want
        }) else {
            return false
        }
        if index != selectedAccountIndex {
            switchToAccount(at: index)
        } else {
            let account = savedAccounts[index]
            Task { @MainActor in
                await InstallFingerprintStore.shared.bindAppleID(
                    account.email,
                    appleName: account.fullName,
                    firstName: account.firstName,
                    lastName: account.lastName
                )
            }
        }
        return true
    }

    /// Next saved account after the current one (for autonomous storefront retry).
    func nextAccountAfterSelected() -> Account? {
        guard savedAccounts.count > 1 else { return nil }
        let next = (selectedAccountIndex + 1) % savedAccounts.count
        return savedAccounts[next]
    }

    /// All accounts other than the currently selected one.
    func otherAccounts() -> [Account] {
        guard let selected = selectedAccount else { return savedAccounts }
        return savedAccounts.filter { $0.email.caseInsensitiveCompare(selected.email) != .orderedSame }
    }

    func updateAccount(_ account: Account) {
        selectedAccount = account
        if let index = savedAccounts.firstIndex(where: { $0.email == account.email }) {
            savedAccounts[index] = account
        }
        try? AuthenticationManager.shared.saveAllAccounts(savedAccounts)
        persistSelectedIndex()
    }

    func refreshCurrentAccount() async throws {
        guard let account = selectedAccount else {
            return
        }

        AuthenticationManager.shared.hydrateCookies(for: account)

        if await AuthenticationManager.shared.validateAccount(account) {
            let updatedAccount = AuthenticationManager.shared.refreshCookies(for: account)
            selectedAccount = updatedAccount
            if let idx = savedAccounts.firstIndex(where: { $0.email == updatedAccount.email }) {
                savedAccounts[idx] = updatedAccount
            }
            try? AuthenticationManager.shared.saveAllAccounts(savedAccounts)
            persistSelectedIndex()
        } else {
            // Prefer silent password re-login over logging the user out.
            if let refreshed = try? await ensureFreshStoreSession(force: true) {
                selectedAccount = refreshed
                return
            }
            // Keep account on disk — don't force logout when silent reauth needs 2FA.
            NotificationCenter.default.post(name: .sessionInvalid, object: nil)
        }
    }

    /// Re-login with the saved password (no 2FA when this device is still trusted).
    /// Call before each App Store fetch so passwordToken / cookies stay fresh.
    /// When `force` is false and live apple.com cookies remain, skips password reauth.
    @discardableResult
    func ensureFreshStoreSession(force: Bool = false) async throws -> Account {
        try await ensureFreshStoreSessionResult(force: force).account
    }

    /// Same as `ensureFreshStoreSession`, plus whether a password reauth actually ran.
    func ensureFreshStoreSessionResult(force: Bool = false) async throws -> (account: Account, didReauthenticate: Bool) {
        guard let account = selectedAccount else {
            throw StoreError.authenticationFailedWithDetails("session_err_no_account".localized)
        }
        let email = account.email
        let emailKey = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mustRefresh = force || invalidatedEmails.contains(emailKey)
        let tokenOK = !account.passwordToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // Warm path — reuse live cookies / recent reauth instead of hitting Apple every fetch.
        // Skip when this email was marked invalid after passwordTokenExpired.
        if !mustRefresh {
            AuthenticationManager.shared.hydrateCookies(for: account)
            if tokenOK, AuthenticationManager.shared.hasLiveAppleCookies() {
                return (account, false)
            }
            if let last = lastSilentReauthAt[email],
               Date().timeIntervalSince(last) < silentReauthCooldown {
                AuthenticationManager.shared.hydrateCookies(for: account)
                return (account, false)
            }
        }

        guard let password = StoreRequest.shared.storedPassword(for: account.email), !password.isEmpty else {
            AuthenticationManager.shared.hydrateCookies(for: account)
            if !mustRefresh, await AuthenticationManager.shared.validateAccount(account) {
                return (account, false)
            }
            throw StoreError.authenticationFailedWithDetails("session_err_expired".localized)
        }

        do {
            let fresh = try await AuthenticationManager.shared.reauthenticate(
                email: email,
                password: password
            )
            updateAccount(fresh)
            selectedAccount = fresh
            invalidatedEmails.remove(emailKey)
            lastSilentReauthAt[email] = Date()
            NotificationCenter.default.post(name: .accountStoreTokensRefreshed, object: fresh)
            return (fresh, true)
        } catch let error as StoreError {
            // codeRequired means Apple wants a new 2FA — cannot silent-refresh.
            throw error
        } catch {
            throw StoreError.authenticationFailedWithDetails(
                (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            )
        }
    }

    func setCurrentAccountCookies() {
        guard let account = selectedAccount else {
            return
        }
        AuthenticationManager.shared.setCookies(account.cookies)
    }

    var currentAccountRegion: String {
        return selectedAccount?.countryCode ?? ""
    }

    /// Country code for iTunes/App Store fetch from the signed-in session.
    /// Call `activateStorefrontMatchingInput` first when the input includes a storefront country.
    var sessionStorefrontCountry: String {
        if let cc = selectedAccount?.countryCode.trimmingCharacters(in: .whitespacesAndNewlines),
           !cc.isEmpty {
            return cc.uppercased()
        }
        if let storeFront = selectedAccount?.storeResponse.storeFront,
           !storeFront.isEmpty {
            let code = storeFront.components(separatedBy: CharacterSet(charactersIn: "-,")).first ?? storeFront
            if let mapped = Apple.storeFrontCountryMap[code] {
                return mapped.uppercased()
            }
        }
        return "US"
    }

    /// Full `X-Apple-Store-Front` value from the signed-in session when present.
    var sessionStoreFrontHeader: String {
        let sf = selectedAccount?.storeResponse.storeFront
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !sf.isEmpty { return sf }
        let cc = sessionStorefrontCountry
        return "\(Apple.storeFrontCodeMap[cc] ?? "143441")-1,34"
    }

    var allAccountRegions: [String] {
        return savedAccounts.map { $0.countryCode }
    }

    /// Unique ISO country codes from every signed-in Apple ID (active storefront first).
    var loggedInStorefrontCountries: [String] {
        var seen = Set<String>()
        var codes: [String] = []
        for account in savedAccounts {
            let cc = account.countryCode
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            guard cc.count == 2, seen.insert(cc).inserted else { continue }
            codes.append(cc)
        }
        let active = sessionStorefrontCountry
        return codes.sorted { lhs, rhs in
            if lhs == active { return true }
            if rhs == active { return false }
            return lhs < rhs
        }
    }

    /// Compact “🇺🇸 US · 🇬🇧 GB” label for chrome / search strips.
    var loggedInStorefrontsSummary: String {
        let codes = loggedInStorefrontCountries
        guard !codes.isEmpty else { return "" }
        return codes
            .map { "\(CountryHelpers.flag(country: $0)) \($0)" }
            .joined(separator: " · ")
    }

    var hasMultipleAccounts: Bool {
        return savedAccounts.count > 1
    }

    var hasMultipleStorefronts: Bool {
        loggedInStorefrontCountries.count > 1
    }

    /// Switch to a signed-in Apple ID for `countryCode` when one exists.
    @discardableResult
    func activateStorefrontIfAvailable(countryCode: String?) -> Bool {
        guard let raw = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return false }
        let code = raw.uppercased()
        guard loggedInStorefrontCountries.contains(code) else { return false }
        return selectAccountMatching(countryCode: code)
    }

    /// Prefer a link’s country when that storefront is covered by a signed-in Apple ID.
    @discardableResult
    func activateStorefrontMatchingInput(_ input: String) -> Bool {
        activateStorefrontIfAvailable(countryCode: AppStoreLink.extractCountryCode(from: input))
    }

    /// Storefronts available for search/lookup from signed-in Apple IDs (active first).
    var searchStorefrontCountries: [String] {
        let loggedIn = loggedInStorefrontCountries
        if !loggedIn.isEmpty { return loggedIn }
        let session = sessionStorefrontCountry
        return session.isEmpty ? ["US"] : [session]
    }
}

/// Parses App Store / iTunes links and raw adam IDs for session-storefront lookup.
enum AppStoreLink {
    static func extractAdamID(from input: String) -> Int? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = Int(trimmed), id > 0 { return id }
        if let regex = try? NSRegularExpression(pattern: #"/id(\d+)"#),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let range = Range(match.range(at: 1), in: trimmed) {
            return Int(trimmed[range])
        }
        return nil
    }

    /// ISO country from App Store / iTunes URLs (`/gb/app/…`, `?country=jp`).
    static func extractCountryCode(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let patterns = [
            #"(?:apps\.apple\.com|itunes\.apple\.com)/([a-z]{2})(?:/|$|\?)"#,
            #"[?&](?:country|gl)=([a-z]{2})\b"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            guard let match = regex.firstMatch(in: trimmed, range: range),
                  let codeRange = Range(match.range(at: 1), in: trimmed) else {
                continue
            }
            let code = String(trimmed[codeRange]).uppercased()
            guard code.count == 2,
                  code.unicodeScalars.allSatisfy({ CharacterSet.uppercaseLetters.contains($0) }) else {
                continue
            }
            return code
        }
        return nil
    }

    static func looksLikeStoreURL(_ input: String) -> Bool {
        let lower = input.lowercased()
        return lower.contains("apps.apple.com") || lower.contains("itunes.apple.com") || lower.contains("itms-apps://")
    }
}
