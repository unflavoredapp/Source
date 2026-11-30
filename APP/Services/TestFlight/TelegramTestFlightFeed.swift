import Foundation

/// Public TestFlight invite scraped from a Telegram channel preview (`t.me/s/...`).
struct TelegramTestFlightInvite: Identifiable, Hashable, Sendable {
    var id: String { code }
    let code: String
    var name: String
    let joinURL: URL
    let postedAt: Date?
    let rawText: String
    let channel: String
    var iconURL: URL?
    var bundleId: String?
    /// Already in the signed-in TestFlight catalog.
    var isInCatalog: Bool
    /// Installed on this device (bundle match via LSApplicationWorkspace).
    var isInstalled: Bool

    var searchBlob: String {
        "\(name) \(code) \(bundleId ?? "") \(rawText)".lowercased()
    }

    var hasResolvedName: Bool {
        !name.isEmpty && !name.hasPrefix("TestFlight ")
    }
}

/// Loads public `testflight.apple.com/join/…` posts from Telegram’s HTML preview pages.
@MainActor
final class TelegramTestFlightFeed: ObservableObject {
    static let shared = TelegramTestFlightFeed()

    /// Default channel from the user’s example (`https://t.me/TestFlight1110`).
    static let defaultChannel = "TestFlight1110"

    @Published private(set) var invites: [TelegramTestFlightInvite] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var error: String?
    @Published private(set) var channel = TelegramTestFlightFeed.defaultChannel

    private var nextBefore: String?
    private var seenCodes = Set<String>()
    private var enriching = Set<String>()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Accept": "text/html,application/xhtml+xml"
        ]
        return URLSession(configuration: config)
    }()

    private let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    func reload(channel: String = TelegramTestFlightFeed.defaultChannel) async {
        let trimmed = channel.trimmingCharacters(in: CharacterSet(charactersIn: "@/ "))
            .replacingOccurrences(of: "https://t.me/", with: "")
            .replacingOccurrences(of: "http://t.me/", with: "")
            .replacingOccurrences(of: "t.me/", with: "")
        let slug = trimmed.split(separator: "/").first.map(String.init) ?? Self.defaultChannel
        self.channel = slug.isEmpty ? Self.defaultChannel : slug
        invites = []
        seenCodes = []
        enriching = []
        nextBefore = nil
        error = nil
        isLoading = true
        defer { isLoading = false }
        do {
            try await fetchPage(before: nil)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadMoreIfNeeded() async {
        guard !isLoading, !isLoadingMore, let before = nextBefore, !before.isEmpty else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            try await fetchPage(before: before)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Re-match invites against the signed-in catalog / on-device installs after a join.
    func refreshOwnership() {
        invites = invites.map { annotateOwnership($0) }
    }

    func markJoined(code: String, name: String?, bundleID: String?, appID: String?) {
        guard let idx = invites.firstIndex(where: { $0.code == code }) else {
            refreshOwnership()
            return
        }
        var invite = invites[idx]
        if let name, !name.isEmpty {
            invite.name = name
        }
        if let bundleID, !bundleID.isEmpty {
            invite.bundleId = bundleID
        }
        invite.isInCatalog = true
        if let bundle = invite.bundleId, !bundle.isEmpty {
            invite.isInstalled = AppInstallationManager.shared.isAppInstalled(bundleIdentifier: bundle)
        }
        invites[idx] = invite
        refreshOwnership()
        _ = appID
    }

    private func fetchPage(before: String?) async throws {
        var components = URLComponents(string: "https://t.me/s/\(channel)")!
        if let before, !before.isEmpty {
            components.queryItems = [URLQueryItem(name: "before", value: before)]
        }
        guard let url = components.url else {
            throw URLError(.badURL)
        }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw URLError(.cannotDecodeContentData)
        }
        let parsed = parseInvites(from: html, channel: channel).map { annotateOwnership($0) }
        var appended: [TelegramTestFlightInvite] = []
        for invite in parsed where seenCodes.insert(invite.code).inserted {
            appended.append(invite)
        }
        if !appended.isEmpty {
            invites.append(contentsOf: appended)
            Task { await enrichInvites(codes: appended.map(\.code)) }
        }
        nextBefore = parsePrevBefore(from: html)
    }

    /// Match against signed-in TF catalog + on-device install state.
    private func annotateOwnership(_ invite: TelegramTestFlightInvite) -> TelegramTestFlightInvite {
        var updated = invite
        let catalog = TestFlightDownloadManager.shared.apps
        if let match = catalogMatch(for: invite.name, bundleId: invite.bundleId, in: catalog) {
            updated.isInCatalog = true
            if updated.bundleId?.isEmpty != false {
                updated.bundleId = match.bundle.isEmpty ? updated.bundleId : match.bundle
            }
            if updated.iconURL == nil {
                updated.iconURL = match.iconURL
            }
            if !updated.hasResolvedName {
                updated.name = match.name
            }
        }
        if let bundle = updated.bundleId, !bundle.isEmpty {
            updated.isInstalled = AppInstallationManager.shared.isAppInstalled(bundleIdentifier: bundle)
        }
        return updated
    }

    private func catalogMatch(for name: String, bundleId: String?, in catalog: [TestFlightApp]) -> TestFlightApp? {
        if let bundleId, !bundleId.isEmpty,
           let byBundle = catalog.first(where: { $0.bundle.caseInsensitiveCompare(bundleId) == .orderedSame }) {
            return byBundle
        }
        let needle = normalizeName(name)
        guard !needle.isEmpty, !needle.hasPrefix("testflight ") else { return nil }
        return catalog.first { app in
            let candidate = normalizeName(app.name)
            return candidate == needle || candidate.contains(needle) || needle.contains(candidate)
        }
    }

    private func normalizeName(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func enrichInvites(codes: [String]) async {
        // Claim codes on the MainActor first — withTaskGroup's body is @Sendable
        // and cannot mutate main-actor-isolated `enriching` / `invites`.
        var remaining: [String] = []
        remaining.reserveCapacity(codes.count)
        for code in codes where enriching.insert(code).inserted {
            remaining.append(code)
        }
        guard !remaining.isEmpty else { return }

        let session = self.session
        await withTaskGroup(of: (String, JoinMetadata?).self) { group in
            var index = 0
            var inFlight = 0

            func fill() {
                while inFlight < 4, index < remaining.count {
                    let code = remaining[index]
                    index += 1
                    inFlight += 1
                    group.addTask {
                        let meta = await Self.fetchJoinMetadata(code: code, session: session)
                        return (code, meta)
                    }
                }
            }

            fill()
            for await (code, meta) in group {
                inFlight -= 1
                await applyEnrichment(code: code, meta: meta)
                fill()
            }
        }
    }

    private func applyEnrichment(code: String, meta: JoinMetadata?) {
        if let meta, let idx = invites.firstIndex(where: { $0.code == code }) {
            var invite = invites[idx]
            if let title = meta.name, !title.isEmpty {
                invite.name = title
            }
            if let icon = meta.iconURL {
                invite.iconURL = icon
            }
            invites[idx] = annotateOwnership(invite)
        }
        enriching.remove(code)
    }

    private struct JoinMetadata: Sendable {
        let name: String?
        let iconURL: URL?
    }

    private nonisolated static func fetchJoinMetadata(code: String, session: URLSession) async -> JoinMetadata? {
        guard let url = URL(string: "https://testflight.apple.com/join/\(code)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode),
                  let html = String(data: data, encoding: .utf8) else { return nil }
            let ogTitle = firstMatchStatic(#"<meta[^>]+property="og:title"[^>]+content="([^"]+)""#, in: html)
                ?? firstMatchStatic(#"<meta[^>]+content="([^"]+)"[^>]+property="og:title""#, in: html)
            let ogImage = firstMatchStatic(#"<meta[^>]+property="og:image"[^>]+content="([^"]+)""#, in: html)
                ?? firstMatchStatic(#"<meta[^>]+content="([^"]+)"[^>]+property="og:image""#, in: html)
            let name = ogTitle.flatMap { title -> String? in
                if let m = firstMatchStatic(#"[Jj]oin the (.+?) beta"#, in: title) {
                    return decodeHTMLStatic(m)
                }
                let trimmed = title
                    .replacingOccurrences(of: " - TestFlight - Apple", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : decodeHTMLStatic(trimmed)
            }
            let icon = ogImage.flatMap { URL(string: $0.replacingOccurrences(of: "&amp;", with: "&")) }
            if name == nil && icon == nil { return nil }
            return JoinMetadata(name: name, iconURL: icon)
        } catch {
            return nil
        }
    }

    private func parsePrevBefore(from html: String) -> String? {
        guard let href = firstMatch(#"rel="prev"\s+href="([^"]+)""#, in: html) else { return nil }
        guard let comps = URLComponents(string: href) else { return nil }
        return comps.queryItems?.first(where: { $0.name == "before" })?.value
    }

    private func parseInvites(from html: String, channel: String) -> [TelegramTestFlightInvite] {
        // Split on the message wrap — NOT the bare `tgme_widget_message` token (that
        // also appears inside `tgme_widget_message_text` / `_link_preview` and breaks parsing).
        let parts = html.components(separatedBy: #"class="tgme_widget_message "#)
        guard parts.count > 1 else { return [] }
        var results: [TelegramTestFlightInvite] = []
        for part in parts.dropFirst() {
            let codes = matchAll(#"https://testflight\.apple\.com/join/([A-Za-z0-9]+)"#, in: part)
                .compactMap { $0.count > 1 ? $0[1] : nil }
            guard let code = codes.first,
                  let joinURL = URL(string: "https://testflight.apple.com/join/\(code)") else { continue }

            let textHTML = firstMatch(
                #"tgme_widget_message_text[^>]*>(.*?)</div>"#,
                in: part,
                dotMatchesNewlines: true
            ) ?? ""
            let text = decodeHTML(stripTags(textHTML))
            var name = extractName(from: text) ?? "TestFlight \(code)"

            // Telegram link-preview thumbnail (often the App Store artwork).
            let thumb = firstMatch(
                #"link_preview_image[^>]*background-image:url\('([^']+)'\)"#,
                in: part,
                dotMatchesNewlines: true
            )
            let previewIcon = thumb.flatMap { URL(string: $0.hasPrefix("//") ? "https:\($0)" : $0) }

            let dateRaw = firstMatch(#"datetime="([^"]+)""#, in: part)
            let postedAt = dateRaw.flatMap { isoFractional.date(from: $0) ?? isoBasic.date(from: $0) }

            results.append(
                TelegramTestFlightInvite(
                    code: code,
                    name: name,
                    joinURL: joinURL,
                    postedAt: postedAt,
                    rawText: text,
                    channel: channel,
                    iconURL: previewIcon,
                    bundleId: nil,
                    isInCatalog: false,
                    isInstalled: false
                )
            )
        }
        return results
    }

    private func extractName(from text: String) -> String? {
        if let join = firstMatch(#"[Jj]oin the (.+?) beta on"#, in: text) {
            let cleaned = join.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        let tags = matchAll(#"#([^\s#]+)"#, in: text).compactMap { $0.count > 1 ? $0[1] : nil }
            .filter { $0.lowercased() != "testflight" }
        if !tags.isEmpty {
            return tags.prefix(4).joined(separator: " ")
        }
        return nil
    }

    private func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func decodeHTML(_ text: String) -> String {
        Self.decodeHTMLStatic(text)
    }

    private nonisolated static func decodeHTMLStatic(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private func firstMatch(_ pattern: String, in text: String, dotMatchesNewlines: Bool = false) -> String? {
        matchAll(pattern, in: text, dotMatchesNewlines: dotMatchesNewlines)
            .first
            .flatMap { $0.count > 1 ? $0[1] : $0.first }
    }

    private nonisolated static func firstMatchStatic(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private func matchAll(_ pattern: String, in text: String, dotMatchesNewlines: Bool = false) -> [[String]] {
        var options: NSRegularExpression.Options = []
        if dotMatchesNewlines { options.insert(.dotMatchesLineSeparators) }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range).map { match in
            (0..<match.numberOfRanges).compactMap { idx in
                guard let r = Range(match.range(at: idx), in: text) else { return nil }
                return String(text[r])
            }
        }
    }
}
