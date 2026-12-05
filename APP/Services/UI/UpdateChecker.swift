import Foundation
import UIKit

struct AppReleaseAsset: Decodable, Sendable {
    let name: String
    let size: Int64
    let browserDownloadURL: URL

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
    }
}

struct AppRelease: Decodable, Identifiable, Sendable {
    let id: Int
    let tagName: String
    let name: String?
    let body: String?
    let prerelease: Bool
    let draft: Bool
    let htmlURL: URL
    let assets: [AppReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case body
        case prerelease
        case draft
        case assets
        case tagName = "tag_name"
        case htmlURL = "html_url"
    }

    var version: String {
        tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
    }
}

/// Latest app update published on unlicense.cc (`GET /updates`).
struct UpdateManifest: Equatable, Sendable {
    var version: String
    var build: String?
    var name: String
    var bundleID: String
    var iconURL: URL?
    var changelog: String?
    var ipaURL: URL?
    var size: Int64
    var pageURL: URL

    var hasIPA: Bool { ipaURL != nil }
}

/// Lightweight feed published at https://unlicense.cc/updates (JSON).
private struct UnlicenseUpdateFeed: Decodable {
    let version: String
    let build: String?
    let url: URL?
    let html_url: URL?
    let notes: String?
    let body: String?
    let changelog: String?
    let ipa: URL?
    let name: String?
    let bundle_id: String?
    let bundleId: String?
    let icon: URL?
    let icon_url: URL?
    let size: Int64?

    var pageURL: URL {
        html_url ?? url ?? URL(string: "https://unlicense.cc/updates")!
    }

    var resolvedBundleID: String {
        bundle_id ?? bundleId ?? Bundle.main.bundleIdentifier ?? AirShareBrand.bundleID
    }

    var resolvedIcon: URL? { icon ?? icon_url }

    var resolvedChangelog: String? {
        let text = (changelog ?? notes ?? body)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (text?.isEmpty == false) ? text : nil
    }

    var asManifest: UpdateManifest {
        let tag = version.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        return UpdateManifest(
            version: tag,
            build: build,
            name: name ?? "AirShare",
            bundleID: resolvedBundleID,
            iconURL: resolvedIcon,
            changelog: resolvedChangelog,
            ipaURL: ipa,
            size: size ?? 0,
            pageURL: pageURL
        )
    }

    var asRelease: AppRelease {
        let tag = version.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        var assets: [AppReleaseAsset] = []
        if let ipa {
            assets.append(AppReleaseAsset(
                name: ipa.lastPathComponent,
                size: size ?? 0,
                browserDownloadURL: ipa
            ))
        }
        return AppRelease(
            id: tag.hashValue,
            tagName: tag,
            name: name ?? "\(AirShareBrand.displayName) \(tag)",
            body: resolvedChangelog,
            prerelease: false,
            draft: false,
            htmlURL: pageURL,
            assets: assets
        )
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle
        case checking
        case upToDate(String)
        case available(String, URL)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var releases: [AppRelease] = []
    @Published private(set) var manifest: UpdateManifest?
    @Published private(set) var lastCheckedAt: Date?

    /// Primary update feed — AS License API (host pending airshare.lol cutover).
    private let updatesFeed = URL(string: "https://unlicense.cc/updates")!
    private let lastCheckKey = "APP.update.lastCheckAt"

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    var currentBundleID: String {
        Bundle.main.bundleIdentifier ?? AirShareBrand.bundleID
    }

    var latestRelease: AppRelease? {
        releases.first
    }

    var changelog: [AppRelease] {
        let current = currentVersion
        return Array(releases.prefix { Self.isNewer($0.version, than: current) })
    }

    var ipaAsset: AppReleaseAsset? {
        guard let latest = latestRelease else { return nil }
        return latest.assets.first { $0.name.lowercased().hasSuffix(".ipa") } ?? latest.assets.first
    }

    var hasUpdate: Bool {
        if case .available = state { return true }
        return false
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking

        var request = URLRequest(url: updatesFeed)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let unl = InstallFingerprintStore.shared.code
        AirShareBrand.applyLicenseHeaders(to: &request, code: unl)
        request.setValue("\(AirShareBrand.userAgentPrefix)/\(currentVersion) (\(unl))", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                state = .failed("no response")
                return
            }
            guard (200...299).contains(http.statusCode) else {
                state = .failed("HTTP \(http.statusCode)")
                return
            }

            let trimmed = Self.trimJSONPayload(data)
            let decoded = try decodeFeed(from: trimmed)
            releases = decoded.releases
            manifest = decoded.manifest
            lastCheckedAt = Date()
            UserDefaults.standard.set(Date(), forKey: lastCheckKey)

            guard let latest = decoded.releases.first else {
                state = .failed("no release found")
                return
            }

            if Self.isNewer(latest.version, than: currentVersion) {
                state = .available(latest.version, latest.htmlURL)
            } else {
                state = .upToDate(latest.version)
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private static func trimJSONPayload(_ data: Data) -> Data {
        guard var text = String(data: data, encoding: .utf8) else { return data }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return Data(text.utf8)
    }

    func autoCheckIfNeeded() async {
        guard state == .idle else { return }
        if let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date,
           Date().timeIntervalSince(last) < 6 * 3600 {
            return
        }
        await check()
        UserDefaults.standard.set(Date(), forKey: lastCheckKey)
        if case .failed = state {
            state = .idle
        }
    }

    func openReleasesPage() {
        if let page = manifest?.pageURL {
            UIApplication.shared.open(page)
        } else {
            UIApplication.shared.open(updatesFeed)
        }
    }

    private struct DecodedFeed {
        let releases: [AppRelease]
        let manifest: UpdateManifest?
    }

    private func decodeFeed(from data: Data) throws -> DecodedFeed {
        let decoder = JSONDecoder()
        if let feed = try? decoder.decode(UnlicenseUpdateFeed.self, from: data) {
            return DecodedFeed(releases: [feed.asRelease], manifest: feed.asManifest)
        }
        if let list = try? decoder.decode([AppRelease].self, from: data) {
            let visible = list.filter { !$0.draft && !$0.prerelease }
            return DecodedFeed(releases: visible, manifest: nil)
        }
        if let one = try? decoder.decode(AppRelease.self, from: data), !one.draft {
            return DecodedFeed(releases: [one], manifest: nil)
        }
        throw URLError(.cannotParseResponse)
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
