import Foundation

/// Opaque Apple Store HTTP hop through ipalore.com so bag/buy calls egress from the VPS IP.
enum StoreBagProxy {
    static let enabledKey = "APP.storeBagProxy.enabled"

    /// Default on — only used as a 403 fallback for DownloadDispatch / buyProduct.
    static var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    struct Response {
        let status: Int
        let headers: [String: String]
        let body: Data
        let proxiedHost: String?
    }

    static func forward(
        url: URL,
        method: String = "POST",
        headers: [String: String],
        body: Data?
    ) async throws -> Response {
        let code = await MainActor.run { InstallFingerprintStore.shared.code }
        guard !code.isEmpty else {
            throw ToolError.message("store_proxy_needs_loreid")
        }
        var request = URLRequest(url: AirShareBrand.apiBaseURL.appendingPathComponent("v1/store/proxy"))
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)

        var payload: [String: Any] = [
            "url": url.absoluteString,
            "method": method,
            "headers": headers,
            "code": code,
        ]
        if let body, !body.isEmpty {
            payload["bodyBase64"] = body.base64EncodedString()
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, httpResponse) = try await URLSession.shared.data(for: request)
        guard let http = httpResponse as? HTTPURLResponse else {
            throw ToolError.message("store_proxy_no_response")
        }
        guard (200...299).contains(http.statusCode),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["ok"] as? Bool) == true,
              let status = obj["status"] as? Int
        else {
            let message = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String)
                ?? "store_proxy_failed"
            throw ToolError.message(message)
        }
        let bodyData: Data
        if let b64 = obj["bodyBase64"] as? String, !b64.isEmpty {
            bodyData = Data(base64Encoded: b64) ?? Data()
        } else {
            bodyData = Data()
        }
        var hopHeaders: [String: String] = [:]
        if let raw = obj["headers"] as? [String: Any] {
            for (key, value) in raw {
                if let s = value as? String {
                    hopHeaders[key] = s
                } else if let arr = value as? [String], let first = arr.first {
                    hopHeaders[key] = first
                }
            }
        }
        return Response(
            status: status,
            headers: hopHeaders,
            body: bodyData,
            proxiedHost: obj["proxiedHost"] as? String
        )
    }

    /// Run a Store plist POST, falling back to the VPS proxy once on HTTP 403.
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
        } catch let status as HTTPStatusError where status.code == 403 && isEnabled {
            NSLog("[StoreBagProxy] HTTP 403 → VPS proxy \(url.host ?? "?")")
            var hopHeaders = headers
            if let refreshHeaders {
                hopHeaders = try await refreshHeaders(url)
            }
            let proxied = try await forward(
                url: url,
                method: "POST",
                headers: hopHeaders,
                body: body
            )
            guard (200..<300).contains(proxied.status) else {
                throw HTTPStatusError(code: proxied.status)
            }
            let dictionary = try ApplePropertyList.dictionary(proxied.body)
            let synthetic = HTTPURLResponse(
                url: url,
                statusCode: proxied.status,
                httpVersion: "HTTP/1.1",
                headerFields: proxied.headers
            )!
            return (dictionary, synthetic)
        }
    }
}
