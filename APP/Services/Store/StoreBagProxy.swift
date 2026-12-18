import Foundation

/// Opaque Apple Store bag / buyProduct hop through ipalore.com.
///
/// The phone still SAP/AMD-signs locally; the VPS only re-sends the finished
/// HTTP request so Apple sees the server egress IP after phone-IP 403 burns.
enum StoreBagProxy {
    static let enabledKey = "APP.storeBagProxy.enabled"

    /// Default on — used as a fallback for bag / buyProduct HTTP 403 / 421.
    static var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Status codes that trigger one VPS retry.
    private static let proxyStatusCodes: Set<Int> = [403, 421]

    struct Response {
        let status: Int
        let headers: [String: String]
        let body: Data
        let proxiedHost: String?
        let finalURL: URL?
        let hops: Int
    }

    // MARK: - Public entry

    /// Run a Store plist POST, falling back to the VPS bag proxy once on 403/421.
    static func plistWithProxyFallback(
        url: URL,
        body: Data,
        headers: [String: String],
        allowRedirects: Bool,
        refreshHeaders: ((URL) async throws -> [String: String])?
    ) async throws -> ([String: Any], HTTPURLResponse) {
        do {
            return try await HTTPClient.shared.plist(
                url,
                body: body,
                headers: headers,
                allowRedirects: allowRedirects,
                refreshHeaders: refreshHeaders
            )
        } catch {
            guard isEnabled, shouldProxy(error: error, url: url) else { throw error }
            NSLog("[StoreBagProxy] \(describe(error)) → VPS bag proxy \(url.host ?? "?")\(url.path)")
            return try await proxiedPlist(
                url: url,
                body: body,
                headers: headers,
                refreshHeaders: refreshHeaders
            )
        }
    }

    // MARK: - Proxy transport

    private static func proxiedPlist(
        url: URL,
        body: Data,
        headers: [String: String],
        refreshHeaders: ((URL) async throws -> [String: String])?
    ) async throws -> ([String: Any], HTTPURLResponse) {
        var hopHeaders = headers
        if let refreshHeaders {
            hopHeaders = try await refreshHeaders(url)
        }
        let proxied = try await forward(
            url: url,
            method: "POST",
            headers: hopHeaders,
            body: body,
            followRedirects: true
        )

        // Mirror HTTPClient.plist: accept empty/AMD challenge bodies on HTTP 200.
        if (200..<300).contains(proxied.status) {
            do {
                let dictionary = try ApplePropertyList.dictionary(proxied.body)
                return (dictionary, syntheticResponse(url: proxied.finalURL ?? url, proxied: proxied))
            } catch {
                if AppleAuthentication.storeMachineAction(raw: [:], response: syntheticResponse(url: url, proxied: proxied)) != nil {
                    return ([:], syntheticResponse(url: proxied.finalURL ?? url, proxied: proxied))
                }
                throw error
            }
        }
        throw HTTPStatusError(code: proxied.status)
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

        var request = URLRequest(url: AirShareBrand.storeProxyURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 40
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)

        var payload: [String: Any] = [
            "url": url.absoluteString,
            "method": method.uppercased(),
            "headers": headers,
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
              let status = obj?["status"] as? Int
        else {
            let message = (obj?["message"] as? String)
                ?? (obj?["error"] as? String)
                ?? "store_proxy_failed HTTP \(http.statusCode)"
            throw ToolError.message(message)
        }

        let bodyData: Data
        if let b64 = obj?["bodyBase64"] as? String, !b64.isEmpty {
            bodyData = Data(base64Encoded: b64) ?? Data()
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
                } else {
                    hopHeaders[key] = String(describing: value)
                }
            }
        }

        let finalURL = (obj?["finalUrl"] as? String).flatMap(URL.init(string:))
        let hops: Int
        if let list = obj?["hops"] as? [Any] {
            hops = list.count
        } else {
            hops = 1
        }

        return Response(
            status: status,
            headers: hopHeaders,
            body: bodyData,
            proxiedHost: obj?["proxiedHost"] as? String,
            finalURL: finalURL,
            hops: hops
        )
    }

    // MARK: - Helpers

    private static func shouldProxy(error: Error, url: URL) -> Bool {
        guard isBagEndpoint(url) else { return false }
        if let status = error as? HTTPStatusError {
            return proxyStatusCodes.contains(status.code)
        }
        // Some layers wrap the status error.
        let ns = error as NSError
        if ns.domain == "HTTPStatusError", proxyStatusCodes.contains(ns.code) {
            return true
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return shouldProxy(error: underlying, url: url)
        }
        return false
    }

    /// Only bag / buyProduct style endpoints — never authenticate login or random hosts.
    private static func isBagEndpoint(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        let path = url.path
        let buyPath = path.contains("/wa/buyProduct")
            || path.contains("/wa/volumeStoreDownloadProduct")
            || path.contains("/wa/ent/download")
            || path.hasSuffix("/ent/download")
            || path.contains("/r/redownload")
            || path.contains("/up/updateProduct")
            || path.contains("/up/backgroundUpdateProduct")
        guard buyPath else { return false }
        if host == "downloaddispatch.itunes.apple.com" { return true }
        if host == "buy.itunes.apple.com" { return true }
        if host.hasPrefix("p"), host.hasSuffix("-buy.itunes.apple.com") { return true }
        if host.hasSuffix(".itunes.apple.com") { return true }
        return false
    }

    private static func syntheticResponse(url: URL, proxied: Response) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: proxied.status,
            httpVersion: "HTTP/1.1",
            headerFields: proxied.headers
        )!
    }

    private static func describe(_ error: Error) -> String {
        if let status = error as? HTTPStatusError {
            return "HTTP \(status.code)"
        }
        return error.localizedDescription
    }
}
