import Foundation
import SwiftUI

nonisolated struct RepoSource: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var name: String
    var url: URL
    var iconURL: URL?
    var description: String
    var author: String?
    var appCount: Int?
    var lastFetched: Date?

    /// The built-in Delvek source is locked: it can't be removed or reordered.
    static let lockedID = "delvek"
    var isLocked: Bool { id == Self.lockedID }
}

nonisolated struct SourceApp: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let name: String
    let bundle: String
    let subtitle: String
    let version: String
    let sizeMB: String
    let updated: String
    let downloads: String
    let description: String
    let iconURL: URL?
    let downloadURL: URL?
    let screenshots: [URL]
    var featured: Bool = false
    var tintHex: String? = nil
    var beta: Bool = false                  // repo-provided "beta": true — only closed-beta members see these

    /// Flagged by the repo, or obviously a beta build by its name or bundle id.
    var isBetaBuild: Bool {
        beta || bundle.lowercased().contains(".beta") || name.lowercased().hasSuffix(" beta") || name.lowercased().contains("beta]")
    }

    // Precomputed once at parse time — never touch formatters or lowercase() in a View body.
    var updatedDate: Date? = nil
    var searchKey: String = ""
    var sizeValue: Double = 0
    var categoryRaw: String? = nil          // repo-provided "category" if any
    var category: AppCategory = .tools

    nonisolated(unsafe) private static let isoFull: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    nonisolated(unsafe) private static let isoDate: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]; return f }()

    func precomputed() -> SourceApp {
        var a = self
        a.updatedDate = Self.isoFull.date(from: updated) ?? Self.isoDate.date(from: updated)
        a.searchKey = (name + " " + subtitle + " " + bundle).lowercased()
        a.sizeValue = Double(sizeMB.split(separator: " ").first ?? "") ?? 0
        a.category = AppCategory.infer(explicit: categoryRaw, text: name + " " + subtitle + " " + description)
        return a
    }
}

/// Browse categories (chip row under News). Repo "category" wins; otherwise inferred from text.
nonisolated enum AppCategory: String, CaseIterable, Sendable, Codable {
    case all, tools, paid, jailbreak, media, social, car, emu
    var title: String { rawValue.uppercased() }
    var icon: String {
        switch self {
        case .all: return "app.badge"; case .tools: return "wrench.and.screwdriver.fill"; case .paid: return "dollarsign"
        case .jailbreak: return "lock.open.fill"; case .media: return "film.stack.fill"; case .social: return "person.3.fill"
        case .car: return "car.fill"; case .emu: return "gamecontroller.fill"
        }
    }
    private static let rules: [(AppCategory, [String])] = [
        (.jailbreak, ["jailbreak", "dopamine", "trollstore", "palera", "unc0ver", "checkra", "sileo", "cydia", "rootless", "tweak", "ellekit", "substrate"]),
        (.emu,       ["emulator", "emu ", "delta", "ppsspp", "dolphin", "retroarch", "provenance", "gba", "nds", "nintendo", "playstation", "ps1", "n64", "snes", "gamecube", "citra", "melon"]),
        (.car,       ["carplay", "car play", "car ", "vehicle", "obd", "tesla", "dash cam", "waze", "gps", "navigation", "driving", "auto "]),
        (.social,    ["social", "instagram", "snapchat", "tiktok", "twitter", "reddit", "discord", "telegram", "whatsapp", "messenger", "facebook", "threads", "bereal", "chat"]),
        (.media,     ["music", "video", "stream", "movie", "netflix", "spotify", "youtube", "audiomack", "soundcloud", "player", "podcast", "tv", "anime", "manga", "photo", "camera", "editor", "vlc"]),
        (.tools,     ["tool", "utility", "manager", "file", "vpn", "proxy", "terminal", "ssh", "signer", "sign ", "certificate", "inspector", "ipa", "installer", "downloader", "browser", "keyboard", "clean", "backup"]),
    ]
    static func infer(explicit: String?, text: String) -> AppCategory {
        if let e = explicit?.lowercased() {
            if e.contains("jail") { return .jailbreak }
            if e.contains("emu") || e.contains("game") { return .emu }
            if e.contains("car") || e.contains("auto") { return .car }
            if e.contains("social") || e.contains("messag") { return .social }
            if e.contains("media") || e.contains("music") || e.contains("video") || e.contains("photo") || e.contains("entertain") { return .media }
            if e.contains("tool") || e.contains("util") || e.contains("dev") || e.contains("product") { return .tools }
            if e.contains("paid") { return .paid }
        }
        // NFKC first: Delvek writes its tag in Unicode "mathematical bold" letters (「✓𝐏𝐀𝐈𝐃 𝐀𝐏𝐏」) that look like
        // PAID but are different characters; compatibility mapping turns them back into plain "PAID APP".
        let t = text.precomposedStringWithCompatibilityMapping.lowercased()
        // Normalise so "「✓PAID APP」", "PAID  APP", "Paid-App", fullwidth spaces etc. all collapse to "paidapp".
        let squashed = t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map { Character($0) }
        let flat = String(squashed)
        if flat.contains("paidapp") || flat.contains("paidversion") || flat.contains("paidunlock") || flat.contains("paidfree")
            || t.contains("✓paid") || t.contains("✓ paid") || t.contains("$ paid") || t.contains("paid ipa") { return .paid }
        for (cat, keys) in rules where keys.contains(where: { t.contains($0) }) { return cat }
        return .tools
    }
}

nonisolated enum VersionCompare {
    /// Marketing components + optional build (`1.2.3 (120)`, `1.2.3_120`, `1.2.3 build 120`).
    struct Components: Comparable, Equatable, Sendable {
        let marketing: [Int]
        let build: Int

        static func < (lhs: Components, rhs: Components) -> Bool {
            for i in 0..<max(lhs.marketing.count, rhs.marketing.count) {
                let a = i < lhs.marketing.count ? lhs.marketing[i] : 0
                let b = i < rhs.marketing.count ? rhs.marketing[i] : 0
                if a != b { return a < b }
            }
            return lhs.build < rhs.build
        }
    }

    static func parse(_ raw: String) -> Components {
        var work = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if work.hasPrefix("v") { work.removeFirst() }

        var build = 0

        if let open = work.lastIndex(of: "("),
           let close = work[open...].firstIndex(of: ")") {
            let inside = work[work.index(after: open)..<close]
            let digits = inside.filter(\.isNumber)
            if let n = Int(digits), !digits.isEmpty { build = n }
            work = String(work[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if build == 0 {
            let tokens = work.split(whereSeparator: { $0.isWhitespace })
            if tokens.count >= 2,
               tokens[tokens.count - 2] == "build" || tokens[tokens.count - 2] == "b",
               let n = Int(tokens[tokens.count - 1].filter(\.isNumber)),
               !tokens[tokens.count - 1].filter(\.isNumber).isEmpty {
                build = n
                work = tokens.dropLast(2).joined(separator: ".")
            }
        }

        if build == 0, let us = work.lastIndex(of: "_") {
            let after = work[work.index(after: us)...]
            if !after.isEmpty, after.allSatisfy(\.isNumber), let n = Int(after) {
                build = n
                work = String(work[..<us])
            }
        }

        let marketing = work
            .split(separator: ".")
            .map { Int($0.prefix(while: \.isNumber)) ?? 0 }

        if marketing.isEmpty {
            let fallback = work.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            return Components(marketing: fallback.isEmpty ? [0] : fallback, build: build)
        }
        return Components(marketing: marketing, build: build)
    }

    /// true when `remote` is newer than `local` (marketing first, then build).
    static func isNewer(remote: String, than local: String) -> Bool {
        let a = parse(remote), b = parse(local)
        if a == b { return false }
        if a.marketing == [0], b.marketing == [0],
           remote.isEmpty || remote == "—" || local.isEmpty || local == "—" {
            return !remote.isEmpty && remote != "—" && remote != local
        }
        return a > b
    }

    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = parse(lhs), b = parse(rhs)
        if a < b { return .orderedAscending }
        if b < a { return .orderedDescending }
        return .orderedSame
    }
}

/// One app = one bundle id; a source can list many versions of it.
nonisolated struct AppGroup: Identifiable, Equatable, Sendable {
    let bundle: String
    let versions: [SourceApp]          // newest first
    var id: String { bundle }
    var latest: SourceApp { versions[0] }

    static func group(_ apps: [SourceApp]) -> [AppGroup] {
        var order: [String] = []
        var dict: [String: [SourceApp]] = [:]
        for a in apps {
            if dict[a.bundle] == nil { order.append(a.bundle) }
            if !(dict[a.bundle]?.contains { $0.version == a.version } ?? false) { dict[a.bundle, default: []].append(a) }
        }
        return order.map { b in
            AppGroup(bundle: b, versions: dict[b]!.sorted {
                let d0 = $0.updatedDate ?? .distantPast, d1 = $1.updatedDate ?? .distantPast
                if d0 != d1 { return d0 > d1 }
                return $0.version.compare($1.version, options: .numeric) == .orderedDescending
            })
        }
    }
}

nonisolated struct SourceNews: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let title: String
    let caption: String
    let imageURL: URL?
    let url: URL?
    let appID: String?
    let date: String
    let tintHex: String?
    // Admin-built cards: longer text, a bullet list and an optional IPA to download or sign.
    var description: String = ""
    var features: [String] = []
    var ipaURL: URL? = nil
    var ipaSize: Int = 0
    var ipaVersion: String = ""
}

// MARK: - Parser (ported from AirShare's RepoParser; accepts many repo.json dialects)

nonisolated enum RepoParser {
    struct ParsedRepo: Sendable {
        let name: String
        let iconURL: URL?
        let description: String?
        let author: String?
        let apps: [SourceApp]
        let news: [SourceNews]
        // Built once (off the main thread) so the list, sort and search are free at render time.
        let groups: [AppGroup]
        let byUpdated: [AppGroup]
        let byName: [AppGroup]
        let bySize: [AppGroup]
        let featuredNews: [SourceNews]
        let groupIndex: [String: Int]
        let staffPicks: [String]          // bundle ids, in the order the source lists them
        let staff: [AppGroup]
        let categoryCounts: [AppCategory: Int]   // apps per chip (one per app, not per version); .all = every app

        init(name: String, iconURL: URL?, description: String?, author: String?, apps rawApps: [SourceApp], news: [SourceNews], staffPicks: [String] = [], alreadyPrecomputed: Bool = false) {
            self.name = name; self.iconURL = iconURL; self.description = description; self.author = author
            let apps = alreadyPrecomputed ? rawApps : rawApps.map { $0.precomputed() }
            self.apps = apps
            self.news = news
            let g = AppGroup.group(apps)
            groups = g
            byUpdated = g.sorted { ($0.latest.updatedDate ?? .distantPast) > ($1.latest.updatedDate ?? .distantPast) }
            byName    = g.sorted { $0.latest.name.localizedCaseInsensitiveCompare($1.latest.name) == .orderedAscending }
            bySize    = g.sorted { $0.latest.sizeValue > $1.latest.sizeValue }
            var idx: [String: Int] = [:]; for (i, x) in g.enumerated() { idx[x.bundle] = i }
            groupIndex = idx
            self.staffPicks = staffPicks
            staff = staffPicks.compactMap { bundle in idx[bundle].map { g[$0] } }
            var counts: [AppCategory: Int] = [.all: g.count]
            for x in g { counts[x.latest.category, default: 0] += 1 }
            categoryCounts = counts
            featuredNews = news.isEmpty ? g.filter { $0.latest.featured }.prefix(12).map { grp in
                let a = grp.latest
                return SourceNews(id: "feat-" + a.bundle, title: a.name, caption: a.description, imageURL: a.screenshots.first ?? a.iconURL,
                                  url: nil, appID: a.bundle, date: a.updated, tintHex: a.tintHex)
            } : news
        }

        // MARK: persisted index (apps carry their precomputed fields, so decode = no parsing, no formatters)
        private struct Index: Codable { let v: Int; let name: String; let iconURL: URL?; let description: String?; let author: String?; let apps: [SourceApp]; let news: [SourceNews]; let staffPicks: [String] }
        static let indexVersion = 7   // 7: categories re-derived (Unicode-aware Paid check) instead of reusing saved ones
        func indexData() -> Data? {
            try? JSONEncoder().encode(Index(v: Self.indexVersion, name: name, iconURL: iconURL, description: description, author: author, apps: apps, news: news, staffPicks: staffPicks))
        }
        static func fromIndex(_ data: Data) -> ParsedRepo? {
            guard let i = try? JSONDecoder().decode(Index.self, from: data), i.v == indexVersion else { return nil }
            return ParsedRepo(name: i.name, iconURL: i.iconURL, description: i.description, author: i.author, apps: i.apps, news: i.news, staffPicks: i.staffPicks, alreadyPrecomputed: true)
        }

        func sorted(_ key: String) -> [AppGroup] {
            switch key { case "Name": return byName; case "Size": return bySize; default: return byUpdated }
        }
        func group(bundle: String) -> AppGroup? { groupIndex[bundle].map { groups[$0] } }
    }

    static func parse(data: Data, fallbackName: String) throws -> ParsedRepo {
        let obj = try JSONSerialization.jsonObject(with: data)
        guard let root = obj as? [String: Any] else {
            // Bare array of apps
            let apps = ((obj as? [[String: Any]]) ?? []).compactMap(mapApp)
            return ParsedRepo(name: fallbackName, iconURL: nil, description: nil, author: nil, apps: apps, news: [])
        }
        var name = (root["name"] as? String) ?? (root["repoName"] as? String) ?? (root["title"] as? String)
            ?? (root["sourceName"] as? String) ?? fallbackName
        if name.lowercased().hasSuffix(" repo") { name = String(name.dropLast(5)) }
        let meta = root["META"] as? [String: Any] ?? [:]
        let icon = firstURL(root, ["iconURL", "iconUrl", "icon", "repoIcon", "sourceIcon", "sourceicon"]) ?? firstURL(meta, ["repoIcon", "iconURL"])
        let desc = (root["description"] as? String) ?? (root["subtitle"] as? String) ?? (root["caption"] as? String)
        let author = (root["author"] as? String) ?? (root["developer"] as? String) ?? (root["identifier"] as? String)
        let arr = (root["apps"] as? [[String: Any]]) ?? (root["Applications"] as? [[String: Any]])
            ?? (root["items"] as? [[String: Any]]) ?? (root["packages"] as? [[String: Any]])
            ?? ((root["repo"] as? [String: Any])?["apps"] as? [[String: Any]]) ?? []
        let newsArr = (root["news"] as? [[String: Any]]) ?? []
        let news: [SourceNews] = newsArr.enumerated().compactMap { i, n in
            guard let title = n["title"] as? String else { return nil }
            return SourceNews(id: (n["identifier"] as? String) ?? "news-\(i)", title: title,
                              caption: (n["caption"] as? String) ?? "", imageURL: firstURL(n, ["imageURL", "image"]),
                              url: firstURL(n, ["url"]), appID: n["appID"] as? String,
                              date: (n["date"] as? String) ?? "", tintHex: n["tintColor"] as? String,
                              description: ((n["description"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                              features: ((n["features"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                              ipaURL: firstURL(n, ["ipaURL"]),
                              ipaSize: (n["ipaSize"] as? Int) ?? Int((n["ipaSize"] as? Double) ?? 0),
                              ipaVersion: (n["ipaVersion"] as? String) ?? "")
        }
        // Staff picks: [{"bundleIdentifier": "..."}] or plain bundle id strings.
        var seenPick = Set<String>()
        let picks: [String] = ((root["staffPicks"] as? [Any]) ?? []).compactMap { e in
            let b = (e as? String) ?? ((e as? [String: Any])?["bundleIdentifier"] as? String)
            guard let b, seenPick.insert(b).inserted else { return nil }
            return b
        }
        return ParsedRepo(name: name, iconURL: icon, description: desc, author: author, apps: arr.compactMap(mapApp), news: news, staffPicks: picks)
    }

    private static func firstURL(_ d: [String: Any], _ keys: [String]) -> URL? {
        for k in keys { if let s = d[k] as? String, let u = URL(string: s) { return u } }
        return nil
    }

    private static func mapApp(_ a: [String: Any]) -> SourceApp? {
        guard let name = (a["name"] as? String) ?? (a["displayName"] as? String) ?? (a["title"] as? String) else { return nil }
        let bundle = (a["bundleIdentifier"] as? String) ?? (a["bundleID"] as? String) ?? (a["bundle"] as? String) ?? (a["identifier"] as? String) ?? "unknown.bundle"
        let subtitle = (a["subtitle"] as? String) ?? (a["developer"] as? String) ?? (a["developerName"] as? String) ?? (a["author"] as? String) ?? (a["category"] as? String) ?? ""
        let desc = (a["localizedDescription"] as? String) ?? (a["description"] as? String) ?? (a["versionDescription"] as? String) ?? (a["summary"] as? String) ?? ""

        // AltStore v2: versions[0] holds version/date/size/downloadURL
        let v0 = (a["versions"] as? [[String: Any]])?.first ?? [:]
        let version = (a["version"] as? String) ?? (v0["version"] as? String) ?? (a["versionString"] as? String) ?? (a["latestVersion"] as? String) ?? "—"
        let sizeMB: String = {
            for src in [a, v0] {
                if let s = src["size"] as? String { return s }
                if let b = src["size"] as? Double { return String(format: "%.1f MB", b / 1_048_576) }
                if let b = src["size"] as? Int { return String(format: "%.1f MB", Double(b) / 1_048_576) }
            }
            return (a["sizeMB"] as? String) ?? "—"
        }()
        let updated = (a["versionDate"] as? String) ?? (v0["date"] as? String) ?? (a["updated"] as? String) ?? (a["lastUpdated"] as? String) ?? "—"
        let downloads: String = {
            if let n = a["downloads"] as? Int { return "\(n)" }
            if let n = a["downloadCount"] as? Int { return "\(n)" }
            if let s = a["downloads"] as? String { return s }
            return "0"
        }()
        let icon = firstURL(a, ["iconURL", "iconUrl", "icon"])
        // The version-specific link (versions[0]) first: a bare /dl/<bundle> link can resolve to a different build.
        let dl = firstURL(v0, ["downloadURL", "url"]) ?? firstURL(a, ["downloadURL", "downloadUrl", "url", "ipa", "ipaURL", "ipa_url"])
        let shots: [URL] = {
            if let arr = a["screenshots"] as? [String] { return arr.compactMap(URL.init(string:)) }
            if let arr = a["screenshotURLs"] as? [String] { return arr.compactMap(URL.init(string:)) }
            if let arr = a["screenshots"] as? [[String: Any]] { return arr.compactMap { ($0["imageURL"] as? String).flatMap(URL.init(string:)) } }
            if let d = a["screenshots"] as? [String: Any] { // AltStore v2: {"iphone": [...]}
                for (_, v) in d { if let arr = v as? [String] { return arr.compactMap(URL.init(string:)) } }
            }
            return []
        }()
        return SourceApp(id: bundle + "@" + version, name: name, bundle: bundle, subtitle: subtitle, version: version,
                         sizeMB: sizeMB, updated: updated, downloads: downloads, description: desc,
                         iconURL: icon, downloadURL: dl, screenshots: shots,
                         featured: (a["featured"] as? Bool) ?? false, tintHex: a["tintColor"] as? String,
                         beta: (a["beta"] as? Bool) ?? false,
                         categoryRaw: (a["category"] as? String) ?? (a["genre"] as? String) ?? (a["type"] as? String))
    }
}


extension Color {
    /// "0,255,0" · "#00FF00" · "00FF00"
    static func fromTint(_ s: String?) -> Color? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if s.contains(",") {
            let p = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard p.count >= 3 else { return nil }
            return Color(red: p[0] / 255, green: p[1] / 255, blue: p[2] / 255)
        }
        let h = s.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard let v = Int(h, radix: 16), h.count == 6 else { return nil }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
