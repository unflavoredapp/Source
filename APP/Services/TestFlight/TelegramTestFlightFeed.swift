import Foundation

/// Public TestFlight invite scraped from a Telegram channel preview (`t.me/s/...`).
struct TelegramTestFlightInvite: Identifiable, Hashable, Sendable {
    var id: String { code }
    let code: String
    let name: String
    let joinURL: URL
    let postedAt: Date?
    let rawText: String
    let channel: String

    var searchBlob: String {
        "\(name) \(code) \(rawText)".lowercased()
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
        let parsed = parseInvites(from: html, channel: channel)
        var appended: [TelegramTestFlightInvite] = []
        for invite in parsed where seenCodes.insert(invite.code).inserted {
            appended.append(invite)
        }
        if !appended.isEmpty {
            invites.append(contentsOf: appended)
        }
        nextBefore = parsePrevBefore(from: html)
    }

    private func parsePrevBefore(from html: String) -> String? {
        // rel="prev" href="/s/TestFlight1110?before=51518"
        guard let range = html.range(of: #"rel="prev"\s+href="([^"]+)""#, options: .regularExpression) else {
            return nil
        }
        let chunk = String(html[range])
        guard let hrefRange = chunk.range(of: #"href="([^"]+)""#, options: .regularExpression) else {
            return nil
        }
        let hrefAttr = String(chunk[hrefRange])
        let href = hrefAttr
            .replacingOccurrences(of: "href=\"", with: "")
            .replacingOccurrences(of: "\"", with: "")
        guard let comps = URLComponents(string: href) else { return nil }
        return comps.queryItems?.first(where: { $0.name == "before" })?.value
    }

    private func parseInvites(from html: String, channel: String) -> [TelegramTestFlightInvite] {
        let parts = html.components(separatedBy: "tgme_widget_message")
        guard parts.count > 1 else { return [] }
        var results: [TelegramTestFlightInvite] = []
        for part in parts.dropFirst() {
            let codes = matchAll(#"https://testflight\.apple\.com/join/([A-Za-z0-9]+)"#, in: part)
                .compactMap { $0.count > 1 ? $0[1] : nil }
            guard let code = codes.first,
                  let joinURL = URL(string: "https://testflight.apple.com/join/\(code)") else { continue }

            let textHTML = firstMatch(#"tgme_widget_message_text[^>]*>(.*?)</div>"#, in: part) ?? ""
            let text = decodeHTML(stripTags(textHTML))
            let name = extractName(from: text) ?? "TestFlight \(code)"
            let dateRaw = firstMatch(#"datetime="([^"]+)""#, in: part)
            let postedAt = dateRaw.flatMap { isoFractional.date(from: $0) ?? isoBasic.date(from: $0) }

            results.append(
                TelegramTestFlightInvite(
                    code: code,
                    name: name,
                    joinURL: joinURL,
                    postedAt: postedAt,
                    rawText: text,
                    channel: channel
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
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private func firstMatch(_ pattern: String, in text: String) -> String? {
        matchAll(pattern, in: text).first.flatMap { $0.count > 1 ? $0[1] : $0.first }
    }

    private func matchAll(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range).map { match in
            (0..<match.numberOfRanges).compactMap { idx in
                guard let r = Range(match.range(at: idx), in: text) else { return nil }
                return String(text[r])
            }
        }
    }
}
