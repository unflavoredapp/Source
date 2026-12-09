import Foundation
import SwiftUI
import Combine

@MainActor
class UnifiedDownloadManager: ObservableObject, @unchecked Sendable {
    static let shared = UnifiedDownloadManager()

    @Published var downloadRequests: [DownloadRequest] = []
    @Published var completedRequests: Set<UUID> = []
    @Published var activeDownloads: Set<UUID> = []
    @Published var waitingDownloads: Set<UUID> = []
    /// Mac dpInfo transport unsupported — UI confirms before queuing an iPhone IPA.
    @Published var pendingPhoneFallbackFromMac: DownloadRequest?

    var sortedDownloadRequests: [DownloadRequest] {
        downloadRequests.sorted { req1, req2 in
            let priority1 = downloadPriority(for: req1)
            let priority2 = downloadPriority(for: req2)
            if priority1 != priority2 {
                return priority1 > priority2
            }
            return req1.createdAt > req2.createdAt
        }
    }

    private func downloadPriority(for request: DownloadRequest) -> Int {
        switch request.runtime.status {
        case .downloading:
            return 4
        case .waiting:
            return 3
        case .paused:
            return 2
        case .failed:
            return 1
        case .cancelled:
            return 1
        case .completed:
            return 0
        }
    }

    var maxConcurrentDownloads: Int = 3

    private let downloadManager = AppStoreDownloadManager.shared
    private let purchaseManager = PurchaseManager.shared

    private var downloadQueue: [DownloadRequest] = []
    private var reservedDestinationPaths: Set<String> = []
    private var persistSequence = 0
    private var requestDestinationPaths: [UUID: String] = [:]
    private var keepAliveActive = false
    private var keepAliveRetryAt = Date.distantPast
    private var isInBackground = false
    private var islandTicker: Timer?

    private var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    }

    private var downloadsDirectory: URL {
        let fm = FileManager.default
        let docs = documentsDirectory
        let downloads = docs.appendingPathComponent("Downloads", isDirectory: true)
        if !fm.fileExists(atPath: downloads.path) {
            try? fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        }
        return downloads
    }

    private func uniqueDestinationURL(
        bundleId: String,
        version: String,
        fallbackName: String = "",
        fileExtension: String = "ipa",
        versionId: String? = nil
    ) -> URL {
        let sanitizedName = fallbackName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base: String
        if bundleId.isEmpty {
            base = sanitizedName.isEmpty ? "App" : sanitizedName
        } else {
            base = bundleId
        }
        let evid = normalizedVersionId(versionId)
        let evidSuffix = evid.isEmpty ? "" : "_\(evid)"
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let baseName = "\(base)_\(version)\(evidSuffix)"
        let baseURL = downloadsDirectory
            .appendingPathComponent(baseName)
            .appendingPathExtension(ext.isEmpty ? "ipa" : ext)

        return baseURL
    }

    private func relativePath(for fullPath: String) -> String {
        let docsPath = documentsDirectory.path
        if fullPath.hasPrefix(docsPath) {
            return String(fullPath.dropFirst(docsPath.count + 1))
        }
        return (fullPath as NSString).lastPathComponent
    }

    private func fullPath(for relativePath: String) -> String {
        documentsDirectory.appendingPathComponent(relativePath).path
    }

    private init() {

        configureSessionMonitoring()
    }

    private func configureSessionMonitoring() {

        Task { @MainActor in
            restoreDownloadTasks()
            restoreBackgroundDownloadHandlers()
            syncDownloadStatus()
            reconcileIslandActivities()
            syncBackgroundKeepAlive()
        }

        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.saveDownloadTasks()
            }
        }

        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.restoreBackgroundDownloadHandlers()
                self.syncDownloadStatus()
                self.saveDownloadTasks()
                self.reconcileIslandActivities()
                self.syncBackgroundKeepAlive()
            }
        }

        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.isInBackground = true
                self.syncBackgroundKeepAlive()
            }
        }

        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.isInBackground = false
                self.syncBackgroundKeepAlive()
            }
        }

        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.saveDownloadTasks()
            }
        }
    }

    private func restoreSingleDownloadHandler(for request: DownloadRequest) {
        let downloadId = request.id.uuidString

        downloadManager.attachHandlers(
            for: downloadId,
            progressHandler: { downloadProgress in
                Task { @MainActor in
                    request.runtime.updateProgress(
                        completed: downloadProgress.bytesDownloaded,
                        total: downloadProgress.totalBytes,
                        speed: downloadProgress.speed,
                        remainingTime: downloadProgress.remainingTime
                    )
                    request.runtime.speed = downloadProgress.formattedSpeed
                    request.runtime.activeConnections = downloadProgress.activeConnections

                    switch downloadProgress.status {
                    case .waiting:
                        request.runtime.status = DownloadStatus.waiting
                    case .downloading:
                        request.runtime.status = DownloadStatus.downloading
                    case .paused:
                        request.runtime.status = DownloadStatus.paused
                        request.runtime.activeConnections = 0
                    case .completed:
                        request.runtime.status = DownloadStatus.completed
                    case .failed:
                        request.runtime.status = DownloadStatus.failed
                    case .cancelled:
                        request.runtime.status = DownloadStatus.cancelled
                    }

                    switch downloadProgress.status {
                    case .completed:
                        self.reportIslandFinish(request)
                    case .failed:
                        self.reportIslandFail(request, cancelled: false)
                    case .cancelled:
                        self.reportIslandFail(request, cancelled: true)
                    default:
                        self.reportIslandProgress(request)
                    }

                    request.objectWillChange.send()
                    request.runtime.objectWillChange.send()
                }
            },
            completion: { result in
                Task { @MainActor in
                    switch request.runtime.status {
                    case .completed, .failed, .cancelled, .paused:
                        return
                    default:
                        break
                    }

                    switch result {
                    case .success(let downloadResult):
                        request.runtime.updateProgress(
                            completed: downloadResult.fileSize,
                            total: downloadResult.fileSize
                        )
                        request.runtime.status = DownloadStatus.completed
                        request.localFilePath = downloadResult.fileURL.path
                        self.completedRequests.insert(request.id)
                        self.saveDownloadTasks()

                    case .failure(let error):
                        request.runtime.error = error.localizedDescription
                        request.runtime.status = DownloadStatus.failed
                    }

                    if request.runtime.status == .completed {
                        self.reportIslandFinish(request)
                    } else {
                        self.reportIslandFail(request, cancelled: false)
                    }

                    self.recordDownloadFinished(request)

                    if request.runtime.status == .completed {
                        SoundEffects.play(.success)
                    } else if request.runtime.status == .failed {
                        SoundEffects.play(.error)
                    }

                    self.activeDownloads.remove(request.id)
                    self.processNextInQueue()
                    self.syncBackgroundKeepAlive()
                }
            }
        )
    }

    private static func activitySource(for request: DownloadRequest) -> String {
        if request.isTestFlight { return "TestFlight" }
        if request.package.identifier > 0 {
            return "App Store · adamId \(request.package.identifier)"
        }
        if let desc = request.package.description, !desc.isEmpty { return desc }
        return "App Store"
    }

    private func recordDownloadFinished(_ request: DownloadRequest) {
        ActivityLogStore.shared.downloadFinished(
            name: request.name,
            bundleID: request.bundleIdentifier,
            version: request.version,
            source: Self.activitySource(for: request),
            path: request.localFilePath,
            bytes: request.runtime.totalBytes > 0 ? request.runtime.totalBytes : nil,
            success: request.runtime.status == .completed,
            error: request.runtime.error
        )
    }

    private func restoreBackgroundDownloadHandlers() {
        downloadManager.restoreBackgroundTasks(
            progressHandler: { [weak self] downloadId, downloadProgress in
                Task { @MainActor in
                    guard let self = self else { return }
                    let uuid = UUID(uuidString: downloadId)
                    guard let request = self.downloadRequests.first(where: { $0.id.uuidString == downloadId || $0.id == uuid }) else {
                        return
                    }

                    request.runtime.updateProgress(
                        completed: downloadProgress.bytesDownloaded,
                        total: downloadProgress.totalBytes,
                        speed: downloadProgress.speed,
                        remainingTime: downloadProgress.remainingTime
                    )
                    request.runtime.speed = downloadProgress.formattedSpeed
                    request.runtime.activeConnections = downloadProgress.activeConnections
                    request.runtime.status = .downloading

                    if !self.activeDownloads.contains(request.id) {
                        self.activeDownloads.insert(request.id)
                    }

                    self.syncBackgroundKeepAlive()

                    request.objectWillChange.send()
                    request.runtime.objectWillChange.send()
                }
            },
            completion: { [weak self] downloadId, result in
                Task { @MainActor in
                    guard let self = self else { return }
                    let uuid = UUID(uuidString: downloadId)
                    guard let request = self.downloadRequests.first(where: { $0.id.uuidString == downloadId || $0.id == uuid }) else {
                        return
                    }

                    guard request.runtime.status != .completed,
                          request.runtime.status != .failed else {
                        return
                    }

                    switch result {
                    case .success(let downloadResult):
                        request.runtime.updateProgress(
                            completed: downloadResult.fileSize,
                            total: downloadResult.fileSize
                        )
                        request.runtime.status = .completed
                        request.localFilePath = downloadResult.fileURL.path
                        self.completedRequests.insert(request.id)

                    case .failure(let error):
                        request.runtime.error = error.localizedDescription
                        request.runtime.status = .failed
                    }

                    if request.runtime.status == .completed {
                        self.reportIslandFinish(request)
                    } else {
                        self.reportIslandFail(request, cancelled: false)
                    }

                    self.recordDownloadFinished(request)

                    if request.runtime.status == .completed {
                        SoundEffects.play(.success)
                    } else if request.runtime.status == .failed {
                        SoundEffects.play(.error)
                    }

                    self.activeDownloads.remove(request.id)
                    self.processNextInQueue()
                    self.syncBackgroundKeepAlive()
                    self.saveDownloadTasks()
                }
            }
        )
    }

    func addDownload(
        bundleIdentifier: String,
        name: String,
        version: String,
        identifier: Int,
        iconURL: String? = nil,
        versionId: String? = nil,
        price: Double? = nil,
        currency: String? = nil,
        isTestFlight: Bool = false,
        deviceFamily: DeviceFamily = .phone
    ) -> UUID {

        // Include evid in the match key so picking an older App Store build does not
        // reuse a "current version" download request (same marketing version string /
        // different externalVersionId used to return the wrong IPA).
        let wantedEvid = normalizedVersionId(versionId)
        if let existing = downloadRequests.first(where: {
            $0.bundleIdentifier == bundleIdentifier
                && $0.version == version
                && $0.package.isTestFlight == isTestFlight
                && $0.package.deviceFamily == deviceFamily
                && (bundleIdentifier.isEmpty ? $0.name == name : true)
                && normalizedVersionId($0.versionId) == wantedEvid
        }) {
            return existing.id
        }

        let package = DownloadArchive(
            bundleIdentifier: bundleIdentifier,
            name: name,
            version: version,
            identifier: identifier,
            iconURL: iconURL,
            price: price,
            currency: currency,
            isTestFlight: isTestFlight,
            deviceFamily: deviceFamily
        )

        let request = DownloadRequest(
            bundleIdentifier: bundleIdentifier,
            version: version,
            name: name,
            package: package,
            versionId: versionId
        )

        downloadRequests.append(request)
        return request.id
    }

    /// Copy a local/remote-fetched IPA/PKG into Documents/Downloads and list it as completed.
    @discardableResult
    func importCompletedPackage(from source: URL) throws -> UUID {
        let needsScope = source.startAccessingSecurityScopedResource()
        defer { if needsScope { source.stopAccessingSecurityScopedResource() } }

        let ext = source.pathExtension.lowercased()
        guard ext == "ipa" || ext == "pkg" || ext == "zip" else {
            throw NSError(
                domain: "UnifiedDownloadManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "sign_import_wrong_type".localized]
            )
        }

        let meta = IPAMetadata.read(at: source)
        let name = meta?.appName
            ?? source.deletingPathExtension().lastPathComponent
        let bundle = meta?.bundleIdentifier ?? ""
        let version: String = {
            if let v = meta?.version, !v.isEmpty { return v }
            return "1.0"
        }()
        let family = meta?.inferredDeviceFamily ?? .phone
        let fileExt = (ext == "zip") ? "ipa" : ext

        if let existing = downloadRequests.first(where: {
            $0.bundleIdentifier == bundle
                && $0.version == version
                && $0.package.deviceFamily == family
                && (bundle.isEmpty ? $0.name == name : true)
                && $0.localFilePath != nil
        }) {
            return existing.id
        }

        var destination = uniqueDestinationURL(
            bundleId: bundle.isEmpty ? name : bundle,
            version: version,
            fallbackName: name,
            fileExtension: fileExt,
            versionId: nil
        )
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = destination
                .deletingLastPathComponent()
                .appendingPathComponent("\(UUID().uuidString)-\(destination.lastPathComponent)")
        }
        try FileManager.default.copyItem(at: source, to: destination)

        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?
            .int64Value ?? 0

        let id = addDownload(
            bundleIdentifier: bundle,
            name: name,
            version: version,
            identifier: 0,
            iconURL: nil,
            versionId: nil,
            deviceFamily: family
        )
        guard let request = downloadRequests.first(where: { $0.id == id }) else { return id }
        request.localFilePath = destination.path
        request.runtime.status = .completed
        request.runtime.progressValue = 1
        request.runtime.totalBytes = size
        request.runtime.completedBytes = size
        request.runtime.error = nil
        completedRequests.insert(id)
        activeDownloads.remove(id)
        waitingDownloads.remove(id)
        saveDownloadTasks()
        return id
    }

    /// Download an IPA/PKG from a direct URL, then import it into Library.
    @discardableResult
    func importPackage(fromRemoteURL url: URL) async throws -> UUID {
        let (temp, response) = try await URLSession.shared.download(from: url)
        let suggested = (response as? HTTPURLResponse)?
            .suggestedFilename
        let name = suggested
            ?? url.lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        let safeExt = (ext == "ipa" || ext == "pkg" || ext == "zip") ? ext : "ipa"
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).\(safeExt)")
        if FileManager.default.fileExists(atPath: staged.path) {
            try FileManager.default.removeItem(at: staged)
        }
        try FileManager.default.moveItem(at: temp, to: staged)
        defer { try? FileManager.default.removeItem(at: staged) }
        return try importCompletedPackage(from: staged)
    }

    func deleteDownload(request: DownloadRequest) {
        downloadManager.purgeDownloadArtifacts(downloadId: request.id.uuidString)
        IslandActivityManager.shared.end(key: islandKey(for: request), removeSnapshot: true)
        // Remove the on-disk IPA/PKG so force-refetch does not collide with orphans.
        let pathsToDelete: [String] = [
            request.localFilePath,
            requestDestinationPaths[request.id]
        ].compactMap { $0 }.filter { !$0.isEmpty }
        for path in Set(pathsToDelete) {
            reservedDestinationPaths.remove(path)
            if FileManager.default.fileExists(atPath: path) {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
        if let index = downloadRequests.firstIndex(where: { $0.id == request.id }) {
            downloadRequests.remove(at: index)
        }
        if let queueIndex = downloadQueue.firstIndex(where: { $0.id == request.id }) {
            downloadQueue.remove(at: queueIndex)
        }
        requestDestinationPaths.removeValue(forKey: request.id)
        activeDownloads.remove(request.id)
        completedRequests.remove(request.id)
        waitingDownloads.remove(request.id)
        saveDownloadTasks()
        syncBackgroundKeepAlive()
    }

    func startDownload(for request: DownloadRequest) {
        SoundEffects.play(.press)
        guard request.runtime.status != .completed else {
            return
        }

        guard !activeDownloads.contains(request.id),
              !waitingDownloads.contains(request.id) else {
            return
        }

        ActivityLogStore.shared.downloadStarted(
            name: request.name,
            bundleID: request.bundleIdentifier,
            version: request.version,
            source: Self.activitySource(for: request),
            bytes: request.runtime.totalBytes > 0 ? request.runtime.totalBytes : nil
        )

        if activeDownloads.count >= maxConcurrentDownloads {
            request.runtime.status = DownloadStatus.waiting
            waitingDownloads.insert(request.id)
            downloadQueue.append(request)
            syncBackgroundKeepAlive()
            return
        }

        let wasPaused = request.runtime.status == DownloadStatus.paused
        let savedProgress = request.runtime.progress
        let savedCompletedBytes = request.runtime.completedBytes
        let savedTotalBytes = request.runtime.totalBytes

        activeDownloads.insert(request.id)
        request.runtime.status = DownloadStatus.downloading
        request.runtime.error = nil
        request.runtime.isAuthFailure = false

        request.runtime.progress = Progress(totalUnitCount: 0)
        request.runtime.progress.completedUnitCount = 0

        IslandActivityManager.shared.allowRecreate(key: islandKey(for: request))
        reportIslandProgress(request)
        syncBackgroundKeepAlive()

        Task {
            let downloadId = request.id.uuidString
            let hasBackgroundTask = await self.downloadManager.hasBackgroundTask(for: downloadId)
            let hasSuspendedTasks = self.downloadManager.hasSuspendedTasks(for: downloadId)
            if hasBackgroundTask || hasSuspendedTasks || self.downloadManager.hasActiveDownload(for: downloadId) {
                await MainActor.run {
                    if hasSuspendedTasks || wasPaused {
                        self.downloadManager.resumeDownload(downloadId: downloadId)
                        request.runtime.progress = savedProgress
                        request.runtime.completedBytes = savedCompletedBytes
                        request.runtime.totalBytes = savedTotalBytes
                    }
                    self.restoreSingleDownloadHandler(for: request)
                }
                return
            }
            // Keep the Store session: reuse cookies/token, silent-reauth only when needed (cooldown).
            let account: Account
            do {
                account = try await AppStore.this.ensureFreshStoreSession(force: false)
            } catch {
                // One forced retry before failing the download as auth.
                do {
                    account = try await AppStore.this.ensureFreshStoreSession(force: true)
                } catch {
                    await MainActor.run {
                        request.runtime.isAuthFailure = true
                        request.runtime.error = (error as? LocalizedError)?.errorDescription
                            ?? "session_err_expired".localized
                        request.runtime.status = DownloadStatus.failed
                        self.activeDownloads.remove(request.id)
                        self.syncBackgroundKeepAlive()
                    }
                    self.processNextInQueue()
                    return
                }
            }

            if request.runtime.status == DownloadStatus.cancelled || request.runtime.status == DownloadStatus.paused {
                _ = await MainActor.run {
                    self.activeDownloads.remove(request.id)
                    self.syncBackgroundKeepAlive()
                }
                self.processNextInQueue()
                return
            }

            var workingAccount = account
            var purchaseResult = await self.purchase(for: request, account: workingAccount)

            // Autonomous storefront switch: if this account's region can't fetch the app,
            // try other signed-in Apple IDs (e.g. a free ID created for another country).
            if case .failure(let error) = purchaseResult, case .invalidCountry = error {
                let others = await MainActor.run { AppStore.this.otherAccounts() }
                for candidate in others {
                    await MainActor.run { AppStore.this.switchToAccount(candidate) }
                    let refreshed: Account
                    do {
                        refreshed = try await AppStore.this.ensureFreshStoreSession(force: false)
                    } catch {
                        do {
                            refreshed = try await AppStore.this.ensureFreshStoreSession(force: true)
                        } catch {
                            continue
                        }
                    }
                    let retry = await self.purchase(for: request, account: refreshed)
                    if case .success = retry {
                        workingAccount = refreshed
                        purchaseResult = retry
                        break
                    }
                    if case .failure(let retryError) = retry, case .invalidCountry = retryError {
                        continue
                    }
                    // Non-region failure on this account — keep trying remaining accounts.
                    purchaseResult = retry
                }
            }

            // Dead passwordToken — invalidate warm session and silent-reauth once before failing.
            if case .failure(let purchaseError) = purchaseResult,
               case .passwordTokenExpired = purchaseError {
                await MainActor.run {
                    AppStore.this.markStoreSessionInvalid(for: workingAccount.email)
                }
                do {
                    let refreshed = try await AppStore.this.ensureFreshStoreSession(force: true)
                    workingAccount = refreshed
                    purchaseResult = await self.purchase(for: request, account: workingAccount)
                } catch {
                    // Fall through — failure branch below surfaces the auth error.
                }
            }

            let storeAccount = Self.storeAccount(from: workingAccount)
            AuthenticationManager.shared.setCookies(storeAccount.cookies)

            switch purchaseResult {
            case .success(let purchase):
                // Free-app skip paths set licenseVerified=false — never treat that as ownership prefetch.
                let ownershipSongList: [[String: Any]] = {
                    guard purchase.licenseVerified else { return [] }
                    return purchase.downloadSongList ?? []
                }()
                var prefetchedSongList: [[String: Any]]? = nil
                var effectiveVersionId: String?
                let family = request.package.deviceFamily

                // TV / Watch / Mac / Vision: unpinned (or iOS-history) evid can return the wrong
                // platform package. Prefer a UI-seeded platform evid; otherwise resolve latest.
                if family.requiresPlatformVersionPin {
                    // Never reuse an iOS ownership/history songList for TV/Watch/Mac/Vision.
                    prefetchedSongList = nil
                    if let seeded = request.versionId?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !seeded.isEmpty {
                        effectiveVersionId = seeded
                    } else {
                        do {
                            let pinned = try await StorePlatformVersionLookup.latestExternalVersionID(
                                adamId: request.package.identifier,
                                countryCode: workingAccount.countryCode,
                                deviceFamily: family,
                                bundleId: request.bundleIdentifier
                            )
                            effectiveVersionId = pinned
                        } catch {
                            // ipatool: delisted TV can miss MDM offers but still redownload.
                            if family.allowsUnpinnedCatalogMiss,
                               Self.isPlatformCatalogMiss(error) {
                                effectiveVersionId = nil
                            } else {
                                await MainActor.run {
                                    request.runtime.error =
                                        "Could not resolve a \(family.displayName) build: \(error.localizedDescription)"
                                    request.runtime.status = DownloadStatus.failed
                                    self.activeDownloads.remove(request.id)
                                    self.syncBackgroundKeepAlive()
                                }
                                self.processNextInQueue()
                                return
                            }
                        }
                    }
                } else if let v = request.versionId, !v.isEmpty {
                    effectiveVersionId = v
                    if let first = ownershipSongList.first,
                       let ownedVersionId = Self.songVersionId(fromRawMetadata: first["metadata"]),
                       ownedVersionId == v {
                        prefetchedSongList = ownershipSongList
                    }
                } else if let first = ownershipSongList.first {
                    prefetchedSongList = ownershipSongList
                    effectiveVersionId = Self.songVersionId(fromRawMetadata: first["metadata"])
                } else {
                    do {
                        let dlResp = try await StoreRequest.shared.download(
                            appIdentifier: String(request.package.identifier),
                            account: storeAccount,
                            appVersion: nil,
                            deviceFamily: family
                        )
                        if let firstSong = dlResp.songList.first {
                            let latestId = firstSong.metadata.softwareVersionExternalIdentifier
                            effectiveVersionId = latestId.isEmpty ? nil : latestId
                        } else {
                            effectiveVersionId = nil
                        }
                    } catch {
                        effectiveVersionId = nil
                    }
                }

                if family.requiresPlatformVersionPin,
                   (effectiveVersionId ?? "").isEmpty,
                   !family.allowsUnpinnedCatalogMiss {
                    await MainActor.run {
                        request.runtime.error = request.runtime.error
                            ?? "Could not resolve a \(family.displayName) build for download"
                        request.runtime.status = DownloadStatus.failed
                        self.activeDownloads.remove(request.id)
                        self.syncBackgroundKeepAlive()
                    }
                    self.processNextInQueue()
                    return
                }

                if effectiveVersionId != request.versionId {
                    request.versionId = effectiveVersionId
                }

                if request.runtime.status == DownloadStatus.cancelled || request.runtime.status == DownloadStatus.paused {
                    _ = await MainActor.run { self.activeDownloads.remove(request.id) }
                    self.processNextInQueue()
                    return
                }

                proceedWithDownload(
                    for: request,
                    storeAccount: storeAccount,
                    prefetchedSongList: prefetchedSongList
                )
            case .failure(let error):
                await MainActor.run {
                    if case .passwordTokenExpired = error {
                        request.runtime.isAuthFailure = true
                        AppStore.this.markStoreSessionInvalid(for: workingAccount.email)
                    }
                    request.runtime.error = error.localizedDescription
                    request.runtime.status = DownloadStatus.failed
                    self.activeDownloads.remove(request.id)
                    self.syncBackgroundKeepAlive()
                }
                self.processNextInQueue()
            }
        }
    }

    private func purchase(
        for request: DownloadRequest,
        account: Account
    ) async -> Result<PurchaseResult, PurchaseError> {
        let storeAccount = Self.storeAccount(from: account)
        AuthenticationManager.shared.setCookies(storeAccount.cookies)
        return await purchaseManager.purchaseAppIfNeeded(
            appIdentifier: String(request.package.identifier),
            account: storeAccount,
            countryCode: account.countryCode,
            isFree: request.package.isFree,
            deviceFamily: request.package.deviceFamily
        )
    }

    private static func storeAccount(from account: Account) -> Account {
        Account(
            name: account.email,
            email: account.email,
            firstName: account.firstName,
            lastName: account.lastName,
            passwordToken: account.storeResponse.passwordToken,
            directoryServicesIdentifier: account.storeResponse.directoryServicesIdentifier,
            dsPersonId: account.storeResponse.directoryServicesIdentifier,
            cookies: account.cookies,
            countryCode: account.countryCode,
            pod: account.pod,
            storeResponse: account.storeResponse,
            deviceGUID: account.deviceGUID,
            hsc: account.hsc,
            adsid: account.adsid,
            idmsToken: account.idmsToken,
            kbsync: account.kbsync
        )
    }

    private func normalizedVersionId(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Shared Library reuse: completed IPA matching bundle + family + evid (evid authoritative).
    func findCompletedIPA(
        bundleIdentifier: String,
        deviceFamily: DeviceFamily,
        versionId: String?,
        versionLabel: String? = nil
    ) -> URL? {
        let wantedEvid = normalizedVersionId(versionId)
        let wantedLabel = (versionLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hits = downloadRequests.filter {
            $0.bundleIdentifier == bundleIdentifier
                && !$0.bundleIdentifier.isEmpty
                && $0.package.deviceFamily == deviceFamily
                && $0.runtime.status == .completed
                && FileManager.default.fileExists(atPath: $0.localFilePath ?? "")
        }
        if !wantedEvid.isEmpty {
            if let hit = hits.first(where: { normalizedVersionId($0.versionId) == wantedEvid }),
               let path = hit.localFilePath {
                return URL(fileURLWithPath: path)
            }
            return nil
        }
        if !wantedLabel.isEmpty,
           let hit = hits.first(where: {
               $0.version == wantedLabel || StoreFetchDecryptJobs.versionsCompatible($0.version, wantedLabel)
           }),
           let path = hit.localFilePath {
            return URL(fileURLWithPath: path)
        }
        return hits.first.flatMap { $0.localFilePath.map(URL.init(fileURLWithPath:)) }
    }

    private static func songVersionId(fromRawMetadata metadata: Any?) -> String? {
        guard let metadataDict = metadata as? [String: Any] else { return nil }
        let raw = metadataDict["softwareVersionExternalIdentifier"]
        if let n = raw as? Int { return String(n) }
        if let n = raw as? Int64 { return String(n) }
        if let s = raw as? String, !s.isEmpty { return s }
        return nil
    }

    private func proceedWithDownload(
        for request: DownloadRequest,
        storeAccount: Account,
        prefetchedSongList: [[String: Any]]? = nil
    ) {
        let bundleId = request.package.bundleIdentifier
        let version = request.version
        let destinationURL = uniqueDestinationURL(
            bundleId: bundleId,
            version: version,
            fallbackName: request.package.name,
            fileExtension: request.package.deviceFamily.packageExtension,
            versionId: request.versionId
        )

        reservedDestinationPaths.insert(destinationURL.path)
        requestDestinationPaths[request.id] = destinationURL.path

        downloadManager.downloadApp(
            appIdentifier: String(request.package.identifier),
            account: storeAccount,
            destinationURL: destinationURL,
            appVersion: request.versionId,
            downloadId: request.id.uuidString,
            prefetchedSongList: prefetchedSongList,
            maxConnections: request.maxConnections,
            deviceFamily: request.package.deviceFamily,
            progressHandler: { downloadProgress in
                Task { @MainActor in

                    request.runtime.updateProgress(
                        completed: downloadProgress.bytesDownloaded,
                        total: downloadProgress.totalBytes,
                        speed: downloadProgress.speed,
                        remainingTime: downloadProgress.remainingTime
                    )
                    request.runtime.speed = downloadProgress.formattedSpeed
                    request.runtime.activeConnections = downloadProgress.activeConnections

                    switch downloadProgress.status {
                    case .waiting:
                        request.runtime.status = DownloadStatus.waiting
                    case .downloading:
                        request.runtime.status = DownloadStatus.downloading
                    case .paused:
                        request.runtime.status = DownloadStatus.paused
                        request.runtime.activeConnections = 0
                    case .completed:
                        request.runtime.status = DownloadStatus.completed
                    case .failed:
                        request.runtime.status = DownloadStatus.failed
                    case .cancelled:
                        request.runtime.status = DownloadStatus.cancelled
                    }

                    switch downloadProgress.status {
                    case .completed:
                        self.reportIslandFinish(request)
                    case .failed:
                        self.reportIslandFail(request, cancelled: false)
                    case .cancelled:
                        self.reportIslandFail(request, cancelled: true)
                    default:
                        self.reportIslandProgress(request)
                    }

                    request.objectWillChange.send()
                    request.runtime.objectWillChange.send()
                }
            },
            completion: { result in
                Task { @MainActor in
                    guard request.runtime.status != .completed,
                          request.runtime.status != .failed else {
                        return
                    }

                    switch result {
                    case .success(let downloadResult):

                        request.runtime.updateProgress(
                            completed: downloadResult.fileSize,
                            total: downloadResult.fileSize
                        )
                        request.runtime.status = DownloadStatus.completed

                        request.localFilePath = downloadResult.fileURL.path
                        self.completedRequests.insert(request.id)
                        self.reservedDestinationPaths.remove(downloadResult.fileURL.path)
                        self.requestDestinationPaths.removeValue(forKey: request.id)

                        self.saveDownloadTasks()

                    case .failure(let error):
                        self.reservedDestinationPaths.remove(destinationURL.path)
                        self.requestDestinationPaths.removeValue(forKey: request.id)
                        request.runtime.error = error.localizedDescription
                        request.runtime.status = DownloadStatus.failed
                        if case .authenticationError = error {
                            request.runtime.isAuthFailure = true
                        }
                    }

                    if request.runtime.status == .completed {
                        self.reportIslandFinish(request)
                    } else {
                        self.reportIslandFail(request, cancelled: false)
                    }

                    self.recordDownloadFinished(request)

                    if request.runtime.status == .completed {
                        SoundEffects.play(.success)
                    } else if request.runtime.status == .failed {
                        SoundEffects.play(.error)
                        // Mac StoreAgent only unwraps dpInfo version 3. Newer packages fail —
                        // offer an explicit iPhone IPA fallback (no silent family swap).
                        if request.package.deviceFamily == .mac,
                           Self.isUnsupportedMacDPInfoError(request.runtime.error) {
                            self.pendingPhoneFallbackFromMac = request
                        }
                    }

                    self.activeDownloads.remove(request.id)
                    self.processNextInQueue()
                    self.syncBackgroundKeepAlive()
                }
            }
        )
    }

    private static func isUnsupportedMacDPInfoError(_ message: String?) -> Bool {
        guard let message, !message.isEmpty else { return false }
        let lower = message.lowercased()
        return lower.contains("unsupported mac transport dpinfo")
            || lower.contains("unsupported mac transport dplnfo")
    }

    /// MDM / product-page catalog miss (ipatool `errPlatformAppNotFound` / `errPlatformOffersNotFound`).
    private static func isPlatformCatalogMiss(_ error: Error) -> Bool {
        if let lookup = error as? StorePlatformVersionLookup.LookupError {
            switch lookup {
            case .appNotFound, .offersNotFound, .missingExternalVersionId, .productVersionNotFound:
                return true
            default:
                return false
            }
        }
        return false
    }

    /// When Mac unwrap can't handle the Store transport version, fetch the iPhone IPA instead.
    /// Call only after the user confirms the family swap in Library UI.
    @MainActor
    func confirmPhoneIPAFallback(from failed: DownloadRequest) {
        pendingPhoneFallbackFromMac = nil
        guard !failed.package.isTestFlight else { return }
        let adamId = failed.package.identifier
        guard adamId > 0 else { return }

        failed.runtime.error = [
            failed.runtime.error,
            "mac_dpinfo_fallback_phone_queued".localized
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        .joined(separator: "\n")

        let downloadId = addDownload(
            bundleIdentifier: failed.bundleIdentifier,
            name: failed.name,
            version: failed.version,
            identifier: adamId,
            iconURL: failed.package.iconURL,
            versionId: nil,
            price: failed.package.price,
            currency: failed.package.currency,
            deviceFamily: .phone
        )
        guard let phoneRequest = downloadRequests.first(where: { $0.id == downloadId }) else { return }
        phoneRequest.runtime.error = nil
        if phoneRequest.runtime.status == .waiting || phoneRequest.runtime.status == .failed
            || phoneRequest.runtime.status == .cancelled {
            startDownload(for: phoneRequest)
        }
    }

    @MainActor
    func dismissPhoneIPAFallback() {
        pendingPhoneFallbackFromMac = nil
    }

    private func processNextInQueue() {
        guard !downloadQueue.isEmpty else { return }
        guard activeDownloads.count < maxConcurrentDownloads else { return }

        let nextRequest = downloadQueue.removeFirst()
        waitingDownloads.remove(nextRequest.id)

        startDownload(for: nextRequest)
    }

    func cancelDownload(request: DownloadRequest) {
        SoundEffects.play(.fall)
        if let index = downloadQueue.firstIndex(where: { $0.id == request.id }) {
            downloadQueue.remove(at: index)
        }
        waitingDownloads.remove(request.id)

        if activeDownloads.contains(request.id) {
            if request.package.isTestFlight {
                TestFlightDownloadManager.shared.cancelUnifiedDownload(taskID: request.id)
            } else {
                downloadManager.cancelDownload(downloadId: request.id.uuidString)
            }
            activeDownloads.remove(request.id)
            processNextInQueue()
        } else {
            if request.package.isTestFlight {
                TestFlightDownloadManager.shared.cancelUnifiedDownload(taskID: request.id)
            } else {
                downloadManager.cancelDownload(downloadId: request.id.uuidString)
            }
        }

        request.runtime.status = DownloadStatus.cancelled
        request.runtime.activeConnections = 0
        request.runtime.error = nil
        request.runtime.isAuthFailure = false
        reportIslandFail(request, cancelled: true)
        saveDownloadTasks()
        syncBackgroundKeepAlive()
    }

    func pauseDownload(request: DownloadRequest) {
        SoundEffects.play(.tap)
        if waitingDownloads.contains(request.id) {
            if let index = downloadQueue.firstIndex(where: { $0.id == request.id }) {
                downloadQueue.remove(at: index)
            }
            waitingDownloads.remove(request.id)
            request.runtime.status = DownloadStatus.paused
            request.runtime.activeConnections = 0
            reportIslandProgress(request)
            saveDownloadTasks()
            syncBackgroundKeepAlive()
            return
        }

        if request.package.isTestFlight {
            guard request.runtime.status == DownloadStatus.downloading else { return }
            TestFlightDownloadManager.shared.pauseUnifiedDownload(taskID: request.id)
            request.runtime.status = DownloadStatus.paused
            request.runtime.activeConnections = 0
            activeDownloads.remove(request.id)
            reportIslandProgress(request)
            saveDownloadTasks()
            syncBackgroundKeepAlive()
            return
        }

        if activeDownloads.contains(request.id) {
            downloadManager.pauseDownload(downloadId: request.id.uuidString)
            request.runtime.status = DownloadStatus.paused
            request.runtime.activeConnections = 0
            activeDownloads.remove(request.id)
            reportIslandProgress(request)
            processNextInQueue()
            saveDownloadTasks()
            syncBackgroundKeepAlive()
        }
    }

    func resumeDownload(request: DownloadRequest) {
        SoundEffects.play(.tap)
        guard request.runtime.status == DownloadStatus.paused ||
              request.runtime.status == DownloadStatus.failed ||
              request.runtime.status == DownloadStatus.cancelled else { return }

        let forceSessionRefresh = request.runtime.isAuthFailure
            || (request.runtime.error?.localizedCaseInsensitiveContains("authentication") == true)
        request.runtime.error = nil
        request.runtime.isAuthFailure = false
        if request.package.isTestFlight {
            request.runtime.status = .downloading
            activeDownloads.insert(request.id)
            reportIslandProgress(request)
            syncBackgroundKeepAlive()
            TestFlightDownloadManager.shared.resumeUnifiedDownload(
                taskID: request.id,
                bundle: request.package.bundleIdentifier
            )
            return
        }
        if forceSessionRefresh {
            Task {
                _ = try? await AppStore.this.ensureFreshStoreSession(force: true)
                await MainActor.run {
                    self.startDownload(for: request)
                }
            }
            return
        }
        startDownload(for: request)
    }

    func beginTestFlightTask(taskID: UUID) {
        guard let request = downloadRequests.first(where: { $0.id == taskID }) else { return }
        activeDownloads.insert(taskID)
        IslandActivityManager.shared.allowRecreate(key: islandKey(for: request))
        reportIslandProgress(request)
        syncBackgroundKeepAlive()
    }

    func finishTestFlightTask(taskID: UUID) {
        guard let request = downloadRequests.first(where: { $0.id == taskID }) else { return }
        activeDownloads.remove(taskID)
        reportIslandFinish(request)
        processNextInQueue()
        syncBackgroundKeepAlive()
    }

    func failTestFlightTask(taskID: UUID) {
        guard let request = downloadRequests.first(where: { $0.id == taskID }) else { return }
        activeDownloads.remove(taskID)
        reportIslandFail(request, cancelled: false)
        processNextInQueue()
        syncBackgroundKeepAlive()
    }

    private func syncBackgroundKeepAlive() {
        let isBusy = !activeDownloads.isEmpty || !waitingDownloads.isEmpty

        if keepAliveActive, !isBusy || !isInBackground || !InstallKeepAlive.shared.isActive {
            keepAliveActive = false
            keepAliveRetryAt = Date().addingTimeInterval(30)
            InstallKeepAlive.shared.stop("download")
        }

        if isBusy, isInBackground, !keepAliveActive, Date() >= keepAliveRetryAt {
            keepAliveActive = true
            InstallKeepAlive.shared.start("download")
        }

        if isBusy {
            startIslandTicker()
            syncIslandProgress()
        } else {
            stopIslandTicker()
        }
    }

    private func reportIslandProgress(_ request: DownloadRequest) {
        guard request.runtime.status != .completed else { return }

        let status: String
        let phase: String
        switch request.runtime.status {
        case .waiting:
            status = "running"
            phase = "download_waiting".localized
        case .paused:
            status = "paused"
            phase = "download_paused".localized
        case .failed:
            status = "failed"
            phase = "failed".localized
        case .cancelled:
            status = "cancelled"
            phase = "decrypt_state_cancelled".localized
        default:
            status = "running"
            phase = "downloading".localized
        }

        IslandActivityManager.shared.start(
            key: islandKey(for: request),
            kind: IslandTaskKind.download,
            title: request.package.name,
            phase: phase,
            detail: request.runtime.speed,
            progress: request.runtime.progressValue,
            remaining: Self.islandRemaining(request.runtime.remainingTime),
            status: status
        )
    }

    private func reportIslandFinish(_ request: DownloadRequest) {
        IslandActivityManager.shared.finish(key: islandKey(for: request), detail: request.package.name)
    }

    private func reportIslandFail(_ request: DownloadRequest, cancelled: Bool) {
        IslandActivityManager.shared.fail(
            key: islandKey(for: request),
            reason: cancelled ? "" : (request.runtime.error ?? ""),
            cancelled: cancelled
        )
    }

    private func reconcileIslandActivities() {
        let keys = Set(downloadRequests.map { islandKey(for: $0) })
        IslandActivityManager.shared.endOrphanedDownloadActivities(validKeys: keys)

        for request in downloadRequests {
            let key = islandKey(for: request)
            guard IslandActivityManager.shared.hasActivity(key: key) else { continue }
            switch request.runtime.status {
            case .completed:
                IslandActivityManager.shared.finish(key: key)
            case .failed:
                IslandActivityManager.shared.fail(key: key, reason: request.runtime.error ?? "")
            case .cancelled:
                IslandActivityManager.shared.fail(key: key, reason: "", cancelled: true)
            default:
                reportIslandProgress(request)
            }
        }
    }

    private func startIslandTicker() {
        guard islandTicker == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncIslandProgress() }
        }
        RunLoop.main.add(timer, forMode: .common)
        islandTicker = timer
    }

    private func stopIslandTicker() {
        islandTicker?.invalidate()
        islandTicker = nil
    }

    private func syncIslandProgress() {
        for request in downloadRequests where activeDownloads.contains(request.id) {
            reportIslandProgress(request)
        }
    }

    private func islandKey(for request: DownloadRequest) -> String {
        IslandTaskKey.download(request.id)
    }

    private static func islandRemaining(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        return islandDurationString(Int32(seconds.rounded()))
    }

    var queuePosition: (Int, Int) {
        let waiting = downloadQueue.count
        let active = activeDownloads.count
        return (active, waiting)
    }
}

struct DownloadArchive {
    let bundleIdentifier: String
    let name: String
    let version: String
    let identifier: Int
    let iconURL: String?
    let description: String?
    let price: Double?
    let currency: String?
    let isTestFlight: Bool
    let deviceFamily: DeviceFamily

    var isFree: Bool { (price ?? 0.0) == 0.0 }

    init(
        bundleIdentifier: String,
        name: String,
        version: String,
        identifier: Int = 0,
        iconURL: String? = nil,
        description: String? = nil,
        price: Double? = nil,
        currency: String? = nil,
        isTestFlight: Bool = false,
        deviceFamily: DeviceFamily = .phone
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.version = version
        self.identifier = identifier
        self.iconURL = iconURL
        self.description = description
        self.price = price
        self.currency = currency
        self.isTestFlight = isTestFlight
        self.deviceFamily = deviceFamily
    }
}

class DownloadRuntime: ObservableObject {
    struct SpeedSample: Sendable, Codable {
        let time: TimeInterval
        let bytes: Int64
        let speed: Double
    }

    @Published var status: DownloadStatus = DownloadStatus.waiting {
        didSet { if oldValue != status { persistCurve(force: true) } }
    }
    @Published var progress: Progress = Progress(totalUnitCount: 0)
    @Published var speed: String = ""
    @Published var error: String?
    @Published var isAuthFailure: Bool = false
    @Published var progressValue: Double = 0.0
    @Published var completedBytes: Int64 = 0
    @Published var totalBytes: Int64 = 0
    @Published var activeConnections: Int = 0
    @Published var bytesPerSecond: Double = 0
    @Published var remainingTime: TimeInterval = 0

    var curveIdentifier: String?
    private(set) var speedSamples: [SpeedSample] = []
    private var lastSampleTime: TimeInterval = 0
    private var lastSampleBytes: Int64 = 0
    private var samplesSincePersist = 0

    init() {

        progress.completedUnitCount = 0
    }

    func applyStoredSamples(_ list: [SpeedSample]) {
        guard speedSamples.isEmpty, !list.isEmpty else { return }
        speedSamples = list
        if let last = list.last {
            lastSampleTime = last.time
            lastSampleBytes = last.bytes
        }
        objectWillChange.send()
    }

    @MainActor
    func updateProgress(completed: Int64, total: Int64, speed: Double = 0, remainingTime: TimeInterval = 0) {

        progress = Progress(totalUnitCount: total)
        progress.completedUnitCount = completed
        progressValue = total > 0 ? Double(completed) / Double(total) : 0.0
        completedBytes = completed
        totalBytes = total
        bytesPerSecond = speed
        self.remainingTime = remainingTime
        recordSample(completed: completed, speed: speed)

        objectWillChange.send()
    }

    private func recordSample(completed: Int64, speed: Double) {
        let now = Date().timeIntervalSince1970
        if lastSampleTime == 0 {
            lastSampleTime = now
            lastSampleBytes = completed
            speedSamples.append(SpeedSample(time: now, bytes: completed, speed: max(0, speed)))
            persistCurve()
            return
        }
        let dt = now - lastSampleTime
        guard dt >= 0.2 || completed != lastSampleBytes else { return }
        let delta = Double(max(0, completed - lastSampleBytes))
        let measured = dt > 0 ? delta / dt : 0
        speedSamples.append(SpeedSample(time: now, bytes: completed, speed: speed > 0 ? speed : measured))
        lastSampleTime = now
        lastSampleBytes = completed
        if speedSamples.count > 4000 {
            speedSamples.removeFirst(speedSamples.count - 4000)
        }
        persistCurve()
    }

    private func persistCurve(force: Bool = false) {
        guard let curveIdentifier, !speedSamples.isEmpty else { return }
        samplesSincePersist += 1
        guard force || samplesSincePersist >= 20 else { return }
        samplesSincePersist = 0
        let snapshot = speedSamples
        Task.detached(priority: .utility) {
            await SpeedCurveStore.shared.save(id: curveIdentifier, samples: snapshot)
        }
    }
}

enum DownloadStatus: String, Codable {
    case waiting
    case downloading
    case paused
    case completed
    case failed
    case cancelled
}

class DownloadRequest: Identifiable, ObservableObject, Equatable, @unchecked Sendable {
    let id: UUID
    let bundleIdentifier: String
    let version: String
    let name: String
    var createdAt: Date
    let package: DownloadArchive
    var versionId: String?
    @Published var localFilePath: String?
    @Published var maxConnections: Int

    private var cancellables: Set<AnyCancellable> = []
    @Published var runtime: DownloadRuntime { didSet { bindRuntime() } }

    var iconURL: String? {
        return package.iconURL
    }

    var isTestFlight: Bool {
        package.isTestFlight
            || localFilePath?.contains("/TestFlight/") == true
            || localFilePath?.hasPrefix("TestFlight/") == true
    }

    var identifier: Int {
        return package.identifier
    }

    init(id: UUID = UUID(), bundleIdentifier: String, version: String, name: String, package: DownloadArchive,
         versionId: String? = nil, maxConnections: Int? = nil) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.name = name
        self.createdAt = Date()
        self.package = package
        self.versionId = versionId
        self.maxConnections = DownloadConnectionSettings.clamp(maxConnections ?? DownloadConnectionSettings.defaultValue)
        self.runtime = DownloadRuntime()
        self.runtime.curveIdentifier = id.uuidString
        let curveID = id.uuidString
        let runtime = self.runtime
        Task { @MainActor in
            let stored = await SpeedCurveStore.shared.load(id: curveID)
            runtime.applyStoredSamples(stored)
        }

        bindRuntime()
    }

    private func bindRuntime() {
        cancellables.removeAll()
        runtime.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    var hint: String {
        if let error = runtime.error {
            return error
        }
        return switch runtime.status {
        case DownloadStatus.waiting:
            "download_waiting".localized
        case DownloadStatus.downloading:
            [
                String(Int(runtime.progressValue * 100)) + "%",
                runtime.speed.isEmpty ? "" : runtime.speed,
            ]
            .compactMap { $0 }
            .joined(separator: " ")
        case DownloadStatus.paused:
            "download_paused".localized
        case DownloadStatus.completed:
            "download_completed".localized
        case DownloadStatus.failed:
            "download_failed".localized
        case DownloadStatus.cancelled:
            "status_cancelled".localized
        }
    }

    static func == (lhs: DownloadRequest, rhs: DownloadRequest) -> Bool {
        return lhs.id == rhs.id
    }
}

extension UnifiedDownloadManager {

    nonisolated private static let persistenceQueue = DispatchQueue(label: "download.persistence", qos: .utility)
    nonisolated(unsafe) private static var lastPersistedSequence = 0

    func saveDownloadTasks() {
        persistSequence += 1
        let sequence = persistSequence

        let saveData = DownloadTasksSaveData(
            downloadRequests: downloadRequests.map { request in
                DownloadRequestSaveData(
                    id: request.id,
                    bundleIdentifier: request.bundleIdentifier,
                    version: request.version,
                    name: request.name,
                    package: request.package,
                    versionId: request.versionId,
                    runtime: DownloadRuntimeSaveData(
                        status: request.runtime.status,
                        progressValue: request.runtime.progressValue,
                        error: request.runtime.error,
                        speed: request.runtime.speed,
                        localFilePath: request.localFilePath.map { relativePath(for: $0) }
                    ),
                    createdAt: request.createdAt,
                    maxConnections: request.maxConnections
                )
            },
            completedRequests: Array(completedRequests),
            activeDownloads: Array(activeDownloads),
            waitingDownloads: Array(waitingDownloads),
            queueOrder: downloadQueue.map { $0.id }
        )

        Self.persistenceQueue.async {
            guard sequence > Self.lastPersistedSequence else { return }
            Self.lastPersistedSequence = sequence
            if DownloadStore.shared.isAvailable {
                DownloadStore.shared.save(saveData)
            } else {
                Self.saveLegacy(saveData)
            }
        }
    }

    nonisolated private static func saveLegacy(_ saveData: DownloadTasksSaveData) {
        guard let data = try? JSONEncoder().encode(saveData) else { return }
        let url = tasksFileURL
        let manager = FileManager.default
        if manager.fileExists(atPath: url.path) {
            let backup = url.appendingPathExtension("bak")
            try? manager.removeItem(at: backup)
            try? manager.copyItem(at: url, to: backup)
        }
        try? data.write(to: url, options: .atomic)
        UserDefaults.standard.set(data, forKey: "DownloadTasks")
    }

    nonisolated static var tasksFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DownloadTasks.json")
    }

    static func loadPersistedTasksData() -> Data? {
        if let stored = DownloadStore.shared.load(),
           let data = try? JSONEncoder().encode(stored) {
            return data
        }

        let url = tasksFileURL
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(DownloadTasksSaveData.self, from: data) {
            DownloadStore.shared.save(decoded)
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("migrated"))
            return data
        }

        let backup = url.appendingPathExtension("bak")
        if let data = try? Data(contentsOf: backup),
           let decoded = try? JSONDecoder().decode(DownloadTasksSaveData.self, from: data) {
            DownloadStore.shared.save(decoded)
            return data
        }

        if let data = UserDefaults.standard.data(forKey: "DownloadTasks"),
           let decoded = try? JSONDecoder().decode(DownloadTasksSaveData.self, from: data) {
            DownloadStore.shared.save(decoded)
            UserDefaults.standard.removeObject(forKey: "DownloadTasks")
            return data
        }

        return nil
    }

    func restoreDownloadTasks() {

        guard let data = Self.loadPersistedTasksData() else {
            return
        }

        let saveData: DownloadTasksSaveData
        do {
            saveData = try JSONDecoder().decode(DownloadTasksSaveData.self, from: data)
        } catch {
            return
        }

        let documentsPath = documentsDirectory.path
        let downloadsPath = downloadsDirectory.path
        let descriptors: [(id: UUID, bundleId: String, version: String, relativePath: String?, packageExtension: String)] =
            saveData.downloadRequests.map {
                let ext = DeviceFamily.decodePersisted($0.packageDeviceFamily)?.packageExtension ?? "ipa"
                return ($0.id, $0.bundleIdentifier, $0.version, $0.runtime.localFilePath, ext)
            }

        DispatchQueue.global(qos: .utility).async {
            let resolved = Self.resolveLocalFiles(for: descriptors, documentsPath: documentsPath, downloadsPath: downloadsPath)
            Task { @MainActor in
                self.finishRestore(saveData: saveData, resolvedPaths: resolved)
            }
        }
    }

    private nonisolated static func resolveLocalFiles(
        for descriptors: [(id: UUID, bundleId: String, version: String, relativePath: String?, packageExtension: String)],
        documentsPath: String,
        downloadsPath: String
    ) -> [UUID: String?] {
        var result: [UUID: String?] = [:]
        let fileManager = FileManager.default
        let libraryDir = NSSearchPathForDirectoriesInDomains(.libraryDirectory, .userDomainMask, true).first
        let cachesDir = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first
        let appSupportDir = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first

        let searchDirectories: [URL] = [
            URL(fileURLWithPath: downloadsPath),
            URL(fileURLWithPath: documentsPath),
            libraryDir.map { URL(fileURLWithPath: $0) },
            cachesDir.map { URL(fileURLWithPath: $0) },
            appSupportDir.map { URL(fileURLWithPath: $0).appendingPathComponent("Downloads") },
            appSupportDir.map { URL(fileURLWithPath: $0) }
        ].compactMap { $0 }

        for desc in descriptors {
            guard let relativePath = desc.relativePath else {
                result[desc.id] = nil
                continue
            }

            let packageExt = desc.packageExtension.lowercased().isEmpty ? "ipa" : desc.packageExtension.lowercased()
            let acceptedExtensions: Set<String> = packageExt == "pkg" ? ["pkg"] : ["ipa", "pkg"]

            let fullPath = (documentsPath as NSString).appendingPathComponent(relativePath)
            var resolvedPath: String? = nil

            if fileManager.fileExists(atPath: fullPath) {
                resolvedPath = fullPath
            } else {
                let fileName = (relativePath as NSString).lastPathComponent
                let standardFileName = "\(desc.bundleId)_\(desc.version).\(packageExt)"
                // Also try the opposite extension when a family was remapped or persistence was legacy.
                let alternateExt = packageExt == "pkg" ? "ipa" : "pkg"
                let alternateFileName = "\(desc.bundleId)_\(desc.version).\(alternateExt)"
                let searchFileNames = Array(Set([fileName, standardFileName, alternateFileName]))

                for dir in searchDirectories {
                    for fname in searchFileNames {
                        let candidate = dir.appendingPathComponent(fname).path
                        if fileManager.fileExists(atPath: candidate) {
                            resolvedPath = candidate
                            break
                        }
                    }
                    if resolvedPath != nil { break }
                }

                if resolvedPath == nil {
                    for dir in searchDirectories {
                        guard let enumerator = fileManager.enumerator(
                            at: dir,
                            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                            options: [.skipsHiddenFiles, .skipsPackageDescendants]
                        ) else { continue }

                        for case let url as URL in enumerator {
                            guard acceptedExtensions.contains(url.pathExtension.lowercased()) else { continue }
                            let matchByName = searchFileNames.contains(url.lastPathComponent)
                            let matchById = url.lastPathComponent.contains(desc.bundleId)
                                && url.lastPathComponent.contains(desc.version)
                            if matchByName || matchById {
                                resolvedPath = url.path
                                break
                            }
                        }
                        if resolvedPath != nil { break }
                    }
                }
            }

            result[desc.id] = resolvedPath
        }

        return result
    }

    private func finishRestore(saveData: DownloadTasksSaveData, resolvedPaths: [UUID: String?]) {
        var restoredRequests: [DownloadRequest] = []
        var seenKeys = Set<String>()

        for saveRequest in saveData.downloadRequests {
            let evid = normalizedVersionId(saveRequest.versionId)
            let key = "\(saveRequest.bundleIdentifier)|\(saveRequest.version)|\(evid)|\(saveRequest.package?.deviceFamily.rawValue ?? "")"
            if seenKeys.contains(key) {
                continue
            }
            // Unknown device-family tokens fail closed — skip the row.
            guard let archive = saveRequest.package else { continue }
            seenKeys.insert(key)

            let request = DownloadRequest(
                id: saveRequest.id,
                bundleIdentifier: saveRequest.bundleIdentifier,
                version: saveRequest.version,
                name: saveRequest.name,
                package: archive,
                versionId: saveRequest.versionId,
                maxConnections: saveRequest.maxConnections
            )

            request.runtime.status = saveRequest.runtime.status
            request.runtime.progressValue = saveRequest.runtime.progressValue
            request.runtime.error = saveRequest.runtime.error
            request.runtime.speed = saveRequest.runtime.speed
            request.createdAt = saveRequest.createdAt

            if let resolved = resolvedPaths[saveRequest.id], let path = resolved {
                request.localFilePath = path
            } else {
                request.localFilePath = nil
                if request.runtime.status == .completed {
                    request.runtime.status = .cancelled
                    request.runtime.error = "dl_err_local_file_missing".localized
                }
            }

            restoredRequests.append(request)
        }

        let preexisting = downloadRequests.filter { request in
            !restoredRequests.contains(where: { $0.id == request.id })
        }
        downloadRequests = preexisting + restoredRequests

        completedRequests = Set(saveData.completedRequests)
        let savedActive = Set(saveData.activeDownloads)
        let savedWaiting = Set(saveData.waitingDownloads ?? [])

        var newActive: Set<UUID> = []
        var newWaiting: Set<UUID> = []

        for request in downloadRequests {
            if completedRequests.contains(request.id) {
                if request.localFilePath != nil {
                    request.runtime.status = .completed
                } else {
                    completedRequests.remove(request.id)
                    request.runtime.status = .cancelled
                    request.runtime.error = "dl_err_local_file_missing".localized
                }
            } else if savedActive.contains(request.id) {
                request.runtime.status = .downloading
                newActive.insert(request.id)
            } else if savedWaiting.contains(request.id) {
                request.runtime.status = .waiting
                newWaiting.insert(request.id)
            }
        }

        activeDownloads = newActive.union(activeDownloads)
        waitingDownloads = newWaiting.union(waitingDownloads)

        if let queueOrder = saveData.queueOrder {
            downloadQueue = queueOrder.compactMap { requestId in
                downloadRequests.first(where: { $0.id == requestId && newWaiting.contains(requestId) })
            }
        } else {
            downloadQueue = downloadRequests.filter { newWaiting.contains($0.id) }
        }

        syncDownloadStatus()
    }

    func syncDownloadStatus() {

        Task { @MainActor in
            let activeIds = await downloadManager.activeDownloadIds

            for request in downloadRequests {
                let hasActiveTask = activeIds.contains(request.id.uuidString)

                if request.runtime.status == .downloading && !hasActiveTask && !activeDownloads.contains(request.id) {
                    request.runtime.status = .paused
                    activeDownloads.remove(request.id)
                } else if request.runtime.status == .paused && hasActiveTask {
                    request.runtime.status = .downloading
                    activeDownloads.insert(request.id)
                }
            }

            let validActive = activeDownloads.filter { id in
                downloadRequests.contains(where: { $0.id == id })
            }
            activeDownloads = validActive

            let refreshed = downloadRequests
            downloadRequests = refreshed

            for request in downloadRequests where IslandActivityManager.shared.hasActivity(key: islandKey(for: request)) {
                reportIslandProgress(request)
            }

            syncBackgroundKeepAlive()
        }
    }

    func pauseAllDownloads() {

        for request in downloadRequests {
            if request.runtime.status == DownloadStatus.downloading {
                downloadManager.pauseDownload(downloadId: request.id.uuidString)
                request.runtime.status = DownloadStatus.paused
                request.runtime.activeConnections = 0
                activeDownloads.remove(request.id)
                reportIslandProgress(request)
            }
            if request.runtime.status == DownloadStatus.waiting {
                request.runtime.status = DownloadStatus.paused
                request.runtime.activeConnections = 0
                waitingDownloads.remove(request.id)
                reportIslandProgress(request)
            }
        }

        downloadQueue.removeAll()

        saveDownloadTasks()
        syncBackgroundKeepAlive()
    }

    func resumeAllDownloads() {

        let pausedRequests = downloadRequests.filter {
            $0.runtime.status == DownloadStatus.paused
        }

        for request in pausedRequests {
            startDownload(for: request)
        }

        saveDownloadTasks()
    }
}

struct DownloadTasksSaveData: Codable {
    let downloadRequests: [DownloadRequestSaveData]
    let completedRequests: [UUID]
    let activeDownloads: [UUID]
    let waitingDownloads: [UUID]?
    let queueOrder: [UUID]?
}

struct DownloadRequestSaveData: Codable {
    let id: UUID
    let bundleIdentifier: String
    let version: String
    let name: String
    let packageIdentifier: Int
    let packageIconURL: String?
    let packagePrice: Double?
    let packageCurrency: String?
    var packageIsTestFlight: Bool?
    var packageDeviceFamily: String?
    let versionId: String?
    let runtime: DownloadRuntimeSaveData
    var createdAt: Date
    var maxConnections: Int?

    init(id: UUID, bundleIdentifier: String, version: String, name: String, package: DownloadArchive, versionId: String?, runtime: DownloadRuntimeSaveData, createdAt: Date, maxConnections: Int? = nil) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.name = name
        self.packageIdentifier = package.identifier
        self.packageIconURL = package.iconURL
        self.packagePrice = package.price
        self.packageCurrency = package.currency
        self.packageIsTestFlight = package.isTestFlight
        self.packageDeviceFamily = package.deviceFamily.persistenceToken
        self.versionId = versionId
        self.runtime = runtime
        self.createdAt = createdAt
        self.maxConnections = maxConnections
    }

    var package: DownloadArchive? {
        guard let family = DeviceFamily.decodePersisted(packageDeviceFamily) else {
            // Unknown token — fail closed rather than silently becoming phone.
            return nil
        }
        return DownloadArchive(
            bundleIdentifier: bundleIdentifier,
            name: name,
            version: version,
            identifier: packageIdentifier,
            iconURL: packageIconURL,
            price: packagePrice,
            currency: packageCurrency,
            isTestFlight: packageIsTestFlight ?? false,
            deviceFamily: family
        )
    }
}

struct DownloadRuntimeSaveData: Codable {
    let status: DownloadStatus
    let progressValue: Double
    let error: String?
    let speed: String
    let localFilePath: String?
}
