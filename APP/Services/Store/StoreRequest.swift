import Foundation

final class AuthCookieCache {
    static let shared = AuthCookieCache()
    private let lock = NSLock()
    private var storage: [String: [String]] = [:]
    func set(dsid: String, cookies: [String]) { lock.lock(); defer { lock.unlock() }; storage[dsid] = cookies }
    func get(dsid: String) -> [String] { lock.lock(); defer { lock.unlock() }; return storage[dsid] ?? [] }
    func clear(dsid: String) { lock.lock(); storage.removeValue(forKey: dsid); lock.unlock() }

    static func persistedCookie(for dsid: String) -> String? {
        let key = "ipadn_cookie_\(dsid)"
        if let value = SecureKeyValueStore.value(forKey: key) { return value }
        if let legacy = UserDefaults.standard.string(forKey: key) {
            SecureKeyValueStore.setValue(legacy, forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
            return legacy
        }
        return nil
    }

    static func persistCookie(_ cookie: String, for dsid: String) {
        guard !cookie.isEmpty else { return }
        SecureKeyValueStore.setValue(cookie, forKey: "ipadn_cookie_\(dsid)")
        UserDefaults.standard.removeObject(forKey: "ipadn_cookie_\(dsid)")
    }

    static func clearPersistedCookie(for dsid: String) {
        guard !dsid.isEmpty else { return }
        SecureKeyValueStore.setValue(nil, forKey: "ipadn_cookie_\(dsid)")
        UserDefaults.standard.removeObject(forKey: "ipadn_cookie_\(dsid)")
    }
}

final class GUIDCache {
    static let shared = GUIDCache()
    private let lock = NSLock()
    private var cached: String?

    /// Same stable GUID as Mac StoreAgent unwrap (`MachineIdentityProvider`).
    /// Never invent a second identity — AppleAuth requires download guid == unwrap hardware.
    func get() -> String {
        lock.lock()
        let hit = cached
        lock.unlock()
        if let hit, MachineIdentityProvider.isValidGUID(hit) { return hit }
        guard let guid = try? MachineIdentityProvider.resolve().guid,
              MachineIdentityProvider.isValidGUID(guid) else {
            return ""
        }
        lock.lock()
        cached = guid
        lock.unlock()
        return guid
    }

    /// Drop a stale in-memory hit so the next `get()` re-reads the persisted binding.
    func invalidate() {
        lock.lock()
        cached = nil
        lock.unlock()
    }
}

@MainActor
class StoreRequest {
    static let shared = StoreRequest()
    private init() {}

    private let bagManager = BagManager.shared

    private var baseURL: String { bagManager.downloadURL }
    private var buyBaseURL: String { bagManager.buyURL }

    func currentGUID() -> String { GUIDCache.shared.get() }

    func commerceUserAgent() -> String {
        "Configurator/2.17 (Macintosh; OS X 15.2; 24C5089c) AppleWebKit/0620.1.16.11.6"
    }

    /// Mac-oriented UA used for hand-rolled Mac DownloadDispatch requests.
    func macCommerceUserAgent() -> String {
        "MacAppStore/3.0 (Macintosh; OS X 14.0; 23A344) AppleWebKit/605.1.15"
    }

    /// apple-auth `acquire_free` serial: `54c8b0a988` + hardware bytes [2..<6], base64.
    private func acquireSerialNumber() -> String {
        guard let identity = try? MachineIdentityProvider.resolve(),
              identity.machineID.count == 6 else {
            return "0"
        }
        var bytes = Data([0x54, 0xC8, 0xB0, 0xA9, 0x88])
        bytes.append(identity.machineID.subdata(in: 2..<6))
        return bytes.base64EncodedString()
    }

    func savePassword(_ password: String, for email: String) {
        let defaultsKey = "store_password_\(email)"
        let legacy = UserDefaults.standard.string(forKey: defaultsKey)
        SecureKeyValueStore.setValue(password, forKey: "store_password_\(email)")
        if legacy != nil { UserDefaults.standard.removeObject(forKey: defaultsKey) }
    }
    func clearPassword(for email: String) {
        SecureKeyValueStore.setValue(nil, forKey: "store_password_\(email)")
        UserDefaults.standard.removeObject(forKey: "store_password_\(email)")
    }
    func storedPassword(for email: String) -> String? {
        let value = SecureKeyValueStore.value(forKey: "store_password_\(email)")
        if value == nil {
            if let legacy = UserDefaults.standard.string(forKey: "store_password_\(email)") {
                SecureKeyValueStore.setValue(legacy, forKey: "store_password_\(email)")
                UserDefaults.standard.removeObject(forKey: "store_password_\(email)")
                return legacy
            }
        }
        return value
    }

    private func send(operation: String, path: String, query: String,
                      body: [String: Any], account: Account? = nil) async throws -> [String: Any] {
        var acct = account
        if let a = acct, !a.email.isEmpty {
            let cached = AuthCookieCache.shared.get(dsid: a.dsPersonId).first
                ?? AuthCookieCache.persistedCookie(for: a.dsPersonId) ?? ""
            if cached.isEmpty, let pwd = storedPassword(for: a.email), !pwd.isEmpty {
                if let fresh = try? await AuthenticationManager.shared.reauthenticate(email: a.email, password: pwd) {
                    acct = fresh
                }
            }
        }
        let guid = GUIDCache.shared.get()
        let urlString = (path.hasPrefix("/r/") || path.hasPrefix("/up/") ? baseURL : buyBaseURL) + path + query
        guard let url = URL(string: urlString) else { throw StoreError.invalidResponse }
        var headers: [String: String] = [
            "Content-Type": "application/x-www-form-urlencoded; charset=utf-8",
            "User-Agent": commerceUserAgent(),
            "X-Apple-Store-Front": acct?.storeResponse.storeFront ?? "143441-1,34"
        ]
        if let a = acct {
            headers["X-Dsid"] = a.dsPersonId
            headers["iCloud-DSID"] = a.dsPersonId
            headers["X-Token"] = a.passwordToken
            if !a.pod.isEmpty { headers["X-Apple-Pod"] = a.pod }
            let dsid = a.dsPersonId
            let cookie = AuthCookieCache.shared.get(dsid: dsid).first
                ?? AuthCookieCache.persistedCookie(for: dsid)
            if let cookie, !cookie.isEmpty { headers["Cookie"] = cookie }
        }
        let bodyData = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)

        let signer = SAPSigner.shared
        headers["X-Apple-ActionSignature"] = try await signer.sign(bodyData, guid: guid, useCache: true)

        let (plist, response) = try await AppleAuthentication.withStoreProof(
            endpoint: url,
            baseHeaders: headers,
            loadProof: { try await signer.storeProofHeaders(guid: guid, useCache: true) },
            provisionProof: { challenge in
                try await signer.provisionStoreProof(challenge: challenge, guid: guid, useCache: true)
            },
            resetProof: { signer.resetStoreProof(guid: guid) },
            execute: { headerProvider in
                try await StoreBagProxy.plistWithProxyFallback(
                    url: url,
                    body: bodyData,
                    headers: try await headerProvider(url),
                    allowRedirects: true,
                    refreshHeaders: headerProvider
                )
            })

        guard response.statusCode == 200 else {
            throw StoreError.serverErrorWithDetails(response.statusCode, "store_err_request_failed".localized)
        }
        return plist
    }

    private func authHeaders(_ account: Account?) -> [String: String] {
        var h: [String: String] = ["Content-Type": "application/x-www-form-urlencoded"]
        guard let account else { return h }
        h["X-Dsid"] = account.dsPersonId
        h["iCloud-DSID"] = account.dsPersonId
        if !account.passwordToken.isEmpty { h["X-Token"] = account.passwordToken }
        let storeFront = account.storeResponse.storeFront
        if !storeFront.isEmpty { h["X-Apple-Store-Front"] = storeFront }
        let dsid = account.dsPersonId
        let cookie = AuthCookieCache.shared.get(dsid: dsid).first
            ?? AuthCookieCache.persistedCookie(for: dsid)
        if let cookie, !cookie.isEmpty { h["Cookie"] = cookie }
        return h
    }

    private func storePlist(_ url: URL, body: Data, headers: [String: String],
                            guid: String) async throws -> ([String: Any], HTTPURLResponse) {
        let signer = SAPSigner.shared
        return try await AppleAuthentication.withStoreProof(
            endpoint: url,
            baseHeaders: headers,
            loadProof: { try await signer.storeProofHeaders(guid: guid, useCache: true) },
            provisionProof: { challenge in
                try await signer.provisionStoreProof(challenge: challenge, guid: guid, useCache: true)
            },
            resetProof: { signer.resetStoreProof(guid: guid) },
            execute: { headerProvider in
                try await StoreBagProxy.plistWithProxyFallback(
                    url: url,
                    body: body,
                    headers: try await headerProvider(url),
                    allowRedirects: true,
                    refreshHeaders: headerProvider
                )
            })
    }

    private func downloadBody(appIdentifier: String, appVersion: String?) -> [String: Any] {
        // Pre-#186 phone body — do not add creditDisplay; DownloadDispatch rejects
        // some enriched bags under the classic Configurator auth headers.
        var body: [String: Any] = [
            "guid": GUIDCache.shared.get(),
            "salableAdamId": NSNumber(value: UInt64(appIdentifier) ?? 0),
            "serialNumber": "0"
        ]
        if let v = appVersion, !v.isEmpty { body["externalVersionId"] = v }
        return body
    }

    private func classicDownloadDispatchURL(guid: String) -> URL {
        URL(string:
            "https://downloaddispatch.itunes.apple.com/WebObjects/DownloadDispatch.woa/wa/ent/download?guid=\(guid)"
        )!
    }

    /// Download endpoints for non-phone families only.
    /// Phone/pad stay on the classic DownloadDispatch path that worked before #186.
    private func downloadDispatchURLs(guid: String, account: Account, deviceFamily: DeviceFamily) -> [URL] {
        let classic = classicDownloadDispatchURL(guid: guid).absoluteString
        let short = "https://downloaddispatch.itunes.apple.com/ent/download?guid=\(guid)"
        let volumePath = "/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct?guid=\(guid)"
        var volumeHosts: [String] = []
        if !account.pod.isEmpty {
            volumeHosts.append("https://p\(account.pod)-buy.itunes.apple.com")
        }
        if let bag = bagManager.entDownloadBaseURL, !bag.isEmpty {
            if let hostURL = URL(string: bag), let scheme = hostURL.scheme, let host = hostURL.host {
                volumeHosts.append("\(scheme)://\(host)")
            } else {
                volumeHosts.append(bag)
            }
        }
        let downloadBase = baseURL
        if !downloadBase.isEmpty {
            volumeHosts.append(downloadBase)
        }
        volumeHosts.append("https://p25-buy.itunes.apple.com")
        volumeHosts.append("https://buy.itunes.apple.com")

        var seen = Set<String>()
        var ordered: [String] = []
        func appendUnique(_ raw: String) {
            guard seen.insert(raw).inserted else { return }
            ordered.append(raw)
        }

        switch deviceFamily {
        case .phone, .pad:
            // Never fall through to volumeStore for phone/pad — empty bags were
            // masking classic notOwned / auth failures after #186.
            appendUnique(classic)
        case .mac:
            appendUnique(short)
            appendUnique(classic)
            for host in volumeHosts { appendUnique(host + volumePath) }
        case .tv, .watch, .vision:
            for host in volumeHosts { appendUnique(host + volumePath) }
            appendUnique(classic)
            appendUnique(short)
        }
        return ordered.compactMap { URL(string: $0) }
    }

    private func downloadHeaders(
        account: Account,
        deviceFamily: DeviceFamily,
        url: URL? = nil
    ) -> [String: String] {
        // Phone/pad: pre-#186 — authHeaders only (form-urlencoded Content-Type +
        // HTTPClient Configurator UA). Do not advertise me.majd.ipatool.
        switch deviceFamily {
        case .phone, .pad:
            return authHeaders(account)
        case .mac:
            // Classic DownloadDispatch (WebObjects path) matches the known-good
            // Configurator auth used by phone. Short /ent/download + volume keep
            // Mac App Store commerce headers.
            if let url, url.path.contains("/WebObjects/DownloadDispatch") {
                return authHeaders(account)
            }
            var headers = authHeaders(account)
            headers["Content-Type"] = "application/x-apple-plist"
            headers["Accept"] = "*/*"
            headers["Accept-Language"] = "en-US"
            headers["X-Apple-Tz"] = "0"
            headers["User-Agent"] = macCommerceUserAgent()
            headers["X-Apple-Client-Application"] = "com.apple.AppStore"
            headers["X-Guid"] = GUIDCache.shared.get()
            if !account.dsPersonId.isEmpty {
                headers["iCloud-DSID"] = account.dsPersonId
            }
            return headers
        case .tv, .watch, .vision:
            var headers = authHeaders(account)
            headers["Content-Type"] = "application/x-apple-plist"
            headers["Accept"] = "*/*"
            headers["Accept-Language"] = "en-US"
            headers["X-Apple-Tz"] = "0"
            headers["User-Agent"] = commerceUserAgent()
            headers["X-Apple-Client-Application"] = "me.majd.ipatool"
            return headers
        }
    }

    func download(
        appIdentifier: String,
        account: Account,
        appVersion: String? = nil,
        deviceFamily: DeviceFamily = .phone
    ) async throws -> StoreDownloadResponse {
        try await performDownload(
            appIdentifier: appIdentifier,
            account: account,
            appVersion: appVersion,
            deviceFamily: deviceFamily,
            retried: false
        ).response
    }

    func downloadWithRawSongList(
        appIdentifier: String,
        account: Account,
        appVersion: String? = nil,
        deviceFamily: DeviceFamily = .phone
    ) async throws -> (response: StoreDownloadResponse, rawSongList: [[String: Any]]) {
        try await performDownload(
            appIdentifier: appIdentifier,
            account: account,
            appVersion: appVersion,
            deviceFamily: deviceFamily,
            retried: false
        )
    }

    private func performDownload(
        appIdentifier: String,
        account: Account,
        appVersion: String?,
        deviceFamily: DeviceFamily,
        retried: Bool,
        licenseRetried: Bool = false
    ) async throws -> (response: StoreDownloadResponse, rawSongList: [[String: Any]]) {
        let guid = GUIDCache.shared.get()
        var body = downloadBody(appIdentifier: appIdentifier, appVersion: appVersion)
        body["guid"] = guid
        let kbsync = try await SAPSigner.shared.kbsync(guid: guid, dsid: account.dsPersonId, useCache: true)
        body["kbsync"] = kbsync
        let encoded = try HTTPClient.encodePlist(body)
        let multiHost = deviceFamily != .phone && deviceFamily != .pad

        var lastError: Error?
        for url in downloadDispatchURLs(guid: guid, account: account, deviceFamily: deviceFamily) {
            let headers = downloadHeaders(account: account, deviceFamily: deviceFamily, url: url)
            do {
                let (plist, _) = try await storePlist(url, body: encoded, headers: headers, guid: guid)
                let ft = plistString(plist["failureType"])
                if ["2034", "2042"].contains(ft) {
                    if !retried,
                       let pwd = storedPassword(for: account.email), !pwd.isEmpty,
                       let fresh = try? await AuthenticationManager.shared.reauthenticate(
                        email: account.email,
                        password: pwd
                       ) {
                        await MainActor.run {
                            AppStore.this.updateAccount(fresh)
                            if AppStore.this.selectedAccount?.email == fresh.email {
                                AppStore.this.selectedAccount = fresh
                            }
                        }
                        return try await performDownload(
                            appIdentifier: appIdentifier,
                            account: fresh,
                            appVersion: appVersion,
                            deviceFamily: deviceFamily,
                            retried: true,
                            licenseRetried: licenseRetried
                        )
                    }
                    // Mac short /ent/download often returns 2034/2042 while classic
                    // DownloadDispatch still works with Configurator headers — fall through.
                    lastError = StoreError.fromFailureType(ft)
                    if multiHost { continue }
                    throw lastError ?? StoreError.authenticationFailed
                }
                // Soft endpoint miss — try Arcade license once, then the next host.
                if ["5002", "2059"].contains(ft) {
                    if !licenseRetried {
                        return try await acquireLicenseThenRedownload(
                            appIdentifier: appIdentifier,
                            account: account,
                            appVersion: appVersion,
                            deviceFamily: deviceFamily,
                            retried: retried
                        )
                    }
                    lastError = StoreError.fromFailureType(ft)
                    // Phone/pad only hit classic — treat soft misses as final.
                    if !multiHost {
                        throw lastError ?? StoreError.invalidResponse
                    }
                    continue
                }
                let parsed = try parseDownloadResponse(plist: plist)
                let rawSongList = plist["songList"] as? [[String: Any]] ?? []
                // Empty bags from volumeStore must not count as success.
                guard !rawSongList.isEmpty else {
                    if !licenseRetried {
                        return try await acquireLicenseThenRedownload(
                            appIdentifier: appIdentifier,
                            account: account,
                            appVersion: appVersion,
                            deviceFamily: deviceFamily,
                            retried: retried
                        )
                    }
                    lastError = StoreError.notOwned
                    if !multiHost {
                        throw StoreError.notOwned
                    }
                    continue
                }
                return (parsed, rawSongList)
            } catch let storeError as StoreError {
                lastError = storeError
                if !licenseRetried, case .notOwned = storeError {
                    return try await acquireLicenseThenRedownload(
                        appIdentifier: appIdentifier,
                        account: account,
                        appVersion: appVersion,
                        deviceFamily: deviceFamily,
                        retried: retried
                    )
                }
                // Phone/pad: classic DownloadDispatch is authoritative — don't mask
                // notOwned / invalidResponse by falling through to other hosts.
                if !multiHost {
                    throw storeError
                }
                switch storeError {
                case .notOwned, .invalidLicense, .licenseExpired, .invalidResponse,
                     .serverError, .serverErrorWithDetails, .unknownError, .genericError:
                    continue
                case .authenticationFailed, .authenticationFailedWithDetails,
                     .invalidCredentials, .invalidCredentialsWithDetails:
                    // Keep walking Mac/TV hosts — classic Configurator path may still succeed.
                    continue
                default:
                    // Payment / region — don't burn through endpoints.
                    throw storeError
                }
            } catch let status as HTTPStatusError where status.code == 403 && !licenseRetried {
                return try await acquireLicenseThenRedownload(
                    appIdentifier: appIdentifier,
                    account: account,
                    appVersion: appVersion,
                    deviceFamily: deviceFamily,
                    retried: retried
                )
            } catch {
                lastError = error
                if !multiHost {
                    throw error
                }
            }
        }
        throw lastError ?? StoreError.invalidResponse
    }

    /// Mint / refresh a Store license (STDQ → GAME for Arcade) then retry download once.
    private func acquireLicenseThenRedownload(
        appIdentifier: String,
        account: Account,
        appVersion: String?,
        deviceFamily: DeviceFamily,
        retried: Bool
    ) async throws -> (response: StoreDownloadResponse, rawSongList: [[String: Any]]) {
        _ = try? await purchase(appIdentifier: appIdentifier, account: account, deviceFamily: deviceFamily)
        return try await performDownload(
            appIdentifier: appIdentifier,
            account: account,
            appVersion: appVersion,
            deviceFamily: deviceFamily,
            retried: retried,
            licenseRetried: true
        )
    }

    func download(appIdentifier: String, directoryServicesIdentifier: String,
                  appVersion: String? = nil, passwordToken: String? = nil,
                  storeFront: String? = nil) async throws -> StoreDownloadResponse {
        let fake = accountStub(dsid: directoryServicesIdentifier, token: passwordToken, storeFront: storeFront)
        return try await download(appIdentifier: appIdentifier, account: fake, appVersion: appVersion)
    }

    func redownload(appIdentifier: String, account: Account) async throws -> StoreDownloadResponse {
        return try await download(appIdentifier: appIdentifier, account: account, appVersion: nil)
    }

    /// Free-app acquisition. Phone/pad keep the pre-#186 thin buyProduct; Mac/TV/Watch/Vision
    /// use the hand-rolled kbsync + serial path (apple-auth `acquire_free` parity).
    func purchase(
        appIdentifier: String,
        account: Account,
        deviceFamily: DeviceFamily = .phone
    ) async throws -> StorePurchaseResponse {
        switch deviceFamily {
        case .phone, .pad:
            return try await performLegacyPhonePurchase(
                appIdentifier: appIdentifier,
                account: account,
                pricingParameters: "STDQ",
                triedArcade: false
            )
        case .mac, .tv, .watch, .vision:
            return try await performPurchase(
                appIdentifier: appIdentifier,
                account: account,
                deviceFamily: deviceFamily,
                pricingParameters: "STDQ",
                triedArcade: false
            )
        }
    }

    /// Pre-#186 buyProduct — no Client-Application / kbsync / serial enrichment.
    /// Retries with GAME pricing for Apple Arcade titles (failureType 2059).
    private func performLegacyPhonePurchase(
        appIdentifier: String,
        account: Account,
        pricingParameters: String,
        triedArcade: Bool
    ) async throws -> StorePurchaseResponse {
        let guid = GUIDCache.shared.get()
        let body: [String: Any] = [
            "appExtVrsId": "0",
            "buyWithoutAuthorization": "true",
            "guid": guid,
            "hasAskedToFulfillPreorder": "true",
            "hasDoneAgeCheck": "true",
            "price": "0",
            "pricingParameters": pricingParameters,
            "productType": "C",
            "salableAdamId": appIdentifier
        ]
        var headers = authHeaders(account)
        headers["Content-Type"] = "application/x-apple-plist"
        let url = URL(string: "https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/buyProduct")!
        let (plist, _) = try await storePlist(
            url,
            body: try HTTPClient.encodePlist(body),
            headers: headers,
            guid: guid
        )
        let ft = plistString(plist["failureType"])
        let customerMessage = plistString(plist["customerMessage"])
        if ft == "5002" {
            let lower = customerMessage.lowercased()
            if lower.contains("already purchased") || lower.contains("已购买") {
                return StorePurchaseResponse(
                    dsPersonId: account.dsPersonId,
                    jingleDocType: "purchaseSuccess",
                    jingleAction: "buyProduct",
                    pings: nil
                )
            }
            if !customerMessage.isEmpty {
                throw StoreError.unknown(customerMessage)
            }
        }
        // Arcade / subscription-gated free titles need GAME pricing.
        if ft == "2059", !triedArcade {
            return try await performLegacyPhonePurchase(
                appIdentifier: appIdentifier,
                account: account,
                pricingParameters: "GAME",
                triedArcade: true
            )
        }
        if customerMessage.localizedCaseInsensitiveContains("Subscription Required") {
            throw StoreError.unknown(customerMessage)
        }
        return try parsePurchaseResponse(plist: plist)
    }

    private func performPurchase(
        appIdentifier: String,
        account: Account,
        deviceFamily: DeviceFamily,
        pricingParameters: String,
        triedArcade: Bool
    ) async throws -> StorePurchaseResponse {
        let guid = GUIDCache.shared.get()
        let kbsync = try await SAPSigner.shared.kbsync(
            guid: guid,
            dsid: account.dsPersonId,
            useCache: true
        )
        let adam = UInt64(appIdentifier) ?? 0
        let body: [String: Any] = [
            "appExtVrsId": "0",
            "buyWithoutAuthorization": "true",
            "guid": guid,
            "hasAskedToFulfillPreorder": "true",
            "hasDoneAgeCheck": "true",
            "needDiv": "0",
            "origPage": "Software-\(appIdentifier)",
            "origPageLocation": "Buy",
            "price": "0",
            "pricingParameters": pricingParameters,
            "productType": "C",
            "salableAdamId": adam == 0 ? (appIdentifier as Any) : NSNumber(value: adam),
            "kbsync": kbsync,
            "serialNumber": acquireSerialNumber()
        ]
        var headers = authHeaders(account)
        headers["Content-Type"] = "application/x-apple-plist"
        headers["Accept-Language"] = "en"
        headers["X-Apple-Tz"] = "0"
        switch deviceFamily {
        case .mac:
            headers["User-Agent"] = macCommerceUserAgent()
            headers["X-Apple-Client-Application"] = "com.apple.AppStore"
        case .tv, .watch, .vision:
            headers["User-Agent"] = commerceUserAgent()
            headers["X-Apple-Client-Application"] = "me.majd.ipatool"
        case .phone, .pad:
            break
        }
        let buyHost = buyBaseURL.isEmpty ? "https://buy.itunes.apple.com" : buyBaseURL
        let url = URL(string: "\(buyHost)/WebObjects/MZFinance.woa/wa/buyProduct")!
        let (plist, _) = try await storePlist(
            url,
            body: try HTTPClient.encodePlist(body),
            headers: headers,
            guid: guid
        )
        let ft = plistString(plist["failureType"])
        let customerMessage = plistString(plist["customerMessage"])
        if ft == "5002" {
            let lower = customerMessage.lowercased()
            if lower.contains("already purchased") || lower.contains("已购买") || customerMessage.isEmpty {
                return StorePurchaseResponse(
                    dsPersonId: account.dsPersonId,
                    jingleDocType: "purchaseSuccess",
                    jingleAction: "buyProduct",
                    pings: nil
                )
            }
            throw StoreError.unknown(customerMessage)
        }
        // Arcade free titles sometimes need GAME pricing (IPadn acquireFreeApp parity).
        if ft == "2059", !triedArcade {
            return try await performPurchase(
                appIdentifier: appIdentifier,
                account: account,
                deviceFamily: deviceFamily,
                pricingParameters: "GAME",
                triedArcade: true
            )
        }
        if customerMessage.localizedCaseInsensitiveContains("Subscription Required") {
            throw StoreError.unknown(customerMessage)
        }
        return try parsePurchaseResponse(plist: plist)
    }

    func downloadRawPlist(
        appIdentifier: String,
        directoryServicesIdentifier: String,
        appVersion: String? = nil,
        passwordToken: String? = nil,
        storeFront: String? = nil,
        accountEmail: String? = nil,
        deviceFamily: DeviceFamily = .phone
    ) async throws -> [String: Any] {
        let account = accountStub(
            dsid: directoryServicesIdentifier,
            token: passwordToken,
            storeFront: storeFront,
            email: accountEmail ?? ""
        )
        return try await downloadRawPlist(
            appIdentifier: appIdentifier,
            account: account,
            appVersion: appVersion,
            deviceFamily: deviceFamily,
            retried: false
        )
    }

    func downloadRawPlist(
        appIdentifier: String,
        account: Account,
        appVersion: String? = nil,
        deviceFamily: DeviceFamily = .phone,
        retried: Bool = false
    ) async throws -> [String: Any] {
        // Phone/pad: return the full classic DownloadDispatch plist (pre-#186) so
        // callers still see failureType / customerMessage. Other families keep the
        // multi-endpoint songList strategy.
        if deviceFamily == .phone || deviceFamily == .pad {
            let guid = GUIDCache.shared.get()
            var body = downloadBody(appIdentifier: appIdentifier, appVersion: appVersion)
            body["guid"] = guid
            let kbsync = try await SAPSigner.shared.kbsync(
                guid: guid,
                dsid: account.dsPersonId,
                useCache: true
            )
            body["kbsync"] = kbsync
            let url = classicDownloadDispatchURL(guid: guid)
            let (plist, _) = try await storePlist(
                url,
                body: try HTTPClient.encodePlist(body),
                headers: authHeaders(account),
                guid: guid
            )
            let ft = plistString(plist["failureType"])
            if ["2034", "2042"].contains(ft), !retried,
               let pwd = storedPassword(for: account.email), !pwd.isEmpty,
               let fresh = try? await AuthenticationManager.shared.reauthenticate(
                email: account.email,
                password: pwd
               ) {
                await MainActor.run {
                    AppStore.this.updateAccount(fresh)
                    if AppStore.this.selectedAccount?.email == fresh.email {
                        AppStore.this.selectedAccount = fresh
                    }
                }
                return try await downloadRawPlist(
                    appIdentifier: appIdentifier,
                    account: fresh,
                    appVersion: appVersion,
                    deviceFamily: deviceFamily,
                    retried: true
                )
            }
            return plist
        }

        let result = try await performDownload(
            appIdentifier: appIdentifier,
            account: account,
            appVersion: appVersion,
            deviceFamily: deviceFamily,
            retried: retried
        )
        return [
            "songList": result.rawSongList,
            "dsPersonID": result.response.dsPersonId
        ]
    }

    private func accountStub(dsid: String, token: String?, storeFront: String?, email: String = "") -> Account {
        Account(name: "", email: email, firstName: "", lastName: "",
                passwordToken: token ?? "", directoryServicesIdentifier: dsid,
                dsPersonId: dsid, cookies: [], countryCode: "", pod: "",
                storeResponse: Account.AccountStoreResponse(
                    directoryServicesIdentifier: dsid,
                    passwordToken: token ?? "",
                    storeFront: storeFront ?? "143441-1,34"),
                deviceGUID: GUIDCache.shared.get(), hsc: 0, adsid: "",
                idmsToken: "", kbsync: nil)
    }

    private func parseDownloadResponse(plist: [String: Any]) throws -> StoreDownloadResponse {

        let failureType = plist["failureType"] as? String ?? ""
        if !failureType.isEmpty {
            throw StoreError.fromFailureType(failureType)
        }
        guard let songs = plist["songList"] as? [[String: Any]] else {
            throw StoreError.notOwned
        }
        let songList = songs.compactMap { parseStoreItem(from: $0) }
        let dsPersonId = plist["dsPersonID"] as? String ?? ""
        let jingleDocType = plist["jingleDocType"] as? String
        let jingleAction = plist["jingleAction"] as? String
        let pings = plist["pings"] as? [String]
        return StoreDownloadResponse(
            songList: songList,
            dsPersonId: dsPersonId,
            jingleDocType: jingleDocType,
            jingleAction: jingleAction,
            pings: pings
        )
    }

    private func parseStoreItem(from dict: [String: Any]) -> StoreItem? {
        guard let url = dict["URL"] as? String,
              let md5 = dict["md5"] as? String else {
            return nil
        }
        var sinfs: [SinfInfo] = []
        if let sinfsArray = dict["sinfs"] as? [[String: Any]] {
            sinfs = sinfsArray.compactMap { sinfDict in
                guard let id = sinfDict["id"] as? Int,
                      let sinfString = sinfDict["sinf"] as? String else {
                    return nil
                }
                return SinfInfo(id: id, sinf: sinfString)
            }
        }
        var metadata: AppMetadata
        if let metadataDict = dict["metadata"] as? [String: Any] {
            let bundleId = metadataDict["softwareVersionBundleId"] as? String ??
                          metadataDict["bundle-identifier"] as? String ?? ""
            let bundleDisplayName = metadataDict["bundleDisplayName"] as? String ??
                                   metadataDict["itemName"] as? String ??
                                   metadataDict["item-name"] as? String ?? ""
            let bundleShortVersionString = metadataDict["bundleShortVersionString"] as? String ??
                                          metadataDict["bundle-short-version-string"] as? String ?? ""
            let softwareVersionExternalIdentifier: String
            switch metadataDict["softwareVersionExternalIdentifier"] {
            case let n as Int: softwareVersionExternalIdentifier = String(n)
            case let n as Int64: softwareVersionExternalIdentifier = String(n)
            case let s as String: softwareVersionExternalIdentifier = s
            default: softwareVersionExternalIdentifier = ""
            }
            let softwareVersionExternalIdentifiers = metadataDict["softwareVersionExternalIdentifiers"] as? [Int]
            metadata = AppMetadata(
                bundleId: bundleId,
                bundleDisplayName: bundleDisplayName,
                bundleShortVersionString: bundleShortVersionString,
                softwareVersionExternalIdentifier: softwareVersionExternalIdentifier,
                softwareVersionExternalIdentifiers: softwareVersionExternalIdentifiers
            )
        } else {
            metadata = AppMetadata(
                bundleId: "",
                bundleDisplayName: "",
                bundleShortVersionString: "",
                softwareVersionExternalIdentifier: "",
                softwareVersionExternalIdentifiers: nil
            )
        }
        return StoreItem(
            url: url,
            md5: md5,
            sinfs: sinfs,
            metadata: metadata
        )
    }

    private func parsePurchaseResponse(plist: [String: Any]) throws -> StorePurchaseResponse {

        let failureType = plist["failureType"] as? String ?? ""
        let customerMessage = plist["customerMessage"] as? String ?? ""
        if !failureType.isEmpty {
            throw StoreError.fromFailureType(failureType)
        }
        let hasDialog = plist["dialog"] != nil
        _ = customerMessage
        if hasDialog {
            throw StoreError.userInteractionRequired
        }
        let dsPersonId = (plist["dsPersonID"] as? String) ?? (plist["dsPersonId"] as? String) ?? ""
        return StorePurchaseResponse(
            dsPersonId: dsPersonId,
            jingleDocType: plist["jingleDocType"] as? String,
            jingleAction: plist["jingleAction"] as? String,
            pings: plist["pings"] as? [String]
        )
    }

}

public enum StoreError: Error, LocalizedError, Equatable {
    case networkError(Error)
    case invalidResponse
    case authenticationFailed
    case authenticationFailedWithDetails(String)
    case accountNotFound
    case invalidCredentials
    case invalidCredentialsWithDetails(String)
    case serverError(Int)
    case serverErrorWithDetails(Int, String)
    case unknown(String)
    case genericError
    case invalidItem
    case invalidLicense
    case unknownError
    case codeRequired
    case lockedAccount
    case lockedAccountWithDetails(String)
    case keychainError(OSStatus, String?)
    case userInteractionRequired
    case invalidVerificationCode
    case licenseExpired
    case paymentVerificationRequired
    case termsOfServiceUpdateRequired
    case storefrontChangeRequired
    case ageVerificationRequired
    case tooManyRequests
    case appNotAvailableInStorefront
    case notOwned

    public var errorDescription: String? {
        switch self {
        case .networkError(let error):
            return "store_err_network".localized(error.localizedDescription)
        case .invalidResponse:
            return "store_err_invalid_response".localized
        case .authenticationFailed:
            return "store_err_auth_failed".localized
        case .authenticationFailedWithDetails(let s):
            return "store_err_auth_failed_details".localized(s)
        case .accountNotFound:
            return "store_err_account_not_found".localized
        case .invalidCredentials:
            return "store_err_invalid_credentials".localized
        case .invalidCredentialsWithDetails(let s):
            return "store_err_invalid_credentials_details".localized(s)
        case .serverError(let code):
            return "store_err_server".localized(String(code))
        case .serverErrorWithDetails(let code, let s):
            return "store_err_server_details".localized(String(code), s)
        case .unknown(let message):
            return "store_err_unknown".localized(message)
        case .genericError:
            return "store_err_generic".localized
        case .invalidItem:
            return "store_err_invalid_item".localized
        case .invalidLicense:
            return "store_err_invalid_license".localized
        case .codeRequired:
            return "store_err_code_required".localized
        case .lockedAccount:
            return "store_err_locked_account".localized
        case .lockedAccountWithDetails(let s):
            return "store_err_locked_account_details".localized(s)
        case .keychainError(let status, let detail):
            let hex = String(format: "OSStatus=0x%08X(%d)", status, status)
            return "store_err_keychain".localized(hex, detail ?? SecCopyErrorMessageString(status, nil) as String? ?? "unknown")
        case .userInteractionRequired:
            return "store_err_auth_required".localized
        case .invalidVerificationCode:
            return "store_err_invalid_code".localized
        case .licenseExpired:
            return "store_err_license_expired".localized
        case .paymentVerificationRequired:
            return "purchase_err_payment_verification".localized
        case .termsOfServiceUpdateRequired:
            return "purchase_err_terms".localized
        case .storefrontChangeRequired:
            return "store_err_switch_region".localized
        case .ageVerificationRequired:
            return "purchase_err_age_verification".localized
        case .tooManyRequests:
            return "store_err_rate_limited".localized
        case .appNotAvailableInStorefront:
            return "purchase_err_region_unavailable".localized
        case .notOwned:
            return "store_err_not_purchased".localized
        case .unknownError:
            return "store_err_unknown_generic".localized
        }
    }

    public static func fromFailureType(_ failureType: String) -> StoreError {
        switch failureType {
        case "authenticationFailed", "2042":
            return .authenticationFailed
        case "accountNotFound":
            return .accountNotFound
        case "invalidCredentials", "2002":
            return .invalidCredentials
        case "codeRequired":
            return .codeRequired
        case "lockedAccount":
            return .lockedAccount
        case "invalidVerificationCode":
            return .invalidVerificationCode
        case "licenseExpired", "invalidLicense":
            return .licenseExpired
        case "paymentVerificationRequired":
            return .paymentVerificationRequired
        case "2034":
            return .authenticationFailed
        case "5002":
            return .unknownError
        case "2056", "termsOfServiceUpdateRequired":
            return .termsOfServiceUpdateRequired
        case "storefrontChangeRequired", "100":
            return .storefrontChangeRequired
        case "ageVerificationRequired":
            return .ageVerificationRequired
        case "tooManyRequests", "rateLimitExceeded":
            return .tooManyRequests
        case "appNotAvailableInStorefront", "notAvailableInStorefront":
            return .appNotAvailableInStorefront
        case "notOwned", "notOwnedLicense", "noLicense", "9610":
            return .notOwned
        case "invalidItem":
            return .invalidItem
        case "userInteractionRequired":
            return .userInteractionRequired
        default:
            return .unknownError
        }
    }

    public static func == (lhs: StoreError, rhs: StoreError) -> Bool {
        switch (lhs, rhs) {
        case (.invalidResponse, .invalidResponse),
             (.authenticationFailed, .authenticationFailed),
             (.accountNotFound, .accountNotFound),
             (.invalidCredentials, .invalidCredentials),
             (.genericError, .genericError),
             (.invalidItem, .invalidItem),
             (.invalidLicense, .invalidLicense),
             (.unknownError, .unknownError),
             (.codeRequired, .codeRequired),
             (.lockedAccount, .lockedAccount),
             (.keychainError, .keychainError),
             (.userInteractionRequired, .userInteractionRequired),
             (.invalidVerificationCode, .invalidVerificationCode),
             (.licenseExpired, .licenseExpired),
             (.paymentVerificationRequired, .paymentVerificationRequired),
             (.termsOfServiceUpdateRequired, .termsOfServiceUpdateRequired),
             (.storefrontChangeRequired, .storefrontChangeRequired),
             (.ageVerificationRequired, .ageVerificationRequired),
             (.tooManyRequests, .tooManyRequests),
             (.appNotAvailableInStorefront, .appNotAvailableInStorefront),
             (.notOwned, .notOwned):
            return true
        case (.authenticationFailedWithDetails(let l), .authenticationFailedWithDetails(let r)):
            return l == r
        case (.invalidCredentialsWithDetails(let l), .invalidCredentialsWithDetails(let r)):
            return l == r
        case (.lockedAccountWithDetails(let l), .lockedAccountWithDetails(let r)):
            return l == r
        case (.networkError(let lhsError), .networkError(let rhsError)):
            return lhsError.localizedDescription == rhsError.localizedDescription
        case (.serverError(let lhsCode), .serverError(let rhsCode)):
            return lhsCode == rhsCode
        case (.serverErrorWithDetails(let lc, let ls), .serverErrorWithDetails(let rc, let rs)):
            return lc == rc && ls == rs
        case (.unknown(let lhsMessage), .unknown(let rhsMessage)):
            return lhsMessage == rhsMessage
        default:
            return false
        }
    }
}

struct StoreAuthResponse: Codable {
    let accountInfo: AccountInfo
    let passwordToken: String
    let dsPersonId: String
    let pings: [String]?
    let hsc: Int
    let adsid: String
    let idmsToken: String
    var pod: String = ""
    var kbsync: String? = nil

    struct AccountInfo: Codable {
        let appleId: String
        let address: Address
        let dsPersonId: String
        let countryCode: String?
        let storeFront: String?

        struct Address: Codable {
            let firstName: String
            let lastName: String
        }
    }

    init(accountInfo: AccountInfo, passwordToken: String, dsPersonId: String, pings: [String]?, hsc: Int = 0, adsid: String = "", idmsToken: String = "", pod: String = "", kbsync: String? = nil) {
        self.accountInfo = accountInfo
        self.passwordToken = passwordToken
        self.dsPersonId = dsPersonId
        self.pings = pings
        self.hsc = hsc
        self.adsid = adsid
        self.idmsToken = idmsToken
        self.pod = pod
        self.kbsync = kbsync
    }
}

struct StoreDownloadResponse: Codable {
    let songList: [StoreItem]
    let dsPersonId: String
    let jingleDocType: String?
    let jingleAction: String?
    let pings: [String]?
}

struct StorePurchaseResponse: Codable {
    let dsPersonId: String
    let jingleDocType: String?
    let jingleAction: String?
    let pings: [String]?
}

struct StoreItem: Codable {
    let url: String
    let md5: String
    let sinfs: [SinfInfo]
    let metadata: AppMetadata
}

struct AppMetadata: Codable {
    let bundleId: String
    let bundleDisplayName: String
    let bundleShortVersionString: String
    let softwareVersionExternalIdentifier: String
    let softwareVersionExternalIdentifiers: [Int]?

    enum CodingKeys: String, CodingKey {
        case bundleId = "softwareVersionBundleId"
        case bundleDisplayName
        case bundleShortVersionString
        case softwareVersionExternalIdentifier
        case softwareVersionExternalIdentifiers
    }
}

struct SinfInfo: Codable {
    let id: Int
    let sinf: String
}
