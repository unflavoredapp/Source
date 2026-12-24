import Foundation

/// Opaque Apple Store bag / buyProduct hop through fairdump.com (v3).
///
/// Phone still SAP/AMD-signs locally; VPS re-sends so Apple sees server egress
/// after phone-IP 403 burns. Hardened: endpoint gate, 403/421/timeout fallback,
/// proxy transient retry, loreID miss falls through, cooldown on repeated fails.
enum StoreBagProxy {
    static let enabledKey = "APP.storeBagProxy.enabled"
    static let preferFirstKey = "APP.storeBagProxy.preferFirst"

    /// Default on — fallback for bag / buyProduct HTTP 403 / 421 / timeouts.
    static var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// When on, try VPS first for bag endpoints (skip burned phone IP entirely).
    static var preferFirst: Bool {
        get { UserDefaults.standard.bool(forKey: preferFirstKey) }
        set { UserDefaults.standard.set(newValue, forKey: preferFirstKey) }
    }

    private static let proxyStatusCodes: Set<Int> = [403, 421]
    private static let cooldownKey = "APP.storeBagProxy.cooldownUntil"
    private static let failStreakKey = "APP.storeBagProxy.failStreak"
    private static let cooldownSeconds: TimeInterval = 90
    private static let failStreakBeforeCooldown = 3

    struct Response: Sendable {
        let status: Int
        let headers: [String: String]
        let body: Data
        let proxiedHost: String?
        let finalURL: URL?
        let hops: Int
        let requestId: String?
    }

    // MARK: - Public entry

    /// Store plist POST with VPS bag proxy fallback (or prefer-first).
    static func plistWithProxyFallback(
        url: URL,
        body: Data,
        headers: [String: String],
        allowRedirects: Bool,
        refreshHeaders: ((URL) async throws -> [String: String])?
    ) async throws -> ([String: Any], HTTPURLResponse) {
        guard isEnabled, isBagEndpoint(url) else {
            return try await HTTPClient.shared.plist(
                url,
                body: body,
                headers: headers,
                allowRedirects: allowRedirects,
                refreshHeaders: refreshHeaders
            )
        }

        if preferFirst, !isCoolingDown {
            do {
                return try await proxiedPlist(
                    url: url,
                    body: body,
                    headers: headers,
                    refreshHeaders: refreshHeaders
                )
            } catch {
                NSLog("[StoreBagProxy] prefer-first failed (\(describe(error))) → direct \(url.host ?? "?")")
                // Fall through to direct; still allow 403→proxy again below only if not cooling down.
            }
        }

        do {
            return try await HTTPClient.shared.plist(
                url,
                body: body,
                headers: headers,
                allowRedirects: allowRedirects,
                refreshHeaders: refreshHeaders
            )
        } catch {
            guard shouldProxy(error: error, url: url), !isCoolingDown else { throw error }
            let code = await MainActor.run { InstallFingerprintStore.shared.code }
            guard !code.isEmpty else { throw error }

            NSLog("[StoreBagProxy] \(describe(error)) → VPS bag proxy \(url.host ?? "?")\(url.path)")
            do {
                let result = try await proxiedPlist(
                    url: url,
                    body: body,
                    headers: headers,
                    refreshHeaders: refreshHeaders
                )
                recordProxySuccess()
                return result
            } catch let proxyError {
                recordProxyFailure()
                // Surface proxy failure but keep Apple status context when useful.
                if let status = error as? HTTPStatusError {
                    throw ToolError.message(
                        "store_proxy_failed after HTTP \(status.code): \(proxyError.localizedDescription)"
                    )
                }
                throw proxyError
            }
        }
    }

    // MARK: - Proxy transport

    private static func proxiedPlist(
        url: URL,
        body: Data,
        headers: [String: String],
        refreshHeaders: ((URL) async throws -> [String: String])?
    ) async throws -> ([String: Any], HTTPURLResponse) {
        guard !body.isEmpty else {
            throw ToolError.message("store_proxy_empty_body")
        }
        var hopHeaders = headers
        if let refreshHeaders {
            hopHeaders = try await refreshHeaders(url)
        }
        // Ensure a UA even if caller stripped it.
        if hopHeaders.keys.first(where: { $0.lowercased() == "user-agent" }) == nil {
            hopHeaders["User-Agent"] = HTTPClient.userAgent
        }

        let proxied = try await forwardWithRetry(
            url: url,
            method: "POST",
            headers: hopHeaders,
            body: body,
            followRedirects: true
        )

        if (200..<300).contains(proxied.status) {
            do {
                let dictionary = try ApplePropertyList.dictionary(proxied.body)
                return (dictionary, syntheticResponse(url: proxied.finalURL ?? url, proxied: proxied))
            } catch {
                let synthetic = syntheticResponse(url: proxied.finalURL ?? url, proxied: proxied)
                if AppleAuthentication.storeMachineAction(raw: [:], response: synthetic) != nil {
                    return ([:], synthetic)
                }
                // Empty 200 with no AMD action — treat as invalid bag.
                if proxied.body.isEmpty {
                    throw ToolError.message("store_proxy_empty_upstream_body")
                }
                throw error
            }
        }
        throw HTTPStatusError(code: proxied.status)
    }

    private static func forwardWithRetry(
        url: URL,
        method: String,
        headers: [String: String],
        body: Data?,
        followRedirects: Bool
    ) async throws -> Response {
        var lastError: Error?
        for attempt in 0..<2 {
            do {
                return try await forward(
                    url: url,
                    method: method,
                    headers: headers,
                    body: body,
                    followRedirects: followRedirects
                )
            } catch {
                lastError = error
                guard attempt == 0, isTransientProxyError(error) else { break }
                try await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        throw lastError ?? ToolError.message("store_proxy_failed")
    }

    static func forward(
        url: URL,
        method: String = "POST",
        headers: [String: String],
        body: Data?,
        followRedirects: Bool = true
    ) async throws -> Response {
        let code = await MainActor.run { InstallFingerprintStore.shared.code }
        guard !code.isEmpty else {
            throw ToolError.message("store_proxy_needs_loreid")
        }
        guard isBagEndpoint(url) else {
            throw ToolError.message("store_proxy_endpoint_not_allowed")
        }

        var request = URLRequest(url: AirShareBrand.storeProxyURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 40
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)

        var safeHeaders: [String: String] = [:]
        for (key, value) in headers {
            let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
            let v = value
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: "\n", with: "")
            guard !k.isEmpty, !v.isEmpty else { continue }
            let lower = k.lowercased()
            if lower.hasPrefix("x-il-")
                || lower.hasPrefix("x-lore-")
                || lower.hasPrefix("x-as-")
                || lower.hasPrefix("x-db-")
                || lower.hasPrefix("x-unl-")
                || lower.hasPrefix("x-airshare-") {
                continue
            }
            // VPS strips/overrides this; never send gzip so opaque body stays plist.
            if lower == "accept-encoding" { continue }
            safeHeaders[k] = v
        }
        safeHeaders["Accept-Encoding"] = "identity"

        var payload: [String: Any] = [
            "url": url.absoluteString,
            "method": method.uppercased(),
            "headers": safeHeaders,
            "code": code,
            "followRedirects": followRedirects,
        ]
        if let body, !body.isEmpty {
            payload["bodyBase64"] = body.base64EncodedString()
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, httpResponse) = try await URLSession.shared.data(for: request)
        guard let http = httpResponse as? HTTPURLResponse else {
            throw ToolError.message("store_proxy_no_response")
        }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]

        guard (200...299).contains(http.statusCode),
              (obj?["ok"] as? Bool) == true,
              let status = intValue(obj?["status"])
        else {
            let message = (obj?["message"] as? String)
                ?? (obj?["error"] as? String)
                ?? "store_proxy_failed HTTP \(http.statusCode)"
            if http.statusCode == 429 {
                engageCooldown()
            }
            throw ToolError.message(message)
        }

        let bodyData: Data
        if let b64 = obj?["bodyBase64"] as? String, !b64.isEmpty {
            guard let decoded = Data(base64Encoded: b64, options: [.ignoreUnknownCharacters]) else {
                throw ToolError.message("store_proxy_malformed_body")
            }
            bodyData = decoded
        } else {
            bodyData = Data()
        }

        var hopHeaders: [String: String] = [:]
        if let raw = obj?["headers"] as? [String: Any] {
            for (key, value) in raw {
                if let s = value as? String {
                    hopHeaders[key] = s
                } else if let arr = value as? [Any], let first = arr.first {
                    hopHeaders[key] = String(describing: first)
                } else if value is NSNull {
                    continue
                } else if let n = value as? NSNumber {
                    hopHeaders[key] = n.stringValue
                }
            }
        }

        let finalURL = (obj?["finalUrl"] as? String).flatMap(URL.init(string:))
        let hops = (obj?["hops"] as? [Any])?.count ?? 1
        let requestId = obj?["requestId"] as? String

        return Response(
            status: status,
            headers: hopHeaders,
            body: bodyData,
            proxiedHost: obj?["proxiedHost"] as? String,
            finalURL: finalURL,
            hops: hops,
            requestId: requestId
        )
    }

    // MARK: - Cooldown

    private static var isCoolingDown: Bool {
        let until = UserDefaults.standard.double(forKey: cooldownKey)
        guard until > 0 else { return false }
        return Date().timeIntervalSince1970 < until
    }

    private static func engageCooldown() {
        let until = Date().timeIntervalSince1970 + cooldownSeconds
        UserDefaults.standard.set(until, forKey: cooldownKey)
        NSLog("[StoreBagProxy] cooldown \(Int(cooldownSeconds))s after repeated failures / 429")
    }

    private static func recordProxySuccess() {
        UserDefaults.standard.set(0, forKey: failStreakKey)
        UserDefaults.standard.removeObject(forKey: cooldownKey)
    }

    private static func recordProxyFailure() {
        let streak = UserDefaults.standard.integer(forKey: failStreakKey) + 1
        UserDefaults.standard.set(streak, forKey: failStreakKey)
        if streak >= failStreakBeforeCooldown {
            engageCooldown()
            UserDefaults.standard.set(0, forKey: failStreakKey)
        }
    }

    // MARK: - Helpers

    private static func shouldProxy(error: Error, url: URL) -> Bool {
        guard isBagEndpoint(url) else { return false }
        if let status = error as? HTTPStatusError {
            return proxyStatusCodes.contains(status.code)
        }
        let ns = error as NSError
        if ns.domain == "HTTPStatusError", proxyStatusCodes.contains(ns.code) {
            return true
        }
        if ns.domain == NSURLErrorDomain {
            return [
                NSURLErrorTimedOut,
                NSURLErrorCannotConnectToHost,
                NSURLErrorNetworkConnectionLost,
                NSURLErrorDNSLookupFailed,
            ].contains(ns.code)
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return shouldProxy(error: underlying, url: url)
        }
        return false
    }

    private static func isTransientProxyError(_ error: Error) -> Bool {
        if let tool = error as? ToolError, case .message(let m) = tool {
            let lower = m.lowercased()
            return lower.contains("502") || lower.contains("503") || lower.contains("504")
                || lower.contains("timeout") || lower.contains("too_many_inflight")
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            return HTTPClient.isTransient(error)
        }
        return false
    }

    /// Bag / buyProduct only — never authenticate.
    static func isBagEndpoint(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443
        else { return false }
        let path = url.path
        let buyPath = path.contains("/wa/buyProduct")
            || path.contains("/wa/volumeStoreDownloadProduct")
            || path.contains("/wa/ent/download")
            || path.hasSuffix("/ent/download")
            || path.contains("/r/redownload")
            || path.contains("/up/updateProduct")
            || path.contains("/up/backgroundUpdateProduct")
            || path.hasSuffix("/bag.xml")
        guard buyPath else { return false }
        if host == "downloaddispatch.itunes.apple.com" { return true }
        if host == "buy.itunes.apple.com" { return true }
        if host == "init.itunes.apple.com" { return path.hasSuffix("/bag.xml") }
        if host.hasPrefix("p"), host.hasSuffix("-buy.itunes.apple.com") {
            let digits = host.dropFirst().dropLast("-buy.itunes.apple.com".count)
            return !digits.isEmpty && digits.allSatisfy(\.isNumber)
        }
        return host.hasSuffix(".itunes.apple.com")
    }

    private static func syntheticResponse(url: URL, proxied: Response) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: proxied.status,
            httpVersion: "HTTP/1.1",
            headerFields: proxied.headers
        )!
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let d = raw as? Double { return Int(d) }
        if let s = raw as? String { return Int(s) }
        return nil
    }

    private static func describe(_ error: Error) -> String {
        if let status = error as? HTTPStatusError {
            return "HTTP \(status.code)"
        }
        return error.localizedDescription
    }
}
