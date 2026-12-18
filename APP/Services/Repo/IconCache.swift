import ImageIO
import SwiftUI
import UIKit

final class IconCache: @unchecked Sendable {
    static let shared = IconCache()

    private let mem = NSCache<NSURL, UIImage>()
    private let session: URLSession
    private let inflight = NSLock()
    private var loading: Set<URL> = []

    private init() {
        mem.countLimit = 600
        mem.totalCostLimit = 96 * 1024 * 1024
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 512 * 1024 * 1024)
        let cfg = URLSessionConfiguration.default
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.urlCache = URLCache.shared
        cfg.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: cfg)
    }

    /// Synchronous memory lookup — safe to call from a View body.
    func cached(_ url: URL) -> UIImage? { mem.object(forKey: url as NSURL) }

    /// Load (disk cache → network), decode off-main, store in memory.
    @discardableResult
    func load(_ url: URL, maxPixel: CGFloat = 256) async -> UIImage? {
        if let img = cached(url) { return img }
        inflight.lock()
        let dup = loading.contains(url)
        if !dup { loading.insert(url) }
        inflight.unlock()
        if dup {
            // Wait for the in-flight load (up to ~4s), then try once ourselves.
            for _ in 0..<80 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                if let img = cached(url) { return img }
                inflight.lock()
                let still = loading.contains(url)
                inflight.unlock()
                if !still { break }
            }
            if let img = cached(url) { return img }
            // Fall through to a fresh load if the first attempt left the cache empty.
            inflight.lock()
            let taken = loading.contains(url)
            if !taken { loading.insert(url) }
            inflight.unlock()
            if taken {
                for _ in 0..<40 {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    if let img = cached(url) { return img }
                }
                return cached(url)
            }
        }
        defer {
            inflight.lock()
            loading.remove(url)
            inflight.unlock()
        }
        guard let (data, _) = try? await session.data(from: url), data.count <= 8 * 1024 * 1024 else { return nil }
        let img = await Task.detached(priority: .utility) { Self.decode(data, maxPixel: maxPixel) }.value
        if let img {
            mem.setObject(img, forKey: url as NSURL, cost: Int(img.size.width * img.size.height * 4))
        }
        return img
    }

    /// Warm the first N icons of a list, a few at a time, without blocking anything.
    func prefetch(_ urls: [URL], limit: Int = 40, concurrency: Int = 6) async {
        let todo = Array(urls.prefix(limit)).filter { cached($0) == nil }
        guard !todo.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            var it = todo.makeIterator()
            for _ in 0..<concurrency {
                if let u = it.next() {
                    group.addTask(priority: .utility) { await self.load(u) }
                }
            }
            for await _ in group {
                if let u = it.next() {
                    group.addTask(priority: .utility) { await self.load(u) }
                }
            }
        }
    }

    private nonisolated static func decode(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }
}

/// Drop-in icon view: memory hit renders synchronously; otherwise loads and fades in.
struct CachedIcon: View {
    let url: URL?
    let side: CGFloat
    var fallback: String = ""
    var corner: CGFloat? = nil
    var accent: Color = .blue

    @State private var image: UIImage?

    var body: some View {
        let img = image ?? url.flatMap { IconCache.shared.cached($0) }
        let r = corner ?? side * 0.22
        ZStack {
            if let img {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: r, style: .continuous).fill(accent.opacity(0.15))
                Text(String(fallback.prefix(1)).uppercased())
                    .font(.system(size: side * 0.42, weight: .bold))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            // Always re-resolve when the URL changes (don't keep a stale @State image).
            if let hit = IconCache.shared.cached(url) {
                image = hit
                return
            }
            image = nil
            if let loaded = await IconCache.shared.load(url, maxPixel: max(side * 3, 192)) {
                withAnimation(.easeIn(duration: 0.12)) { image = loaded }
            }
        }
        .onChangeCompat(of: url) { _ in
            image = url.flatMap { IconCache.shared.cached($0) }
        }
    }
}

struct SourceIcon: View {
    let url: URL?
    let side: CGFloat
    var fallback: String = ""
    var locked: Bool = false
    var accent: Color = .blue

    var body: some View {
        if locked, UIImage(named: "DelvekIcon") != nil {
            Image("DelvekIcon")
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                        .stroke(accent.opacity(0.35), lineWidth: 1)
                )
        } else {
            CachedIcon(url: url, side: side, fallback: fallback, accent: accent)
        }
    }
}
