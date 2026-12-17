import Foundation
import SwiftUI

enum RepoError: LocalizedError {
    case badConfig(String)
    case http(Int, String)
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .badConfig(let s): return s
        case .http(let code, let msg): return "HTTP \(code): \(msg)"
        case .decode(let s): return "Decode failed: \(s)"
        }
    }
}

@MainActor
final class SourceStore: ObservableObject {
    static let shared = SourceStore()
    @Published private(set) var sources: [RepoSource] = []
    private let fileURL = AppPaths.dir("sources").appendingPathComponent("sources.json")
    private var parsedCache: [String: RepoParser.ParsedRepo] = [:]
    private var prefetchingIDs: Set<String> = []

    static let defaults: [RepoSource] = [
        // Keep Delvek's public catalog as the locked default source.
        RepoSource(
            id: "delvek",
            name: "DELvEK.net",
            url: URL(string: "https://delvek.net/repo.json")!,
            iconURL: URL(string: "https://delvek.net/img/delvek4.png"),
            description: "DELvEK.net repo",
            author: "DELvEK.net"
        ),
    ]

    private init() {
        var list: [RepoSource]
        if let d = try? Data(contentsOf: fileURL),
           let l = try? JSONDecoder().decode([RepoSource].self, from: d),
           !l.isEmpty {
            list = l
        } else {
            list = Self.defaults
        }
        let retired = list.filter { $0.id == "airshare" || $0.url.host == "airshare.lol" }
        list.removeAll {
            $0.id == "airshare" || $0.url.host == "airshare.lol"
                || $0.id == "delvek"
                || $0.id == "ipalore"
                || $0.url.host == "delvek.net"
                || $0.url.host == "delvek.bot"
        }
        list.insert(contentsOf: Self.defaults, at: 0)
        sources = list
        save()
        for r in retired {
            try? FileManager.default.removeItem(at: Self.rawCacheURL(r.id))
            try? FileManager.default.removeItem(at: Self.indexCacheURL(r.id))
        }
    }

    private nonisolated static let rawCacheDir: URL = {
        let d = AppPaths.dir("sources").appendingPathComponent("raw", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private nonisolated static func rawCacheURL(_ id: String) -> URL {
        rawCacheDir.appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".json")
    }

    private nonisolated static func indexCacheURL(_ id: String) -> URL {
        rawCacheDir.appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".index.json")
    }

    private nonisolated static func persistIndex(_ parsed: RepoParser.ParsedRepo, for source: RepoSource) {
        Task.detached(priority: .utility) {
            if let d = parsed.indexData() {
                try? d.write(to: indexCacheURL(source.id), options: .atomic)
            }
        }
    }

    private nonisolated static func prefetchIcons(_ parsed: RepoParser.ParsedRepo) {
        let urls = parsed.byUpdated.prefix(40).compactMap { $0.latest.iconURL }
        Task.detached(priority: .utility) { await IconCache.shared.prefetch(Array(urls)) }
    }

    private nonisolated static func requestParsedRepo(for source: RepoSource) async throws -> RepoParser.ParsedRepo {
        let url = source.url
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("AirShare", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode ?? 0 < 400 else {
            throw RepoError.badConfig("Source returned HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        let parsed = try await Task.detached(priority: .userInitiated) {
            try RepoParser.parse(data: data, fallbackName: source.name)
        }.value
        try? data.write(to: rawCacheURL(source.id), options: .atomic)
        persistIndex(parsed, for: source)
        prefetchIcons(parsed)
        return parsed
    }

    private nonisolated static func cachedParsedRepoFromDisk(for source: RepoSource) async -> RepoParser.ParsedRepo? {
        if let d = try? Data(contentsOf: indexCacheURL(source.id)),
           let p = await Task.detached(priority: .userInitiated, operation: { RepoParser.ParsedRepo.fromIndex(d) }).value {
            prefetchIcons(p)
            return p
        }
        guard let data = try? Data(contentsOf: rawCacheURL(source.id)) else { return nil }
        let p = await Task.detached(priority: .userInitiated) {
            try? RepoParser.parse(data: data, fallbackName: source.name)
        }.value
        if let p {
            persistIndex(p, for: source)
            prefetchIcons(p)
        }
        return p
    }

    /// Call once at launch: hydrate every source from disk, then refresh from the network.
    func warmUpAtLaunch() async {
        let snapshot = sources
        await withTaskGroup(of: (RepoSource, RepoParser.ParsedRepo?).self) { group in
            for src in snapshot where parsedCache[src.id] == nil {
                group.addTask { (src, await Self.cachedParsedRepoFromDisk(for: src)) }
            }
            for await (src, parsed) in group {
                if let parsed, parsedCache[src.id] == nil {
                    applyParsedRepo(parsed, to: src, fromDisk: true)
                }
            }
        }
        await refreshAllInBackground()
    }

    func refreshAllInBackground() async {
        let snapshot = sources.filter { !prefetchingIDs.contains($0.id) }
        snapshot.forEach { prefetchingIDs.insert($0.id) }
        await withTaskGroup(of: (RepoSource, RepoParser.ParsedRepo?).self) { group in
            for source in snapshot {
                group.addTask(priority: .utility) {
                    (source, try? await Self.requestParsedRepo(for: source))
                }
            }
            for await (source, parsed) in group {
                prefetchingIDs.remove(source.id)
                if let parsed { applyParsedRepo(parsed, to: source) }
            }
        }
    }

    private func applyParsedRepo(_ parsed: RepoParser.ParsedRepo, to source: RepoSource, fromDisk: Bool = false) {
        var updated = source
        if updated.name.isEmpty || updated.id.hasPrefix("custom-") { updated.name = parsed.name }
        if updated.iconURL == nil { updated.iconURL = parsed.iconURL }
        if let desc = parsed.description, !desc.isEmpty,
           updated.description.isEmpty || updated.id.hasPrefix("custom-") {
            updated.description = desc
        }
        if let author = parsed.author { updated.author = author }
        updated.appCount = parsed.groups.count
        if !fromDisk { updated.lastFetched = Date() }
        parsedCache[source.id] = parsed
        update(updated)
    }

    func add(_ s: RepoSource) {
        if sources.contains(where: { $0.isLocked && $0.url == s.url }) { return }
        let replacedIDs = sources.filter { $0.url == s.url }.map(\.id)
        replacedIDs.forEach { parsedCache.removeValue(forKey: $0) }
        sources.removeAll { $0.url == s.url }
        sources.append(s)
        save()
    }

    func update(_ s: RepoSource) {
        if let i = sources.firstIndex(where: { $0.id == s.id }) {
            let oldURL = sources[i].url
            sources[i] = s
            if oldURL != s.url { parsedCache.removeValue(forKey: s.id) }
            save()
        }
    }

    func remove(_ s: RepoSource) {
        guard !s.isLocked else { return }
        sources.removeAll { $0.id == s.id }
        parsedCache.removeValue(forKey: s.id)
        save()
        try? FileManager.default.removeItem(at: Self.rawCacheURL(s.id))
        try? FileManager.default.removeItem(at: Self.indexCacheURL(s.id))
    }

    func move(from: IndexSet, to: Int) {
        guard !from.contains(where: { sources.indices.contains($0) && sources[$0].isLocked }) else { return }
        sources.move(fromOffsets: from, toOffset: to)
        if let i = sources.firstIndex(where: { $0.isLocked }), i != 0 {
            sources.insert(sources.remove(at: i), at: 0)
        }
        save()
    }

    private func save() {
        try? JSONEncoder().encode(sources).write(to: fileURL)
    }

    func cachedParsedRepo(for source: RepoSource) -> RepoParser.ParsedRepo? {
        parsedCache[source.id]
    }

    func cachedOrDisk(for source: RepoSource) async -> RepoParser.ParsedRepo? {
        if let p = parsedCache[source.id] { return p }
        guard let p = await Self.cachedParsedRepoFromDisk(for: source) else { return nil }
        if let existing = parsedCache[source.id] { return existing }
        applyParsedRepo(p, to: source, fromDisk: true)
        return p
    }

    func allCached() -> [(source: RepoSource, repo: RepoParser.ParsedRepo)] {
        sources.compactMap { s in parsedCache[s.id].map { (s, $0) } }
    }

    func fetch(_ s: RepoSource) async throws -> RepoParser.ParsedRepo {
        let parsed = try await Self.requestParsedRepo(for: s)
        applyParsedRepo(parsed, to: s)
        return parsed
    }

    func prefetchSources() async {
        for src in sources where parsedCache[src.id] == nil {
            if let p = await Self.cachedParsedRepoFromDisk(for: src), parsedCache[src.id] == nil {
                applyParsedRepo(p, to: src, fromDisk: true)
            }
        }
        let snapshot = sources.filter { parsedCache[$0.id] == nil && !prefetchingIDs.contains($0.id) }
        snapshot.forEach { prefetchingIDs.insert($0.id) }
        await withTaskGroup(of: (RepoSource, RepoParser.ParsedRepo?).self) { group in
            for source in snapshot {
                group.addTask { (source, try? await Self.requestParsedRepo(for: source)) }
            }
            for await (source, parsed) in group {
                prefetchingIDs.remove(source.id)
                guard let parsed else { continue }
                applyParsedRepo(parsed, to: source)
            }
        }
    }
}
