import Foundation

enum SearchError: Error, LocalizedError {
    case networkError(Error)
    case invalidResponse
    case noResults
    /// iTunes rejected / could not serve the device family's catalog entity for this storefront.
    case deviceFamilyUnavailable(DeviceFamily)
    case invalidAppIdentifier
    case rateLimited
    case emptyQuery
    case invalidLimit
    case invalidBundleId
    case invalidTrackId
    case missingIdentifier
    case appNotFound
    var errorDescription: String? {
        switch self {
        case .networkError(let error):
            return "dl_err_network".localized(error.localizedDescription)
        case .invalidResponse:
            return "api_err_invalid_response".localized
        case .noResults:
            return "api_err_no_apps".localized
        case .deviceFamilyUnavailable(let family):
            return String(format: "search_family_unsupported_body".localized, family.displayName)
        case .invalidAppIdentifier:
            return "api_err_invalid_app_id".localized
        case .rateLimited:
            return "api_err_rate_limited".localized
        case .emptyQuery:
            return "api_err_empty_term".localized
        case .invalidLimit:
            return "api_err_invalid_limit".localized
        case .invalidBundleId:
            return "api_err_invalid_bundle".localized
        case .invalidTrackId:
            return "api_err_invalid_track".localized
        case .missingIdentifier:
            return "api_err_missing_identifier".localized
        case .appNotFound:
            return "api_err_app_not_found".localized
        }
    }
}

/// Distinguishes a real empty App Store catalog from a device family the storefront won't serve.
enum DeviceCatalogSearchResult: Sendable {
    case results([iTunesSearchResult])
    case emptyCatalog
    case familyUnavailable
}

enum DeviceFamily: String, CaseIterable, Codable {
    /// Stable persistence tokens — never use display names as raw values.
    case phone = "phone"
    case pad = "pad"
    case mac = "mac"
    case tv = "tv"
    case watch = "watch"
    case vision = "vision"

    static let `default` = DeviceFamily.phone

    /// Families offered in search / package pickers.
    /// Mac, Watch, and Vision stay decodable for library history but are no longer selectable.
    static let selectableCases: [DeviceFamily] = [.phone, .pad, .tv]

    var isSelectable: Bool {
        switch self {
        case .phone, .pad, .tv: return true
        case .mac, .watch, .vision: return false
        }
    }

    /// Map retired families back to a usable picker default.
    func coalescedForSelection() -> DeviceFamily {
        isSelectable ? self : .phone
    }

    var displayName: String {
        switch self {
        case .phone: return "iPhone"
        case .pad: return "iPad"
        case .mac: return "Mac"
        case .tv: return "Apple TV"
        case .watch: return "Apple Watch"
        case .vision: return "Vision"
        }
    }

    /// SF Symbol for chrome / menus (`laptopcomputer` keeps iOS 16 compatibility).
    var systemImage: String {
        switch self {
        case .phone: return "iphone"
        case .pad: return "ipad"
        case .mac: return "laptopcomputer"
        case .tv: return "appletv"
        case .watch: return "applewatch"
        case .vision: return "eyeglasses" // iOS 16–safe stand-in for Vision Pro
        }
    }

    /// iTunes Search / Lookup `entity` for this device family.
    var softwareType: String {
        switch self {
        case .phone: return "software"
        case .pad: return "iPadSoftware"
        // Prefer desktopSoftware for Mac-native; macSoftware is broader (Catalyst / iOS).
        case .mac: return "desktopSoftware"
        case .tv: return "tvSoftware"
        case .watch: return "watchSoftware"
        case .vision: return "xrosSoftware"
        }
    }

    /// Extra entity to try when the primary returns nothing (ipatool searchEntity parity).
    var softwareTypeFallback: String? {
        switch self {
        case .mac: return "macSoftware"
        // Do not fall back to iOS `software` for TV/Watch/Vision — that surfaces
        // phone apps which then fail (or worse, succeed with the wrong IPA) at pin time.
        case .phone, .pad, .tv, .watch, .vision: return nil
        }
    }

    /// Unpinned Store downloads can return the iOS build of a universal app.
    /// TV / Watch / Mac / Vision must pin `externalVersionId` from a platform-aware lookup.
    var requiresPlatformVersionPin: Bool {
        switch self {
        case .tv, .watch, .mac, .vision: return true
        case .phone, .pad: return false
        }
    }

    /// ipatool: delisted tvOS titles may have no MDM offer but still redownload —
    /// proceed unpinned and validate the package platform afterward.
    var allowsUnpinnedCatalogMiss: Bool {
        switch self {
        case .tv: return true
        case .phone, .pad, .mac, .watch, .vision: return false
        }
    }

    /// AppStoreCTL installs onto this phone/pad — not TV / Watch / Mac / Vision packages.
    var supportsAppStoreCtl: Bool {
        switch self {
        case .phone, .pad: return true
        case .mac, .tv, .watch, .vision: return false
        }
    }

    /// FairPlay mremap path for IPA-shaped packages (iOS/tvOS/watchOS/visionOS).
    /// Mac uses hand-rolled `StoreSupport.unwrapMacPackage` (dpInfo + 6-byte hardware) instead.
    var supportsOnDeviceFairPlayDecrypt: Bool {
        switch self {
        case .mac: return false
        case .phone, .pad, .tv, .watch, .vision: return true
        }
    }

    /// Mac packages decrypt via AppleAuth StoreAgent unwrap (download + Library re-unwrap).
    var supportsOnDeviceDecrypt: Bool {
        switch self {
        case .mac: return true
        default: return supportsOnDeviceFairPlayDecrypt
        }
    }

    var packageExtension: String {
        switch self {
        case .mac: return "pkg"
        case .phone, .pad, .tv, .watch, .vision: return "ipa"
        }
    }

    /// Expected `CFBundleSupportedPlatforms` token after download (ipatool validatePackagePlatform).
    var expectedSupportedPlatform: String? {
        switch self {
        case .phone, .pad: return "iPhoneOS"
        case .tv: return "AppleTVOS"
        case .watch: return "WatchOS"
        case .vision: return "XROS"
        case .mac: return nil
        }
    }

    /// MDM / uclient-api `platform=` catalogs to try (ipatool parity).
    var storePlatformCatalogs: [String] {
        switch self {
        case .phone, .pad, .watch:
            return ["enterprisestore", "iphone", "ipad"]
        case .tv:
            return ["atv9"]
        case .vision:
            return ["realityDevice"]
        case .mac:
            return []
        }
    }

    /// AMP `platformAttributes` keys preferred for version history.
    var ampPlatformKeys: [String] {
        switch self {
        case .phone: return ["ios", "iPhone OS"]
        case .pad: return ["ipad", "ios", "iPhone OS"]
        case .tv: return ["appleTV", "tvos", "tvOS"]
        case .watch: return ["watch", "watchOS", "watchos"]
        case .mac: return ["mac", "osx", "macos"]
        case .vision: return ["visionOS", "xros", "reality"]
        }
    }

    /// OS label for minimum-version chrome ("Requires iOS 17.0" → family-correct).
    var osName: String {
        switch self {
        case .phone: return "iOS"
        case .pad: return "iPadOS"
        case .mac: return "macOS"
        case .tv: return "tvOS"
        case .watch: return "watchOS"
        case .vision: return "visionOS"
        }
    }

    /// Short storefront badge for detail chrome ("MAC · APP STORE").
    var storefrontBadge: String {
        switch self {
        case .phone: return "IPHONE"
        case .pad: return "IPAD"
        case .mac: return "MAC"
        case .tv: return "APPLE TV"
        case .watch: return "WATCH"
        case .vision: return "VISION"
        }
    }

    func formattedMinimumOS(_ version: String?) -> String? {
        guard let version, !version.isEmpty else { return nil }
        return "\(osName) \(version)"
    }

    var identifier: String { persistenceToken }
}

struct iTunesResponse: Codable {
    let resultCount: Int
    let results: [iTunesSearchResult]
}

struct iTunesSearchResult: Codable, Identifiable, Hashable {
    let trackId: Int
    let trackName: String
    let artistName: String?
    let bundleId: String
    let version: String
    let formattedPrice: String?
    let price: Double?
    let currency: String?
    let trackViewUrl: String
    let artworkUrl60: String?
    let artworkUrl100: String?
    let artworkUrl512: String?
    let screenshotUrls: [String]?
    let ipadScreenshotUrls: [String]?
    let description: String?
    let releaseNotes: String?
    let sellerName: String?
    let genres: [String]?
    let primaryGenreName: String?
    let contentAdvisoryRating: String?
    let averageUserRating: Double?
    let userRatingCount: Int?
    let fileSizeBytes: String?
    let minimumOsVersion: String?
    let currentVersionReleaseDate: String?
    let releaseDate: String?
    let isGameCenterEnabled: Bool?
    let supportedDevices: [String]?
    let languageCodesISO2A: [String]?
    let advisories: [String]?
    let features: [String]?

    var id: Int { trackId }

    enum CodingKeys: String, CodingKey {
        case trackId, trackName, artistName, bundleId, version, formattedPrice, price, currency, trackViewUrl
        case artworkUrl60, artworkUrl100, artworkUrl512
        case screenshotUrls, ipadScreenshotUrls, description, releaseNotes
        case sellerName, genres, primaryGenreName, contentAdvisoryRating
        case averageUserRating, userRatingCount, fileSizeBytes
        case minimumOsVersion, currentVersionReleaseDate, releaseDate
        case isGameCenterEnabled, supportedDevices, languageCodesISO2A
        case advisories, features
    }

    /// Prefer family-appropriate screenshot arrays from the iTunes lookup payload.
    func screenshotURLs(for deviceFamily: DeviceFamily) -> [String] {
        switch deviceFamily {
        case .pad:
            let pad = ipadScreenshotUrls ?? []
            if !pad.isEmpty { return pad }
            return screenshotUrls ?? []
        case .phone, .mac, .tv, .watch, .vision:
            let phone = screenshotUrls ?? []
            if !phone.isEmpty { return phone }
            return ipadScreenshotUrls ?? []
        }
    }
}

private final class AMPRedirectStopper: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

extension iTunesClient {
    fileprivate func fetchPageManuallyFollowingRedirects(_ start: URL) async throws -> (Data, HTTPURLResponse) {
        let delegate = AMPRedirectStopper()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var current = start
        for _ in 0..<5 {
            var request = URLRequest(url: current)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 20
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw SearchError.invalidResponse
            }
            if (300..<400).contains(http.statusCode),
               let loc = http.value(forHTTPHeaderField: "Location"),
               let next = URL(string: loc, relativeTo: current) {
                current = next
                continue
            }
            return (data, http)
        }
        throw SearchError.invalidResponse
    }
}

@MainActor
class iTunesClient: @unchecked Sendable {
    static let shared = iTunesClient()
    private let session: URLSession
    private let baseURL = "https://itunes.apple.com"

    private init() {
        let config = URLSessionConfiguration.default
        config.connectionProxyDictionary = [
            "HTTPEnable": 0,
            "HTTPSEnable": 0,
            "SOCKSEnable": 0,
            "HTTPProxy": "",
            "HTTPSProxy": "",
            "SOCKSProxy": ""
        ]
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.tlsMaximumSupportedProtocolVersion = .TLSv13
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.networkServiceType = .responsiveData
        self.session = URLSession(configuration: config)
    }

    private func storefrontCode(for countryCode: String) -> String {
        let cc = countryCode.uppercased()
        return Apple.storeFrontCodeMap[cc] ?? "143441"
    }
    private func appsPageURL(country: String, appId: Int) -> URL {
        return URL(string: "https://apps.apple.com/\(country)/app/id\(appId)")!
    }
    private var ampTokenCache: [String: (token: String, timestamp: Date)] = [:]
    private var ampTokenInflight: [String: Task<String, Error>] = [:]
    private let ampTokenTTL: TimeInterval = 30 * 60

    private func fetchAMPTargetToken(country: String, appId: Int) async throws -> String {
        let key = country.lowercased()
        if let cached = ampTokenCache[key], Date().timeIntervalSince(cached.timestamp) < ampTokenTTL {
            return cached.token
        }
        if let inflight = ampTokenInflight[key] {
            return try await inflight.value
        }

        let task = Task { [country, appId] in
            do {
                return try await self.scrapeAMPTargetToken(country: country, appId: appId)
            } catch {
                try? await Task.sleep(nanoseconds: 600_000_000)
                return try await self.scrapeAMPTargetToken(country: country, appId: appId)
            }
        }
        ampTokenInflight[key] = task
        defer { ampTokenInflight[key] = nil }

        let token = try await task.value
        ampTokenCache[key] = (token, Date())
        return token
    }

    private func scrapeAMPTargetToken(country: String, appId: Int) async throws -> String {
        let url = appsPageURL(country: country, appId: appId)
        let (data, response) = try await fetchPageManuallyFollowingRedirects(url)
        guard response.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else {
            throw SearchError.invalidResponse
        }

        let patterns = [
            #"token%22%3A%22([^%]+)%22%7D"#,
            #""token":"([^"]+)""#,
            #"token%22%3A%22([a-zA-Z0-9_\-]+)\"#,
            #"media-api.*?token.*?([a-zA-Z0-9_\.]{50,})"#
        ]

        for pattern in patterns {
            let regex = try? NSRegularExpression(pattern: pattern, options: [])
            let range = NSRange(location: 0, length: html.utf16.count)
            if let match = regex?.firstMatch(in: html, options: [], range: range), match.numberOfRanges >= 2,
               let tokenRange = Range(match.range(at: 1), in: html) {
                let token = String(html[tokenRange])
                if !token.isEmpty {
                    return token
                }
            }
        }

        throw SearchError.invalidResponse
    }

    func search(
        term: String,
        limit: Int = 50,
        countryCode: String = "",
        deviceFamily: DeviceFamily = .phone
    ) async throws -> [iTunesSearchResult]? {
        switch try await searchCatalog(
            term: term,
            limit: limit,
            countryCode: countryCode,
            deviceFamily: deviceFamily
        ) {
        case .results(let hits):
            return hits
        case .emptyCatalog:
            return nil
        case .familyUnavailable:
            throw SearchError.deviceFamilyUnavailable(deviceFamily)
        }
    }

    /// Prefer this over `search` when the UI must tell empty catalog apart from an unsupported family.
    func searchCatalog(
        term: String,
        limit: Int = 50,
        countryCode: String = "",
        deviceFamily: DeviceFamily = .phone
    ) async throws -> DeviceCatalogSearchResult {
        let primary = await searchEntityOutcome(
            term: term,
            limit: limit,
            countryCode: countryCode,
            entity: deviceFamily.softwareType
        )
        if case .results(let hits) = primary {
            return .results(hits)
        }
        // Transport failures are not "family unsupported" — surface as network errors.
        if case .transport(let error) = primary {
            throw SearchError.networkError(error)
        }

        if let fallback = deviceFamily.softwareTypeFallback {
            let secondary = await searchEntityOutcome(
                term: term,
                limit: limit,
                countryCode: countryCode,
                entity: fallback
            )
            if case .results(let hits) = secondary {
                return .results(hits)
            }
            if case .transport(let error) = secondary {
                // Primary was empty/unavailable and fallback couldn't be reached — keep
                // the transport error rather than labeling the family unsupported.
                if case .empty = primary {
                    throw SearchError.networkError(error)
                }
            }
            // Primary entity rejected and fallback also empty/unavailable → family unsupported
            // for this storefront (not merely "no matches").
            if case .unavailable = primary {
                return .familyUnavailable
            }
            if case .empty = primary, case .unavailable = secondary {
                return .familyUnavailable
            }
            return .emptyCatalog
        }

        if case .unavailable = primary {
            return .familyUnavailable
        }
        return .emptyCatalog
    }

    private enum EntitySearchOutcome {
        case results([iTunesSearchResult])
        case empty
        /// Storefront / entity rejected (HTTP non-200, unparseable entity response).
        case unavailable
        /// Transient network / transport failure — not "family unsupported".
        case transport(Error)
    }

    private func searchEntityOutcome(
        term: String,
        limit: Int,
        countryCode: String,
        entity: String
    ) async -> EntitySearchOutcome {
        do {
            let hits = try await search(
                term: term,
                limit: limit,
                countryCode: countryCode,
                entity: entity
            )
            if let hits, !hits.isEmpty { return .results(hits) }
            return .empty
        } catch let urlError as URLError {
            switch urlError.code {
            case .badServerResponse, .cannotParseResponse, .badURL:
                return .unavailable
            default:
                return .transport(urlError)
            }
        } catch {
            return .transport(error)
        }
    }

    private func search(
        term: String,
        limit: Int,
        countryCode: String,
        entity: String
    ) async throws -> [iTunesSearchResult]? {
        var components = URLComponents(string: "\(baseURL)/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "country", value: countryCode.lowercased()),
            URLQueryItem(name: "media", value: "software"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = components.url else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("iTunes/12.12.0 (Macintosh; OS X 10.15.7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let decoder = JSONDecoder()
        let iTunesResponse = try decoder.decode(iTunesResponse.self, from: data)
        return iTunesResponse.results.isEmpty ? nil : iTunesResponse.results
    }

    func lookup(
        bundleIdentifier: String,
        countryCode: String = "",
        deviceFamily: DeviceFamily = .phone
    ) async throws -> iTunesSearchResult? {
        if let hit = try await lookup(
            bundleIdentifier: bundleIdentifier,
            countryCode: countryCode,
            entity: deviceFamily.softwareType
        ) {
            return hit
        }
        if let fallback = deviceFamily.softwareTypeFallback {
            return try await lookup(
                bundleIdentifier: bundleIdentifier,
                countryCode: countryCode,
                entity: fallback
            )
        }
        return nil
    }

    private func lookup(
        bundleIdentifier: String,
        countryCode: String,
        entity: String
    ) async throws -> iTunesSearchResult? {
        var components = URLComponents(string: "\(baseURL)/lookup")!
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIdentifier),
            URLQueryItem(name: "country", value: countryCode.lowercased()),
            URLQueryItem(name: "media", value: "software"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = components.url else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("iTunes/12.12.0 (Macintosh; OS X 10.15.7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let decoder = JSONDecoder()
        let iTunesResponse = try decoder.decode(iTunesResponse.self, from: data)
        return iTunesResponse.resultCount > 0 ? iTunesResponse.results.first : nil
    }

    func lookup(
        trackId: Int,
        countryCode: String = "",
        deviceFamily: DeviceFamily = .phone
    ) async throws -> iTunesSearchResult? {
        if let hit = try await lookup(
            trackId: trackId,
            countryCode: countryCode,
            entity: deviceFamily.softwareType
        ) {
            return hit
        }
        if let fallback = deviceFamily.softwareTypeFallback {
            return try await lookup(
                trackId: trackId,
                countryCode: countryCode,
                entity: fallback
            )
        }
        return nil
    }

    private func lookup(
        trackId: Int,
        countryCode: String,
        entity: String
    ) async throws -> iTunesSearchResult? {
        var components = URLComponents(string: "\(baseURL)/lookup")!
        components.queryItems = [
            URLQueryItem(name: "id", value: String(trackId)),
            URLQueryItem(name: "country", value: countryCode.lowercased()),
            URLQueryItem(name: "media", value: "software"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = components.url else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("iTunes/12.12.0 (Macintosh; OS X 10.15.7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let decoder = JSONDecoder()
        let iTunesResponse = try decoder.decode(iTunesResponse.self, from: data)
        return iTunesResponse.resultCount > 0 ? iTunesResponse.results.first : nil
    }

    enum ReviewSort: String { case mostRecent = "mostRecent", mostHelpful = "mostHelpful" }
    struct AppReview: Codable, Identifiable, Hashable {
        let id: String
        let userName: String
        let userUrl: String
        let version: String
        let score: Int
        let title: String
        let text: String
        let url: String
        let updated: String
    }
    func reviews(
        id: Int,
        country: String = "",
        page: Int = 1,
        sort: ReviewSort = .mostRecent
    ) async throws -> [AppReview] {
        let url = URL(string: "https://itunes.apple.com/\(country.isEmpty ? "us" : country)/rss/customerreviews/page=\(page)/id=\(id)/sortby=\(sort.rawValue)/json")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw SearchError.invalidResponse }

        let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any]
        let feed = json?["feed"] as? [String: Any]
        let entries = (feed?["entry"] as? [[String: Any]]) ?? []
        let map: ( [String: Any] ) -> AppReview? = { entry in
            guard let id = (entry["id"] as? [String: Any])?["label"] as? String,
                  let author = entry["author"] as? [String: Any],
                  let name = (author["name"] as? [String: Any])?["label"] as? String,
                  let uri = (author["uri"] as? [String: Any])?["label"] as? String,
                  let version = ((entry["im:version"] as? [String: Any])?["label"]) as? String,
                  let ratingStr = ((entry["im:rating"] as? [String: Any])?["label"]) as? String,
                  let rating = Int(ratingStr),
                  let title = (entry["title"] as? [String: Any])?["label"] as? String,
                  let text = (entry["content"] as? [String: Any])?["label"] as? String,
                  let link = (entry["link"] as? [String: Any])?["attributes"] as? [String: Any],
                  let href = link["href"] as? String,
                  let updated = (entry["updated"] as? [String: Any])?["label"] as? String
            else { return nil }
            return AppReview(id: id, userName: name, userUrl: uri, version: version, score: rating, title: title, text: text, url: href, updated: updated)
        }
        return entries.compactMap(map)
    }

    struct AppVersionInfo: Codable, Identifiable, Hashable {

        let version: String

        let releaseDate: Date

        let releaseNotes: String?

        var id: String { "\(version)_\(releaseDate.timeIntervalSince1970)" }

        var formattedDate: String {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: releaseDate)
        }

        enum CodingKeys: String, CodingKey {
            case version = "versionDisplay"
            case releaseDate = "releaseDate"
            case releaseNotes = "releaseNotes"
            case releaseTimestamp = "releaseTimestamp"
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(version, forKey: .version)
            try container.encodeIfPresent(releaseNotes, forKey: .releaseNotes)

            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let dateString = formatter.string(from: releaseDate)
            try container.encode(dateString, forKey: .releaseDate)
        }

        init(version: String, releaseDate: Date, releaseNotes: String?) {
            self.version = version
            self.releaseDate = releaseDate
            self.releaseNotes = releaseNotes
        }

        private enum AltKeys: String, CodingKey {
            case version
            case releaseDate
            case releaseTimestamp
        }

        static func parseDateString(_ raw: String) -> Date? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }

            let withFraction = ISO8601DateFormatter()
            withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFraction.date(from: trimmed) { return date }

            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = plain.date(from: trimmed) { return date }

            for pattern in ["yyyy-MM-dd'T'HH:mm:ss'Z'", "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", "yyyy-MM-dd"] {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = pattern
                if let date = formatter.date(from: trimmed) { return date }
            }
            return nil
        }

        static func parseTimestamp(_ value: Double) -> Date {
            let seconds = value > 1_000_000_000_000 ? value / 1000.0 : value
            return Date(timeIntervalSince1970: seconds)
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)

            if let display = try? container.decode(String.self, forKey: .version) {
                version = display
            } else {
                let alt = try decoder.container(keyedBy: AltKeys.self)
                version = try alt.decode(String.self, forKey: .version)
            }

            releaseNotes = try? container.decodeIfPresent(String.self, forKey: .releaseNotes)

            var parsed: Date?

            if let raw = try? container.decode(String.self, forKey: .releaseDate) {
                parsed = Self.parseDateString(raw)
            }
            if parsed == nil, let number = try? container.decode(Double.self, forKey: .releaseDate) {
                parsed = Self.parseTimestamp(number)
            }
            if parsed == nil, let raw = try? container.decode(String.self, forKey: .releaseTimestamp) {
                if let seconds = TimeInterval(raw) {
                    parsed = Self.parseTimestamp(seconds)
                } else {
                    parsed = Self.parseDateString(raw)
                }
            }
            if parsed == nil, let number = try? container.decode(Double.self, forKey: .releaseTimestamp) {
                parsed = Self.parseTimestamp(number)
            }

            releaseDate = parsed ?? .distantPast
        }
    }

    func versionHistory(
        id: Int,
        country: String = "US",
        deviceFamily: DeviceFamily = .phone
    ) async throws -> [AppVersionInfo] {
        let countryCode = country.isEmpty ? "US" : country

        if let versions = try? await fetchVersionHistoryFromAMPApi(
            id: id,
            country: countryCode,
            deviceFamily: deviceFamily
        ), !versions.isEmpty {
            return Self.sortVersionInfo(versions)
        }

        if let versions = try? await fetchVersionHistoryFromLookupApi(id: id, country: countryCode), !versions.isEmpty {
            return Self.sortVersionInfo(versions)
        }

        throw SearchError.invalidResponse
    }

    private func fetchVersionHistoryFromAMPApi(
        id: Int,
        country: String,
        deviceFamily: DeviceFamily
    ) async throws -> [AppVersionInfo] {
        let token = try await fetchAMPTargetToken(country: country, appId: id)
        let urlString = "https://amp-api-edge.apps.apple.com/v1/catalog/\(country.lowercased())/apps/\(id)?platform=web&extend=versionHistory"
        guard let url = URL(string: urlString) else {
            throw SearchError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.setValue("https://apps.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw SearchError.invalidResponse
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataArray = json["data"] as? [[String: Any]],
              let firstApp = dataArray.first,
              let attributes = firstApp["attributes"] as? [String: Any] else {
            throw SearchError.invalidResponse
        }

        if let platformAttrs = attributes["platformAttributes"] as? [String: Any] {
            // Prefer the selected device family's AMP keys before falling back.
            var keys = deviceFamily.ampPlatformKeys
            // Prefer the selected family's keys first; only then fall back to other platforms.
            // Don't append iOS keys ahead of TV/Watch/Mac/Vision — that reintroduces wrong history.
            let sharedFallback = [
                "ios", "iPhone OS", "ipad",
                "appleTV", "tvos", "tvOS",
                "mac", "osx", "macos",
                "watch", "watchOS", "watchos",
                "visionOS", "xros", "reality"
            ]
            for fallback in sharedFallback where !keys.contains(fallback) {
                keys.append(fallback)
            }
            for platformKey in keys {
                if let platform = platformAttrs[platformKey] as? [String: Any],
                   let versions = platform["versionHistory"] as? [Any], !versions.isEmpty {
                    return try parseVersionHistory(from: versions)
                }
            }
        }

        if let versions = attributes["versionHistory"] as? [Any], !versions.isEmpty {
            return try parseVersionHistory(from: versions)
        }

        if let relationships = attributes["platformAttributes"] as? [String: Any] ?? attributes["relationships"] as? [String: Any] {
            for (_, value) in relationships {
                if let dict = value as? [String: Any],
                   let versions = dict["versionHistory"] as? [Any], !versions.isEmpty {
                    return try parseVersionHistory(from: versions)
                }
            }
        }

        throw SearchError.invalidResponse
    }

    private func fetchVersionHistoryFromLookupApi(id: Int, country: String) async throws -> [AppVersionInfo] {
        let url = URL(string: "\(baseURL)/lookup?id=\(id)&country=\(country.lowercased())")!
        let (data, _) = try await session.data(from: url)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let firstResult = results.first else {
            throw SearchError.invalidResponse
        }

        var versions: [AppVersionInfo] = []

        if let version = firstResult["version"] as? String,
           let currentVersionReleaseDate = firstResult["currentVersionReleaseDate"] as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let releaseDate = formatter.date(from: currentVersionReleaseDate) ?? Date()

            let versionInfo = AppVersionInfo(
                version: version,
                releaseDate: releaseDate,
                releaseNotes: firstResult["releaseNotes"] as? String
            )
            versions.append(versionInfo)
        }

        if let versionHistory = firstResult["versionHistory"] as? [[String: Any]] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

            for item in versionHistory {
                if let version = item["version"] as? String,
                   let releaseDateStr = item["releaseDate"] as? String,
                   let releaseDate = formatter.date(from: releaseDateStr) {
                    let versionInfo = AppVersionInfo(
                        version: version,
                        releaseDate: releaseDate,
                        releaseNotes: item["releaseNotes"] as? String
                    )
                    versions.append(versionInfo)
                }
            }
        }

        return versions.sorted { $0.releaseDate > $1.releaseDate }
    }

    private func parseVersionHistory(from jsonArray: [Any]) throws -> [AppVersionInfo] {
        let decoder = JSONDecoder()
        let data = try JSONSerialization.data(withJSONObject: jsonArray)
        let decoded = try decoder.decode([AppVersionInfo].self, from: data)
        return Self.sortVersionInfo(decoded)
    }

    private static func sortVersionInfo(_ items: [AppVersionInfo]) -> [AppVersionInfo] {
        items.sorted { lhs, rhs in
            if lhs.releaseDate != rhs.releaseDate {
                return lhs.releaseDate > rhs.releaseDate
            }
            return lhs.version.compare(rhs.version, options: .numeric) == .orderedDescending
        }
    }

    struct SuggestTerm: Codable, Identifiable, Hashable { let term: String; var id: String { term } }

    func suggest(term: String) async throws -> [SuggestTerm] {
        var components = URLComponents(string: "https://search.itunes.apple.com/WebObjects/MZSearchHints.woa/wa/hints")
        components?.queryItems = [URLQueryItem(name: "clientApplication", value: "Software"),
                                  URLQueryItem(name: "term", value: term)]
        guard let url = components?.url else { return [] }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw SearchError.invalidResponse }
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = plist as? [String: Any],
              let arr = ((dict["plist"] as? [String: Any])?["dict"] as? [String: Any])?["array"] as? [[String: Any]] ?? (dict["array"] as? [[String: Any]]),
              let list = arr.first? ["dict"] as? [[String: Any]] else { return [] }
        var terms: [SuggestTerm] = []
        for entry in list {
            if let s = entry["string"] as? [String], let t = s.first { terms.append(SuggestTerm(term: t)) }
        }
        return terms
    }
}

extension iTunesSearchResult {

    var name: String { trackName }
}
