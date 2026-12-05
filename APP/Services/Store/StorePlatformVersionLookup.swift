import Foundation

/// Resolves the platform-correct `externalVersionId` so Store downloads don't
/// silently return the iOS build of a universal app (ipatool parity).
enum StorePlatformVersionLookup {
    enum LookupError: LocalizedError {
        case invalidAdamId
        case appNotFound
        case offersNotFound
        case missingExternalVersionId
        case ambiguousExternalVersionId(String, Int)
        case productPageFailed(String, Int)
        case productVersionNotFound(String)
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
            case .ambiguousExternalVersionId(let platform, let count):
                return "\(platform) product page returned \(count) conflicting external version ids"
            case .productPageFailed(let platform, let code):
                return "\(platform) product page returned HTTP \(code)"
            case .productVersionNotFound(let platform):
                return "\(platform) purchase configuration has no external version id"
            case .network(let error):
                return error.localizedDescription
            }
        }
    }

    struct Offer: Equatable {
        let externalVersionId: String
        let displayVersion: String?
    }

    /// One platform row for the all-device IPA lookup sheet.
    struct DeviceOffer: Identifiable, Equatable {
        let family: DeviceFamily
        let offer: Offer?
        let errorDescription: String?

        var id: String { family.rawValue }
        var isAvailable: Bool { offer != nil }
    }

    /// Lookup latest Store offers for selectable device families in parallel.
    /// Mac / Watch / Vision are retired from package pickers and skipped here.
    static func lookupAllDeviceOffers(
        adamId: Int,
        countryCode: String,
        bundleId: String = ""
    ) async -> [DeviceOffer] {
        await withTaskGroup(of: DeviceOffer.self) { group in
            for family in DeviceFamily.selectableCases {
                group.addTask {
                    do {
                        let offer = try await latestOffer(
                            adamId: adamId,
                            countryCode: countryCode,
                            deviceFamily: family,
                            bundleId: bundleId
                        )
                        return DeviceOffer(family: family, offer: offer, errorDescription: nil)
                    } catch {
                        return DeviceOffer(
                            family: family,
                            offer: nil,
                            errorDescription: error.localizedDescription
                        )
                    }
                }
            }
            var rows: [DeviceOffer] = []
            for await row in group {
                rows.append(row)
            }
            let order = DeviceFamily.selectableCases
            return rows.sorted {
                (order.firstIndex(of: $0.family) ?? 0) < (order.firstIndex(of: $1.family) ?? 0)
            }
        }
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
            return try await lookupProductPageOffer(
                adamId: adamId,
                countryCode: cc,
                bundleId: bundleId,
                platformQuery: "mac",
                appPlatformToken: "mac"
            )
        case .vision:
            // ipatool: visionOS uses the product page (not MDM) for the native offer.
            // Prefer product page first so a soft MDM hit can't pin the wrong evid.
            do {
                return try await lookupProductPageOffer(
                    adamId: adamId,
                    countryCode: cc,
                    bundleId: bundleId,
                    platformQuery: "vision",
                    appPlatformToken: "vision"
                )
            } catch {
                if let mdm = try? await lookupMDMOffer(
                    adamId: adamId,
                    countryCode: cc,
                    deviceFamily: .vision
                ) {
                    return mdm
                }
                throw error
            }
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

    /// All platform-matching offers for the version picker (not just the latest seed).
    static func platformOffers(
        adamId: Int,
        countryCode: String,
        deviceFamily: DeviceFamily,
        bundleId: String = ""
    ) async throws -> [Offer] {
        guard adamId > 0 else { throw LookupError.invalidAdamId }
        let cc = normalizedCountry(countryCode)

        switch deviceFamily {
        case .mac:
            return try await lookupProductPageOffers(
                adamId: adamId,
                countryCode: cc,
                bundleId: bundleId,
                platformQuery: "mac",
                appPlatformToken: "mac"
            )
        case .vision:
            do {
                let product = try await lookupProductPageOffers(
                    adamId: adamId,
                    countryCode: cc,
                    bundleId: bundleId,
                    platformQuery: "vision",
                    appPlatformToken: "vision"
                )
                if !product.isEmpty { return product }
            } catch {
                // Fall through to MDM below.
            }
            return try await lookupMDMOffers(
                adamId: adamId,
                countryCode: cc,
                deviceFamily: .vision
            )
        case .tv, .watch, .phone, .pad:
            return try await lookupMDMOffers(
                adamId: adamId,
                countryCode: cc,
                deviceFamily: deviceFamily
            )
        }
    }

    // MARK: - MDM / uclient-api (iPhone, iPad, TV, Watch)

    private static func lookupMDMOffer(
        adamId: Int,
        countryCode: String,
        deviceFamily: DeviceFamily
    ) async throws -> Offer {
        let offers = try await lookupMDMOffers(
            adamId: adamId,
            countryCode: countryCode,
            deviceFamily: deviceFamily
        )
        guard let first = offers.first else { throw LookupError.offersNotFound }
        return first
    }

    private static func lookupMDMOffers(
        adamId: Int,
        countryCode: String,
        deviceFamily: DeviceFamily
    ) async throws -> [Offer] {
        let catalogs = deviceFamily.storePlatformCatalogs
        guard !catalogs.isEmpty else { throw LookupError.appNotFound }

        var lastError: Error = LookupError.appNotFound
        for catalog in catalogs {
            do {
                let offers = try await sendMDMLookupOffers(
                    adamId: adamId,
                    countryCode: countryCode,
                    catalog: catalog
                )
                if !offers.isEmpty { return offers }
            } catch {
                lastError = error
            }
        }

        // ipatool: Apple Arcade / some storefronts miss every MDM catalog; the public
        // App Store catalog API still exposes the current iOS/iPadOS evid.
        if deviceFamily == .phone || deviceFamily == .pad {
            do {
                return [
                    try await lookupIOSCatalogOffer(
                        adamId: adamId,
                        countryCode: countryCode,
                        deviceFamily: deviceFamily
                    )
                ]
            } catch {
                lastError = error
            }
        }

        throw lastError
    }

    /// Public App Store catalog fallback (`apps.apple.com/api/apps/v1/catalog/...`) — ipatool parity.
    private static func lookupIOSCatalogOffer(
        adamId: Int,
        countryCode: String,
        deviceFamily: DeviceFamily
    ) async throws -> Offer {
        let platformToken = deviceFamily == .pad ? "ipad" : "iphone"
        let cc = countryCode.lowercased()
        let urlString =
            "https://apps.apple.com/api/apps/v1/catalog/\(cc)/apps/\(adamId)?platform=\(platformToken)"
        guard let url = URL(string: urlString) else { throw LookupError.appNotFound }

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
        guard let http = response as? HTTPURLResponse else {
            throw LookupError.appNotFound
        }
        if http.statusCode == 404 { throw LookupError.appNotFound }
        guard http.statusCode == 200 else {
            throw LookupError.productPageFailed(platformToken, http.statusCode)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]],
              items.count == 1,
              let item = items.first,
              stringValue(item["id"]) == String(adamId),
              stringValue(item["type"]) == "apps",
              let attributes = item["attributes"] as? [String: Any],
              let platformAttributes = attributes["platformAttributes"] as? [String: Any],
              let ios = platformAttributes["ios"] as? [String: Any] else {
            throw LookupError.offersNotFound
        }

        let families = (attributes["deviceFamilies"] as? [String]) ?? []
        guard families.contains(platformToken) else { throw LookupError.offersNotFound }

        let evid = stringValue(ios["externalVersionId"])
        guard !evid.isEmpty, UInt64(evid) != nil else {
            throw LookupError.missingExternalVersionId
        }
        return Offer(externalVersionId: evid, displayVersion: nil)
    }

    private static func sendMDMLookup(
        adamId: Int,
        countryCode: String,
        catalog: String
    ) async throws -> Offer {
        let offers = try await sendMDMLookupOffers(
            adamId: adamId,
            countryCode: countryCode,
            catalog: catalog
        )
        guard let first = offers.first else { throw LookupError.offersNotFound }
        return first
    }

    private static func sendMDMLookupOffers(
        adamId: Int,
        countryCode: String,
        catalog: String
    ) async throws -> [Offer] {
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

        guard let rawOffers = item["offers"] as? [[String: Any]], !rawOffers.isEmpty else {
            throw LookupError.offersNotFound
        }

        var parsed: [Offer] = []
        var seen = Set<String>()
        for offer in rawOffers {
            var evid = ""
            if let version = offer["version"] as? [String: Any] {
                evid = stringValue(version["externalId"])
            }
            if evid.isEmpty, let buyParams = offer["buyParams"] as? String {
                evid = evidFromBuyParams(buyParams)
            }
            guard !evid.isEmpty, !seen.contains(evid) else { continue }
            seen.insert(evid)

            var display: String?
            if let version = offer["version"] as? [String: Any] {
                let raw = stringValue(version["display"])
                display = raw.isEmpty ? nil : raw
            }
            parsed.append(Offer(externalVersionId: evid, displayVersion: display))
        }
        guard !parsed.isEmpty else { throw LookupError.missingExternalVersionId }
        return parsed
    }

    // MARK: - Product page (Mac / visionOS)

    private static func lookupProductPageOffer(
        adamId: Int,
        countryCode: String,
        bundleId: String,
        platformQuery: String,
        appPlatformToken: String
    ) async throws -> Offer {
        let offers = try await lookupProductPageOffers(
            adamId: adamId,
            countryCode: countryCode,
            bundleId: bundleId,
            platformQuery: platformQuery,
            appPlatformToken: appPlatformToken
        )
        // Download pin still requires a single unambiguous evid.
        if offers.count == 1, let only = offers.first {
            return only
        }
        if offers.isEmpty {
            throw LookupError.productVersionNotFound(platformQuery)
        }
        throw LookupError.ambiguousExternalVersionId(platformQuery, offers.count)
    }

    private static func lookupProductPageOffers(
        adamId: Int,
        countryCode: String,
        bundleId: String,
        platformQuery: String,
        appPlatformToken: String
    ) async throws -> [Offer] {
        let label = platformQuery
        let urlString =
            "https://apps.apple.com/\(countryCode.lowercased())/app/id\(adamId)?platform=\(platformQuery)"
        guard let url = URL(string: urlString) else {
            throw LookupError.productVersionNotFound(label)
        }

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
            throw LookupError.productPageFailed(label, -1)
        }
        guard http.statusCode == 200 else {
            throw LookupError.productPageFailed(label, http.statusCode)
        }

        guard let html = String(data: data, encoding: .utf8),
              let payload = serializedServerData(from: html) else {
            throw LookupError.productVersionNotFound(label)
        }
        let evids = productExternalVersionIDs(
            in: payload,
            adamId: adamId,
            bundleId: bundleId,
            appPlatformToken: appPlatformToken
        )
        guard !evids.isEmpty else {
            throw LookupError.productVersionNotFound(label)
        }
        return evids.sorted().map { Offer(externalVersionId: $0, displayVersion: nil) }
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

    private static func productExternalVersionIDs(
        in value: Any,
        adamId: Int,
        bundleId: String,
        appPlatformToken: String
    ) -> Set<String> {
        var found = Set<String>()
        collectProductExternalVersions(
            value,
            adamId: adamId,
            bundleId: bundleId,
            appPlatformToken: appPlatformToken,
            into: &found
        )
        return found
    }

    private static func collectProductExternalVersions(
        _ value: Any,
        adamId: Int,
        bundleId: String,
        appPlatformToken: String,
        into found: inout Set<String>
    ) {
        if let array = value as? [Any] {
            for child in array {
                collectProductExternalVersions(
                    child,
                    adamId: adamId,
                    bundleId: bundleId,
                    appPlatformToken: appPlatformToken,
                    into: &found
                )
            }
            return
        }
        guard let dict = value as? [String: Any] else { return }

        if let configuration = dict["purchaseConfiguration"] as? [String: Any] {
            let platforms = configuration["appPlatforms"] as? [Any] ?? []
            let token = appPlatformToken.lowercased()
            let matchesPlatform = platforms.contains {
                stringValue($0).lowercased() == token
            }
            // ipatool: visionOS configs require metricsPlatformDisplayStyle == "vision"
            // (empty style can match non-vision purchase configs).
            let styleOK: Bool = {
                guard token == "vision" else { return true }
                return stringValue(configuration["metricsPlatformDisplayStyle"]).lowercased() == "vision"
            }()
            let configBundle = stringValue(configuration["bundleId"])
            let buyParams = stringValue(configuration["buyParams"])
            let params = queryItems(from: buyParams)
            let salable = params["salableAdamId"] ?? ""
            let evid = params["appExtVrsId"] ?? ""
            let bundleOK = bundleId.isEmpty || bundleId == configBundle
            if matchesPlatform,
               styleOK,
               salable == String(adamId),
               bundleOK,
               let id = UInt64(evid), id != 0 {
                found.insert(evid)
            }
        }

        for child in dict.values {
            collectProductExternalVersions(
                child,
                adamId: adamId,
                bundleId: bundleId,
                appPlatformToken: appPlatformToken,
                into: &found
            )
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
