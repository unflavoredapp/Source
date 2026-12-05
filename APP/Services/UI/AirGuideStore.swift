import Foundation
import Network

/// Local AirGuide pack + Wi‑Fi-preferred sync from airshare.lol.
@MainActor
final class AirGuideStore: ObservableObject {
    static let shared = AirGuideStore()

    static let wifiOnlyKey = "APP.airGuideWifiOnly"
    private static let packFileName = "AirGuidePack.json"
    private static let lastSyncKey = "APP.airGuideLastSync"
    private static let syncedVersionKey = "APP.airGuideSyncedVersion"

    struct Pack: Codable, Equatable {
        var version: Int
        var updatedAt: String?
        var name: String?
        var summary: String?
        var entries: [Entry]
    }

    struct Entry: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var summary: String
        var body: String
        var tags: [String]
        var keywords: [String]?
    }

    struct Hit: Identifiable, Equatable {
        var id: String { entry.id }
        let entry: Entry
        let score: Int
    }

    enum NetworkKind: Equatable {
        case offline
        case wifi
        case cellular
        case other
    }

    @Published private(set) var pack: Pack
    @Published private(set) var networkKind: NetworkKind = .offline
    @Published private(set) var isSyncing = false
    @Published private(set) var statusMessage = ""
    @Published private(set) var lastSyncDate: Date?
    @Published var query = ""

    private let monitor = NWPathMonitor()
    private var path: NWPath?

    var wifiOnly: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.wifiOnlyKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.wifiOnlyKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.wifiOnlyKey)
            objectWillChange.send()
        }
    }

    var hits: [Hit] {
        Self.search(pack.entries, query: query)
    }

    private init() {
        pack = Self.loadBundledPack()
        if let cached = Self.loadCachedPack(), cached.version >= pack.version {
            pack = cached
        }
        let last = UserDefaults.standard.double(forKey: Self.lastSyncKey)
        if last > 0 { lastSyncDate = Date(timeIntervalSince1970: last) }
        statusMessage = Self.sourceLabel(for: pack, lastSync: lastSyncDate)

        monitor.pathUpdateHandler = { [weak self] p in
            Task { @MainActor in
                self?.path = p
                self?.networkKind = Self.kind(for: p)
            }
        }
        monitor.start(queue: DispatchQueue(label: "airguide.netpath"))
        networkKind = Self.kind(for: monitor.currentPath)
    }

    func refreshNetwork() {
        networkKind = Self.kind(for: path ?? monitor.currentPath)
    }

    /// Soft sync when the AirGuide screen appears.
    func syncIfAppropriate() {
        Task { await sync(force: false) }
    }

    func syncNow() {
        Task { await sync(force: true) }
    }

    func sync(force: Bool) async {
        refreshNetwork()
        guard !isSyncing else { return }

        switch networkKind {
        case .offline:
            statusMessage = "Offline — using on-device AirGuide pack"
            return
        case .cellular where wifiOnly && !force:
            // Auto sync stays Wi‑Fi-first; Sync Now can still pull on data.
            statusMessage = "Waiting for Wi‑Fi (cellular auto-sync off)"
            return
        case .wifi, .cellular, .other:
            break
        }

        isSyncing = true
        defer { isSyncing = false }
        statusMessage = networkKind == .wifi
            ? "Updating AirGuide over Wi‑Fi…"
            : "Updating AirGuide over data…"

        do {
            var request = URLRequest(url: AirShareBrand.guideURL)
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("\(AirShareBrand.userAgentPrefix)/AirGuide", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let remote = try JSONDecoder().decode(Pack.self, from: data)
            guard !remote.entries.isEmpty else {
                throw URLError(.cannotParseResponse)
            }

            if remote.version < pack.version {
                statusMessage = "Server pack older — kept on-device v\(pack.version)"
                return
            }

            pack = remote
            try Self.saveCachedPack(data)
            let now = Date()
            lastSyncDate = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastSyncKey)
            UserDefaults.standard.set(remote.version, forKey: Self.syncedVersionKey)
            statusMessage = networkKind == .wifi
                ? "AirGuide · Updated over Wi‑Fi (v\(remote.version))"
                : "AirGuide · Updated over data (v\(remote.version))"
        } catch {
            statusMessage = "Sync failed — using on-device pack (\(error.localizedDescription))"
        }
    }

    // MARK: - Search

    static func search(_ entries: [Entry], query: String) -> [Hit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return entries.map { Hit(entry: $0, score: 0) }
        }
        let tokens = tokenize(trimmed)
        guard !tokens.isEmpty else {
            return entries.map { Hit(entry: $0, score: 0) }
        }

        var scored: [Hit] = []
        for entry in entries {
            let score = scoreEntry(entry, tokens: tokens)
            if score > 0 {
                scored.append(Hit(entry: entry, score: score))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.entry.title.localizedCaseInsensitiveCompare(rhs.entry.title) == .orderedAscending
        }
        return scored
    }

    private static func scoreEntry(_ entry: Entry, tokens: [String]) -> Int {
        let title = entry.title.lowercased()
        let summary = entry.summary.lowercased()
        let body = entry.body.lowercased()
        let tags = entry.tags.map { $0.lowercased() }
        let keywords = (entry.keywords ?? []).map { $0.lowercased() }
        var score = 0
        for token in tokens {
            if title == token { score += 40 }
            else if title.contains(token) { score += 24 }
            if tags.contains(where: { $0 == token || $0.contains(token) }) { score += 18 }
            if keywords.contains(where: { $0 == token || $0.contains(token) }) { score += 14 }
            if summary.contains(token) { score += 10 }
            if body.contains(token) { score += 4 }
        }
        return score
    }

    private static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
    }

    // MARK: - Pack IO

    private static func loadBundledPack() -> Pack {
        if let url = Bundle.main.url(forResource: "AirGuidePack", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(Pack.self, from: data),
           !decoded.entries.isEmpty {
            return decoded
        }
        return Pack(
            version: 1,
            updatedAt: nil,
            name: "AirGuide",
            summary: "Bundled fallback pack",
            entries: [
                Entry(
                    id: "fallback",
                    title: "AirGuide",
                    summary: "On-device help for AirShare.",
                    body: "Open Settings → AirGuide and ask about signing, Library import, AS License, or install methods.",
                    tags: ["airguide"],
                    keywords: ["help"]
                )
            ]
        )
    }

    private static func cacheURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = dir.appendingPathComponent("AirGuide", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(packFileName)
    }

    private static func loadCachedPack() -> Pack? {
        let url = cacheURL()
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Pack.self, from: data),
              !decoded.entries.isEmpty else { return nil }
        return decoded
    }

    private static func saveCachedPack(_ data: Data) throws {
        try data.write(to: cacheURL(), options: [.atomic])
    }

    private static func kind(for path: NWPath) -> NetworkKind {
        guard path.status == .satisfied else { return .offline }
        if path.usesInterfaceType(.wifi) { return .wifi }
        if path.usesInterfaceType(.cellular) { return .cellular }
        return .other
    }

    private static func sourceLabel(for pack: Pack, lastSync: Date?) -> String {
        if let lastSync {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            return "On-device pack v\(pack.version) · synced \(formatter.localizedString(for: lastSync, relativeTo: Date()))"
        }
        return "On-device pack v\(pack.version) · bundled"
    }
}
