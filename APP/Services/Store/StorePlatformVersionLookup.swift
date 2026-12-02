import Foundation

/// Resolves the platform-correct `externalVersionId` so Store downloads don't
/// silently return the iOS build of a universal app (ipatool parity).
enum StorePlatformVersionLookup {
    enum LookupError: LocalizedError {
        case invalidAdamId
        case appNotFound
        case offersNotFound
        case missingExternalVersionId
        case macPageFailed(Int)
        case macVersionNotFound
        case network(Error)

        var errorDescription: String? {
            switch self {
            case .invalidAdamId:
                return "Invalid App Store id"
            case .appNotFound:
                return "Platform catalog has no listing for this app"
            case .offersNotFound:
                return "Platform catalog returned no offers"
            case .missingExternalVersionId:
                return "Platform catalog returned no external version id"
            case .macPageFailed(let code):
                return "Mac product page returned HTTP \(code)"
            case .macVersionNotFound:
                return "Mac purchase configuration has no external version id"
            case .network(let error):
                return error.localizedDescription
            }
        }
    }

    struct Offer {
        let externalVersionId: String
        let displayVersion: String?
    }

    static func latestOffer(
        adamId: Int,
        countryCode: String,
        deviceFamily: DeviceFamily,
        bundleId: String = ""
    ) async throws -> Offer {
        guard adamId > 0 else { throw LookupError.invalidAdamId }
        let cc = normalizedCountry(countryCode)

        switch deviceFamily {
        case .mac:
            return try await lookupMacOffer(adamId: adamId, countryCode: cc, bundleId: bundleId)
        case .tv, .watch, .phone, .pad:
            return try await lookupMDMOffer(adamId: adamId, countryCode: cc, deviceFamily: deviceFamily)
        }
    }

    static func latestExternalVersionID(
        adamId: Int,
        countryCode: String,
        deviceFamily: DeviceFamily,
        bundleId: String = ""
    ) async throws -> String {
        try await latestOffer(
            adamId: adamId,
            countryCode: countryCode,
            deviceFamily: deviceFamily,
            bundleId: bundleId
        ).externalVersionId
    }

    // MARK: - MDM / uclient-api (iPhone, iPad, TV, Watch)

    private static func lookupMDMOffer(
        adamId: Int,
        countryCode: String,
        deviceFamily: DeviceFamily
    ) async throws -> Offer {
        let catalogs = deviceFamily.storePlatformCatalogs
        guard !catalogs.isEmpty else { throw LookupError.appNotFound }

        var lastError: Error = LookupError.appNotFound
        for catalog in catalogs {
            do {
                return try await sendMDMLookup(adamId: adamId, countryCode: countryCode, catalog: catalog)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func sendMDMLookup(
        adamId: Int,
        countryCode: String,
        catalog: String
    ) async throws -> Offer {
        var components = URLComponents(string: "https://uclient-api.itunes.apple.com/WebObjects/MZStorePlatform.woa/wa/lookup")!
        components.queryItems = [
            URLQueryItem(name: "version", value: "2"),
            URLQueryItem(name: "id", value: String(adamId)),
            URLQueryItem(name: "p", value: "mdm-lockup"),
            URLQueryItem(name: "caller", value: "MDM"),
            URLQueryItem(name: "platform", value: catalog),
            URLQueryItem(name: "cc", value: countryCode.lowercased()),
            URLQueryItem(name: "l", value: "en")
        ]
        guard let url = components.url else { throw LookupError.appNotFound }

        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw LookupError.network(error)
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw LookupError.appNotFound
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [String: Any],
              let item = results[String(adamId)] as? [String: Any] else {
            throw LookupError.appNotFound
        }

        guard let offers = item["offers"] as? [[String: Any]], let offer = offers.first else {
            throw LookupError.offersNotFound
        }

        var evid = ""
        if let version = offer["version"] as? [String: Any] {
            evid = stringValue(version["externalId"])
        }
        if evid.isEmpty, let buyParams = offer["buyParams"] as? String {
            evid = evidFromBuyParams(buyParams)
        }
        guard !evid.isEmpty else { throw LookupError.missingExternalVersionId }

        var display: String?
        if let version = offer["version"] as? [String: Any] {
            let raw = stringValue(version["display"])
            display = raw.isEmpty ? nil : raw
        }
        return Offer(externalVersionId: evid, displayVersion: display)
    }

    // MARK: - Mac product page

    private static func lookupMacOffer(
        adamId: Int,
        countryCode: String,
        bundleId: String
    ) async throws -> Offer {
        let urlString = "https://apps.apple.com/\(countryCode.lowercased())/app/id\(adamId)?platform=mac"
        guard let url = URL(string: urlString) else { throw LookupError.macVersionNotFound }

        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)",
            forHTTPHeaderField: "User-Agent"
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw LookupError.network(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw LookupError.macPageFailed(-1)
        }
        guard http.statusCode == 200 else {
            throw LookupError.macPageFailed(http.statusCode)
        }

        guard let html = String(data: data, encoding: .utf8),
              let payload = serializedServerData(from: html),
              let evid = macExternalVersionID(in: payload, adamId: adamId, bundleId: bundleId) else {
            throw LookupError.macVersionNotFound
        }
        return Offer(externalVersionId: evid, displayVersion: nil)
    }

    private static func serializedServerData(from html: String) -> Any? {
        // Modern App Store pages embed JSON in
        // <script id="serialized-server-data" type="application/json">…</script>
        let markers = [
            #"id="serialized-server-data""#,
            #"id='serialized-server-data'"#
        ]
        for marker in markers {
            guard let markerRange = html.range(of: marker) else { continue }
            // Walk back to the opening <script so we don't start mid-attribute.
            let prefix = html[html.startIndex..<markerRange.lowerBound]
            guard let scriptStart = prefix.range(of: "<script", options: .backwards) else { continue }
            guard let tagEnd = html.range(of: ">", range: scriptStart.upperBound..<html.endIndex) else { continue }
            guard let close = html.range(of: "</script>", range: tagEnd.upperBound..<html.endIndex) else { continue }
            let jsonText = String(html[tagEnd.upperBound..<close.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = jsonText.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) else { continue }
            return obj
        }
        return nil
    }

    private static func macExternalVersionID(in value: Any, adamId: Int, bundleId: String) -> String? {
        var found = Set<String>()
        collectMacExternalVersions(value, adamId: adamId, bundleId: bundleId, into: &found)
        guard found.count == 1, let only = found.first else { return found.first }
        return only
    }

    private static func collectMacExternalVersions(
        _ value: Any,
        adamId: Int,
        bundleId: String,
        into found: inout Set<String>
    ) {
        if let array = value as? [Any] {
            for child in array {
                collectMacExternalVersions(child, adamId: adamId, bundleId: bundleId, into: &found)
            }
            return
        }
        guard let dict = value as? [String: Any] else { return }

        if let configuration = dict["purchaseConfiguration"] as? [String: Any] {
            let platforms = configuration["appPlatforms"] as? [Any] ?? []
            let isMac = platforms.contains { stringValue($0).lowercased() == "mac" }
            let configBundle = stringValue(configuration["bundleId"])
            let buyParams = stringValue(configuration["buyParams"])
            let params = queryItems(from: buyParams)
            let salable = params["salableAdamId"] ?? ""
            let evid = params["appExtVrsId"] ?? ""
            let bundleOK = bundleId.isEmpty || bundleId == configBundle
            if isMac,
               salable == String(adamId),
               bundleOK,
               let id = UInt64(evid), id != 0 {
                found.insert(evid)
            }
        }

        for child in dict.values {
            collectMacExternalVersions(child, adamId: adamId, bundleId: bundleId, into: &found)
        }
    }

    // MARK: - Helpers

    private static func evidFromBuyParams(_ buyParams: String) -> String {
        queryItems(from: buyParams)["appExtVrsId"] ?? ""
    }

    private static func queryItems(from raw: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in raw.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let keyPart = parts.first else { continue }
            let key = String(keyPart).removingPercentEncoding ?? String(keyPart)
            let value: String
            if parts.count > 1 {
                let rawValue = String(parts[1])
                value = rawValue.removingPercentEncoding ?? rawValue
            } else {
                value = ""
            }
            out[key] = value
        }
        return out
    }

    private static func stringValue(_ raw: Any?) -> String {
        switch raw {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let i as Int: return String(i)
        case let i as Int64: return String(i)
        default: return ""
        }
    }

    private static func normalizedCountry(_ code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "US" : trimmed.uppercased()
    }
}
