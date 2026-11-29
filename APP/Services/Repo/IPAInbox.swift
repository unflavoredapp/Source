import Foundation
import SwiftUI
import UIKit

// MARK: - Inbox

nonisolated enum IPAInbox {
    static func url(for app: SourceApp) -> URL {
        let safe = app.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return AppPaths.dir("inbox").appendingPathComponent("\(safe)-\(app.version).ipa")
    }

    static func has(_ app: SourceApp) -> Bool {
        FileManager.default.fileExists(atPath: url(for: app).path)
    }

    /// Saves the source's own (custom) icon next to the IPA so signing keeps it.
    static func storeIcon(for app: SourceApp) async {
        guard let u = app.iconURL else { return }
        let side = URL(fileURLWithPath: url(for: app).path + ".icon")
        guard let (data, _) = try? await URLSession.shared.data(from: u),
              let img = UIImage(data: data),
              let png = img.pngData() else { return }
        try? png.write(to: side, options: .atomic)
    }

    static func size(_ app: SourceApp) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url(for: app).path)[.size] as? Int64) ?? 0
    }
}

// MARK: - Simple progress-reporting IPA downloader

/// Downloads an IPA into Documents/inbox. Progress callbacks are invoked on a background queue.
nonisolated final class IPADownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = IPADownloader()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = true
        cfg.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    struct ByteProgress: Sendable {
        let fraction: Double
        let bytesWritten: Int64
        let bytesExpected: Int64
    }

    private struct Handler {
        let progress: @Sendable (ByteProgress) -> Void
        let done: @Sendable (Result<URL, Error>) -> Void
    }

    private let lock = NSLock()
    private var handlers: [Int: Handler] = [:]
    private var destinations: [Int: URL] = [:]

    static func request(for src: URL) -> URLRequest {
        var req = URLRequest(url: src)
        req.setValue("UNlicense", forHTTPHeaderField: "User-Agent")
        return req
    }

    /// Warm DNS/TLS and a few screenshots so Download starts faster.
    static func prefetch(_ app: SourceApp) async {
        if let u = app.downloadURL {
            var r = Self.request(for: u)
            r.httpMethod = "HEAD"
            r.timeoutInterval = 3
            _ = try? await URLSession.shared.data(for: r)
        }
        for u in ([app.iconURL].compactMap { $0 } + Array(app.screenshots.prefix(4))) {
            var r = URLRequest(url: u)
            r.cachePolicy = .returnCacheDataElseLoad
            _ = try? await URLSession.shared.data(for: r)
        }
    }

    /// Downloads to the inbox; returns immediately if already on device.
    func download(_ app: SourceApp, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await download(app) { progress($0.fraction) }
    }

    /// Downloads to the inbox with byte-level progress for speed graphs.
    func download(_ app: SourceApp, progress: @escaping @Sendable (ByteProgress) -> Void) async throws -> URL {
        guard let src = app.downloadURL else {
            throw RepoError.badConfig("This app has no download URL in the source.")
        }
        let dest = IPAInbox.url(for: app)
        if FileManager.default.fileExists(atPath: dest.path) {
            let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? 0
            progress(ByteProgress(fraction: 1, bytesWritten: size, bytesExpected: size))
            return dest
        }

        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            let task = session.downloadTask(with: Self.request(for: src))
            lock.lock()
            handlers[task.taskIdentifier] = Handler(
                progress: progress,
                done: { c.resume(with: $0) }
            )
            destinations[task.taskIdentifier] = dest
            lock.unlock()
            task.resume()
        }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let expected = max(0, totalBytesExpectedToWrite)
        let written = max(0, totalBytesWritten)
        let fraction = expected > 0 ? min(1, Double(written) / Double(expected)) : 0
        lock.lock()
        let h = handlers[downloadTask.taskIdentifier]
        lock.unlock()
        h?.progress(ByteProgress(fraction: fraction, bytesWritten: written, bytesExpected: expected))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        let dest = destinations[downloadTask.taskIdentifier]
        lock.unlock()
        guard let dest else { return }
        let fm = FileManager.default
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard code < 400 else {
            finish(task: downloadTask.taskIdentifier, .failure(RepoError.badConfig("Download failed (HTTP \(code))")))
            return
        }
        do {
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: location, to: dest)
            finish(task: downloadTask.taskIdentifier, .success(dest))
        } catch {
            // location may already be gone if we fail; copy if move fails
            do {
                try? fm.removeItem(at: dest)
                try fm.copyItem(at: location, to: dest)
                finish(task: downloadTask.taskIdentifier, .success(dest))
            } catch {
                finish(task: downloadTask.taskIdentifier, .failure(error))
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        // Only fail if we haven't already finished via didFinishDownloadingTo
        lock.lock()
        let pending = handlers[task.taskIdentifier] != nil
        lock.unlock()
        if pending {
            finish(task: task.taskIdentifier, .failure(error))
        }
    }

    private func finish(task id: Int, _ result: Result<URL, Error>) {
        lock.lock()
        let h = handlers.removeValue(forKey: id)
        destinations.removeValue(forKey: id)
        lock.unlock()
        if case .success = result {
            h?.progress(ByteProgress(fraction: 1, bytesWritten: 0, bytesExpected: 0))
        }
        h?.done(result)
    }
}

// MARK: - Pending download (shared between detail sheet + sign handoff)

@MainActor
final class PendingIPADownload: ObservableObject {
    let app: SourceApp
    @Published private(set) var progress: Double = 0
    @Published private(set) var ready = false
    @Published private(set) var failure: String?
    private var running = false
    private static var all: [String: PendingIPADownload] = [:]

    static func current(for app: SourceApp) -> PendingIPADownload {
        if let d = all[app.id], !(d.ready && !IPAInbox.has(app)) { return d }
        let d = PendingIPADownload(app: app)
        all[app.id] = d
        return d
    }

    var url: URL { IPAInbox.url(for: app) }

    init(app: SourceApp) {
        self.app = app
        if IPAInbox.has(app) { ready = true; progress = 1 }
    }

    func start() {
        guard !ready, !running else { return }
        running = true
        failure = nil
        progress = 0
        Task {
            do {
                let dest = try await IPADownloader.shared.download(app) { p in
                    Task { @MainActor in self.progress = p }
                }
                await IPAInbox.storeIcon(for: app)
                progress = 1
                ready = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                // Present AirShare signing sheet over the current tab (Browse).
                SigningHandoff.shared.send(dest, presentSheet: true)
            } catch {
                failure = error.localizedDescription
            }
            running = false
        }
    }
}
