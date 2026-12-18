import Foundation
import CryptoKit
import SwiftUI
import UIKit
import AppleAuth

extension AppStoreDownloadManager {
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {

        if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
            if let completionHandler = appDelegate.backgroundSessionCompletionHandler {

                DispatchQueue.main.async {
                    completionHandler()
                    appDelegate.backgroundSessionCompletionHandler = nil
                }
            }
        }
    }
}

struct DownloadStoreItem: Codable {
    let url: String
    let md5: String
    let sinfs: [DownloadSinfInfo]
    let metadata: DownloadAppMetadata
    /// Mac App Store package unwrap blob (`sinfs[].dpInfo`, 88 bytes). Base64 when persisted.
    var dpInfoBase64: String? = nil

    var dpInfo: Data? {
        guard let dpInfoBase64, let data = Data(base64Encoded: dpInfoBase64), data.count == 88 else {
            return nil
        }
        return data
    }
}

struct DownloadAppMetadata: Codable {
    let bundleId: String
    let bundleDisplayName: String
    let bundleShortVersionString: String
    let softwareVersionExternalIdentifier: String
    let softwareVersionExternalIdentifiers: [Int]?
}

struct DownloadSinfInfo: Codable {
    let id: Int
    let sinf: String
}

@MainActor
class IPAProcessor: @unchecked Sendable {
    static let shared = IPAProcessor()

    private init() {}

    func processIPA(
        at ipaPath: URL,
        withSinfs sinfs: [Any],
        completion: @escaping (Result<URL, Error>) -> Void
    ) {

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let startTime = Date()
                let processedIPA = try self.processIPAFast(at: ipaPath, withSinfs: sinfs)
                _ = Date().timeIntervalSince(startTime)
                DispatchQueue.main.async {
                    completion(.success(processedIPA))
                }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
    }

    nonisolated private func processIPAFast(at ipaPath: URL, withSinfs sinfs: [Any]) throws -> URL {

        let ipaData = try Data(contentsOf: ipaPath, options: .alwaysMapped)

        guard let eocd = FastZipArchive.findEndOfCentralDirectory(in: ipaData) else {
            throw NSError(domain: "IPAProcessing", code: 10, userInfo: [NSLocalizedDescriptionKey: "dl_err_ipa_no_central_dir".localized])
        }

        let entries = try FastZipArchive.readCentralDirectory(from: ipaData, eocd: eocd)

        let appFolderName = findAppFolderName(in: entries)
        guard let appName = appFolderName else {
            throw NSError(domain: "IPAProcessing", code: 11, userInfo: [NSLocalizedDescriptionKey: "dl_err_ipa_no_app_folder".localized])
        }

        let sinfFiles = try generateSinfFiles(sinfs: sinfs, appName: appName)
        let metadataPlist = generateiTunesMetadataPlist(
            appName: appName,
            entries: entries,
            ipaData: ipaData
        )

        var filesToAdd: [(path: String, data: Data)] = []

        for (index, sinfData) in sinfFiles.enumerated() {
            let sinfPath = "Payload/\(appName).app/SC_Info/\(appName).sinf"
            if index == 0 {
                filesToAdd.append((sinfPath, sinfData))
            } else {
                let altPath = "Payload/\(appName).app/SC_Info/\(appName)_\(index).sinf"
                filesToAdd.append((altPath, sinfData))
            }
        }

        filesToAdd.append(("iTunesMetadata.plist", metadataPlist))

        let success = FastZipArchive.shared.addFiles(
            toZipAtPath: ipaPath.path,
            files: filesToAdd
        )

        guard success else {
            throw NSError(domain: "IPAProcessing", code: 12, userInfo: [NSLocalizedDescriptionKey: "dl_err_incremental_add".localized])
        }

        return ipaPath
    }

    nonisolated private func findAppFolderName(in entries: [FastZipArchive.CentralDirectoryEntry]) -> String? {
        for entry in entries {
            let path = entry.filename
            if path.hasPrefix("Payload/") && path.hasSuffix(".app/") {
                let name = path
                    .replacingOccurrences(of: "Payload/", with: "")
                    .replacingOccurrences(of: ".app/", with: "")
                return name
            }
        }
        for entry in entries {
            let path = entry.filename
            if path.hasPrefix("Payload/") && path.contains(".app/") {
                if let range = path.range(of: "Payload/"),
                   let endRange = path.range(of: ".app/") {
                    let name = String(path[range.upperBound..<endRange.lowerBound])
                    return name
                }
            }
        }
        return nil
    }

    /// Decode Store-issued SINF blobs only. Never fabricate licensing metadata.
    /// Prefer personalized (non-universal UUID) SINFs first — free apps such as Google
    /// often ship a universal UUID SINF that FairPlay rejects when planted as App.sinf.
    nonisolated private func generateSinfFiles(sinfs: [Any], appName: String) throws -> [Data] {
        struct RankedSinf {
            let data: Data
            let id: Int
            let universal: Bool
        }
        var ranked: [RankedSinf] = []

        for (index, sinf) in sinfs.enumerated() {
            let id: Int
            let data: Data?
            if let sinfInfo = sinf as? DownloadSinfInfo {
                id = sinfInfo.id
                data = Data(base64Encoded: sinfInfo.sinf)
            } else if let sinfDict = sinf as? [String: Any],
                      let sinfString = sinfDict["sinf"] as? String {
                id = sinfDict["id"] as? Int ?? index
                data = Data(base64Encoded: sinfString)
            } else if let raw = sinf as? Data {
                id = index
                data = raw
            } else {
                continue
            }
            guard let data, !data.isEmpty else { continue }
            ranked.append(RankedSinf(
                data: data,
                id: id,
                universal: Self.sinfLooksUniversal(data, id: id)
            ))
        }

        // Personalized first, then non-zero ids, keep original order as tiebreaker.
        ranked.sort { lhs, rhs in
            if lhs.universal != rhs.universal { return !lhs.universal && rhs.universal }
            if (lhs.id == 0) != (rhs.id == 0) { return lhs.id != 0 && rhs.id == 0 }
            return false
        }

        let result = ranked.map(\.data)
        guard !result.isEmpty else {
            throw NSError(
                domain: "IPAProcessing",
                code: 13,
                userInfo: [NSLocalizedDescriptionKey:
                    "Store download is missing SINF licensing data for \(appName) — refusing to synthesize a placeholder"]
            )
        }
        return result
    }

    /// Universal / placeholder SINFs commonly use id 0 or embed an all-zero UUID.
    nonisolated private static func sinfLooksUniversal(_ data: Data, id: Int) -> Bool {
        if id == 0 { return true }
        let zeroUUID = Data(repeating: 0, count: 16)
        if data.range(of: zeroUUID) != nil { return true }
        if let ascii = String(data: data, encoding: .ascii),
           ascii.contains("00000000-0000-0000-0000-000000000000") {
            return true
        }
        return false
    }

    nonisolated private func generateiTunesMetadataPlist(
        appName: String,
        entries: [FastZipArchive.CentralDirectoryEntry],
        ipaData: Data
    ) -> Data {
        var bundleId = "com.unknown.app"
        var displayName = appName
        var version = "1.0"

        let infoPlistPath = "Payload/\(appName).app/Info.plist"

        for entry in entries {
            if entry.filename == infoPlistPath {
                do {
                    let plistData = try FastZipArchive.extractSingleEntry(
                        from: ipaData,
                        entry: entry
                    )
                    if let plist = try PropertyListSerialization.propertyList(
                        from: plistData,
                        options: [],
                        format: nil
                    ) as? [String: Any] {
                        bundleId = plist["CFBundleIdentifier"] as? String ?? bundleId
                        displayName = plist["CFBundleDisplayName"] as? String ??
                                     plist["CFBundleName"] as? String ?? displayName
                        version = plist["CFBundleVersion"] as? String ?? version
                    }
                } catch {
                }
                break
            }
        }

        let metadataDict: [String: Any] = [
            "appleId": bundleId,
            "artistId": 0,
            "artistName": "Unknown Developer",
            "bundleId": bundleId,
            "bundleVersion": version,
            "copyright": "Copyright",
            "drmVersionNumber": 0,
            "fileExtension": "ipa",
            "fileName": "\(appName).app",
            "genre": "Productivity",
            "genreId": 6007,
            "itemId": 0,
            "itemName": displayName,
            "kind": "software",
            "playlistName": "iOS Apps",
            "price": 0.0,
            "priceDisplay": "Free",
            "rating": "4+",
            "releaseDate": "2025-01-01T00:00:00Z",
            "s": 143441,
            "softwareIcon57x57URL": "",
            "softwareIconNeedsShine": false,
            "softwareSupportedDeviceIds": [1, 2],
            "softwareVersionBundleId": bundleId,
            "softwareVersionExternalIdentifier": 0,
            "softwareVersionExternalIdentifiers": [],
            "subgenres": [],
            "vendorId": 0,
            "versionRestrictions": 0
        ]

        if let plistData = try? PropertyListSerialization.data(
            fromPropertyList: metadataDict,
            format: .xml,
            options: 0
        ) {
            return plistData
        }

        return Data()
    }

}

class AppStoreDownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = AppStoreDownloadManager()
    static let useSelfWrittenDownload = true
    private var downloadTasks: [String: URLSessionDownloadTask] = [:]
    private var directDownloadTasks: [String: URLSessionDataTask] = [:]
    private var directDownloadData: [String: Data] = [:]
    private var directDownloadExpectedSize: [String: Int64] = [:]
    private var directDownloadFileHandles: [String: FileHandle] = [:]
    private var directDownloadTempFiles: [String: URL] = [:]
    private var directDownloadBytesWritten: [String: Int64] = [:]
    private var directDownloadResponseErrors: [String: NSError] = [:]
    private var progressHandlers: [String: @Sendable (DownloadProgress) -> Void] = [:]
    private var completionHandlers: [String: @Sendable (Result<DownloadResult, DownloadError>) -> Void] = [:]
    private var downloadStartTimes: [String: Date] = [:]
    private var lastProgressUpdate: [String: (bytes: Int64, time: Date)] = [:]
    private var lastUIUpdate: [String: Date] = [:]
    private var smoothedSpeed: [String: Double] = [:]
    private var downloadDestinations: [String: URL] = [:]
    private var downloadStoreItems: [String: DownloadStoreItem] = [:]
    private var downloadDeviceFamilies: [String: DeviceFamily] = [:]
    /// Context for CDN 403 → re-license → fresh bag retries.
    private var downloadLicenseContexts: [String: (appIdentifier: String, account: Account, appVersion: String?, maxConnections: Int)] = [:]
    private var licenseRetriedDownloads: Set<String> = []
    private var startingDownloads: Set<String> = []
    private var segmentedDownloadIds: Set<String> = []
    private var suspendedTaskIds: Set<String> = []
    private lazy var delegateQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.app.download.delegate"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private lazy var urlSession: URLSession = {
        let config = URLSessionConfiguration.background(
            withIdentifier: "com.app.appstoredownload.session"
        )
        config.connectionProxyDictionary = [
            "HTTPEnable": 0,
            "HTTPSEnable": 0,
            "SOCKSEnable": 0,
            "HTTPProxy": "",
            "HTTPSProxy": "",
            "SOCKSProxy": ""
        ]
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.shouldUseExtendedBackgroundIdleMode = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 7200
        config.allowsCellularAccess = true
        config.waitsForConnectivity = true
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.tlsMaximumSupportedProtocolVersion = .TLSv13
        config.networkServiceType = .responsiveData
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()
    private lazy var foregroundSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.connectionProxyDictionary = [
            "HTTPEnable": 0,
            "HTTPSEnable": 0,
            "SOCKSEnable": 0,
            "HTTPProxy": "",
            "HTTPSProxy": "",
            "SOCKSProxy": ""
        ]
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 7200
        config.allowsCellularAccess = true
        config.waitsForConnectivity = true
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.tlsMaximumSupportedProtocolVersion = .TLSv13
        config.networkServiceType = .responsiveData
        config.httpMaximumConnectionsPerHost = max(
            config.httpMaximumConnectionsPerHost,
            DownloadConnectionSettings.fastPath
        )
        return URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }()
    private var activeSessionType: [String: String] = [:]
    private var resumeDataStore: [String: Data] = [:]
    private var isRetryingDownload: Set<String> = []
    private var completedDownloads: Set<String> = []
    private var autoRetriedDownloads: Set<String> = []
    private var persistedContexts: [String: DownloadContext] = [:]
    private let stateLock = NSLock()

    private func locked<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    private struct WriteCapture: Sendable {
        let id: String
        let handler: @Sendable (DownloadProgress) -> Void
        let last: (bytes: Int64, time: Date)?
    }

    private struct CompleteCapture: Sendable {
        let id: String
        let destination: URL
        let storeItem: DownloadStoreItem
    }

    private struct DownloadContext: Codable {
        let downloadId: String
        let destinationPath: String
        let storeItem: DownloadStoreItem
        let bytesDownloaded: Int64
        let totalBytes: Int64
        let resumeDataPath: String?
        /// Persisted so background restore can re-run platform validation / Mac unwrap.
        /// Optional for backward compatibility with contexts written before device families.
        let deviceFamilyRaw: String?

        init(
            downloadId: String,
            destinationPath: String,
            storeItem: DownloadStoreItem,
            bytesDownloaded: Int64,
            totalBytes: Int64,
            resumeDataPath: String?,
            deviceFamilyRaw: String?
        ) {
            self.downloadId = downloadId
            self.destinationPath = destinationPath
            self.storeItem = storeItem
            self.bytesDownloaded = bytesDownloaded
            self.totalBytes = totalBytes
            self.resumeDataPath = resumeDataPath
            self.deviceFamilyRaw = deviceFamilyRaw
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            downloadId = try container.decode(String.self, forKey: .downloadId)
            destinationPath = try container.decode(String.self, forKey: .destinationPath)
            storeItem = try container.decode(DownloadStoreItem.self, forKey: .storeItem)
            bytesDownloaded = try container.decode(Int64.self, forKey: .bytesDownloaded)
            totalBytes = try container.decode(Int64.self, forKey: .totalBytes)
            resumeDataPath = try container.decodeIfPresent(String.self, forKey: .resumeDataPath)
            deviceFamilyRaw = try container.decodeIfPresent(String.self, forKey: .deviceFamilyRaw)
        }
    }

    private override init() {
        super.init()
        loadPersistedContexts()
        migrateResumeDataIfNeeded()
    }

    private func migrateResumeDataIfNeeded() {
        let key = "ResumeDataSchemaVersion"
        let current = 2
        if UserDefaults.standard.integer(forKey: key) >= current { return }

        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ResumeData", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
        }
        resumeDataStore.removeAll()
        UserDefaults.standard.set(current, forKey: key)
    }

    private func loadPersistedContexts() {
        guard let data = UserDefaults.standard.data(forKey: "DownloadContexts") else { return }
        do {
            persistedContexts = try JSONDecoder().decode([String: DownloadContext].self, from: data)
            // Warm device-family map so mid-flight resume / completion after relaunch
            // still validates TV/Watch/Vision and unwraps Mac packages.
            for (downloadId, context) in persistedContexts {
                restoreDeviceFamily(from: context, downloadId: downloadId)
            }
        } catch {
        }
    }

    private func savePersistedContexts() {
        do {
            let data = try JSONEncoder().encode(persistedContexts)
            UserDefaults.standard.set(data, forKey: "DownloadContexts")
        } catch {
        }
    }

    private func persistContext(for downloadId: String, bytesDownloaded: Int64 = 0, totalBytes: Int64 = 0) {
        guard let destination = downloadDestinations[downloadId],
              let storeItem = downloadStoreItems[downloadId] else { return }

        var resumeDataPath: String? = nil
        if let resumeData = resumeDataStore[downloadId] {
            resumeDataPath = saveResumeData(resumeData, for: downloadId)
        }

        let familyRaw = downloadDeviceFamilies[downloadId]?.persistenceToken
            ?? (destination.pathExtension.lowercased() == "pkg" ? DeviceFamily.mac.persistenceToken : nil)
        let context = DownloadContext(
            downloadId: downloadId,
            destinationPath: destination.path,
            storeItem: storeItem,
            bytesDownloaded: bytesDownloaded,
            totalBytes: totalBytes,
            resumeDataPath: resumeDataPath,
            deviceFamilyRaw: familyRaw
        )
        persistedContexts[downloadId] = context
        savePersistedContexts()
    }

    private func restoreDeviceFamily(from context: DownloadContext, downloadId: String) {
        if let family = DeviceFamily.decode(context.deviceFamilyRaw) {
            downloadDeviceFamilies[downloadId] = family
            return
        }
        // Legacy contexts: infer Mac from destination extension; otherwise leave unset
        // so completion fails closed for pinned families instead of defaulting to phone.
        if URL(fileURLWithPath: context.destinationPath).pathExtension.lowercased() == "pkg" {
            downloadDeviceFamilies[downloadId] = .mac
        }
    }

    /// Prefer persisted family; never silently treat a pinned-family package as phone.
    private func resolvedDeviceFamily(for downloadId: String, destinationURL: URL) -> DeviceFamily {
        if let family = downloadDeviceFamilies[downloadId] {
            return family
        }
        if destinationURL.pathExtension.lowercased() == "pkg" {
            return .mac
        }
        return .phone
    }

    private func resumeDataPath(for downloadId: String) -> URL {
        let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let resumeDir = documentsDir.appendingPathComponent("ResumeData", isDirectory: true)
        try? FileManager.default.createDirectory(at: resumeDir, withIntermediateDirectories: true)
        return resumeDir.appendingPathComponent("\(downloadId).resume")
    }

    private func saveResumeData(_ data: Data, for downloadId: String) -> String {
        let path = resumeDataPath(for: downloadId)
        do {
            try data.write(to: path)
            return path.path
        } catch {
            return path.path
        }
    }

    private func loadResumeData(for downloadId: String) -> Data? {
        let path = resumeDataPath(for: downloadId)
        guard let data = try? Data(contentsOf: path) else {
            return nil
        }
        return data
    }

    private func deleteResumeData(for downloadId: String) {
        let path = resumeDataPath(for: downloadId)
        try? FileManager.default.removeItem(at: path)
    }

    private func verifyDownloadedFile(downloadId: String, fileURL: URL, expectedMD5: String) -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return false
        }

        return verifyFileIntegrity(fileURL: fileURL, expectedMD5: expectedMD5)
    }

    private func removePersistedContext(for downloadId: String) {
        persistedContexts.removeValue(forKey: downloadId)
        deleteResumeData(for: downloadId)
        savePersistedContexts()
    }

    func restoreBackgroundTasks(
        progressHandler: @escaping @Sendable (String, DownloadProgress) -> Void,
        completion: @escaping @Sendable (String, Result<DownloadResult, DownloadError>) -> Void
    ) {
        Task { @MainActor in
            let bgTasks = await urlSession.allTasks
            var restoredCount = 0

            for task in bgTasks {
                guard let downloadTask = task as? URLSessionDownloadTask,
                      let downloadId = downloadTask.taskDescription,
                      !downloadId.isEmpty else { continue }

                guard let context = persistedContexts[downloadId] else {
                    continue
                }

                locked {
                    downloadTasks[downloadId] = downloadTask
                    downloadDestinations[downloadId] = URL(fileURLWithPath: context.destinationPath)
                    downloadStoreItems[downloadId] = context.storeItem
                    downloadStartTimes[downloadId] = Date()
                    restoreDeviceFamily(from: context, downloadId: downloadId)

                    progressHandlers[downloadId] = { progress in
                        progressHandler(downloadId, progress)
                    }
                    completionHandlers[downloadId] = { result in
                        completion(downloadId, result)
                    }
                }

                restoredCount += 1
            }

            let fgTasks = await foregroundSession.allTasks
            for task in fgTasks {
                guard let dataTask = task as? URLSessionDataTask,
                      let downloadId = dataTask.taskDescription,
                      !downloadId.isEmpty else { continue }

                guard directDownloadTasks[downloadId] == nil else {
                    continue
                }

                guard let context = persistedContexts[downloadId] else {
                    continue
                }

                locked {
                    directDownloadTasks[downloadId] = dataTask
                    downloadDestinations[downloadId] = URL(fileURLWithPath: context.destinationPath)
                    downloadStoreItems[downloadId] = context.storeItem
                    downloadStartTimes[downloadId] = Date()
                    restoreDeviceFamily(from: context, downloadId: downloadId)

                    progressHandlers[downloadId] = { progress in
                        progressHandler(downloadId, progress)
                    }
                    completionHandlers[downloadId] = { result in
                        completion(downloadId, result)
                    }
                }

                restoredCount += 1
            }

            if restoredCount > 0 {

            }
        }
    }

    @MainActor
    func downloadApp(
        appIdentifier: String,
        account: Account,
        destinationURL: URL,
        appVersion: String? = nil,
        downloadId: String? = nil,
        prefetchedSongList: [[String: Any]]? = nil,
        maxConnections: Int = DownloadConnectionSettings.defaultValue,
        deviceFamily: DeviceFamily = .phone,
        progressHandler: @escaping @Sendable (DownloadProgress) -> Void,
        completion: @escaping @Sendable (Result<DownloadResult, DownloadError>) -> Void
    ) {
        let downloadId = downloadId ?? UUID().uuidString

        if hasActiveDownload(for: downloadId) || startingDownloads.contains(downloadId) {

            attachHandlers(for: downloadId, progressHandler: progressHandler, completion: completion)
            return
        }

        completedDownloads.remove(downloadId)
        isRetryingDownload.remove(downloadId)
        licenseRetriedDownloads.remove(downloadId)
        startingDownloads.insert(downloadId)
        downloadDeviceFamilies[downloadId] = deviceFamily
        downloadLicenseContexts[downloadId] = (
            appIdentifier: appIdentifier,
            account: account,
            appVersion: appVersion,
            maxConnections: maxConnections
        )

        Task { @MainActor in
            defer {
                startingDownloads.remove(downloadId)
            }
            do {

                // Prefer the live selected account (may have been silently reauthed).
                let liveAccount = await MainActor.run { AppStore.this.selectedAccount } ?? account

                let plistResponse: [String: Any]
                if let prefetchedSongList, !prefetchedSongList.isEmpty {
                    plistResponse = ["songList": prefetchedSongList]
                } else {
                    plistResponse = try await StoreRequest.shared.downloadRawPlist(
                        appIdentifier: appIdentifier,
                        account: liveAccount,
                        appVersion: appVersion,
                        deviceFamily: deviceFamily
                    )
                }

                var downloadStoreItem: DownloadStoreItem?
                var firstSongMetadata: [String: Any]?

                if let songList = plistResponse["songList"] as? [[String: Any]], !songList.isEmpty {
                    let firstSongItem = songList[0]
                    firstSongMetadata = firstSongItem["metadata"] as? [String: Any]
                    downloadStoreItem = convertToDownloadStoreItem(from: firstSongItem)
                } else {

                    let failureType = plistResponse["failureType"] as? String ?? ""
                    let customerMessage = plistResponse["customerMessage"] as? String ?? ""
                    if !failureType.isEmpty {
                        let dm = self.mapStoreError(failureType, customerMessage: customerMessage.isEmpty ? nil : customerMessage)
                        DispatchQueue.main.async {
                            completion(.failure(dm))
                        }
                        return
                    }

                    let error: DownloadError = .licenseError("dl_err_not_purchased".localized)
                    DispatchQueue.main.async {
                        completion(.failure(error))
                    }
                    return
                }

                guard let storeItem = downloadStoreItem else {
                    let error: DownloadError = .unknownError("dl_err_create_item".localized)
                    DispatchQueue.main.async {
                        completion(.failure(error))
                    }
                    return
                }

                let family = self.downloadDeviceFamilies[downloadId] ?? .phone
                if let reason = StoreAssetPlatformGate.rejectionReason(
                    family: family,
                    metadata: firstSongMetadata,
                    hasDPInfo: storeItem.dpInfo != nil
                ) {
                    self.downloadDeviceFamilies.removeValue(forKey: downloadId)
                    DispatchQueue.main.async {
                        completion(.failure(.fileSystemError(reason)))
                    }
                    return
                }

                await startFileDownload(
                    downloadId: downloadId,
                    storeItem: storeItem,
                    destinationURL: destinationURL,
                    maxConnections: maxConnections,
                    progressHandler: progressHandler,
                    completion: completion
                )
            } catch StoreError.codeRequired {
                DispatchQueue.main.async {
                    completion(.failure(.authenticationError("dl_err_itunes_session_2fa".localized)))
                }
            } catch let storeError as StoreError {
                let mapped: DownloadError
                switch storeError {
                case .authenticationFailed, .authenticationFailedWithDetails,
                     .invalidCredentials, .invalidCredentialsWithDetails:
                    mapped = .authenticationError(
                        storeError.errorDescription ?? "store_err_auth_failed".localized
                    )
                default:
                    mapped = .networkError(storeError)
                }
                DispatchQueue.main.async {
                    completion(.failure(mapped))
                }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(.networkError(error)))
                }
            }
        }
    }

    private func convertToDownloadStoreItem(from storeItem: Any) -> DownloadStoreItem {

        if let dict = storeItem as? [String: Any] {

            let url = dict["URL"] as? String ?? ""
            let md5 = dict["md5"] as? String ?? ""

            var bundleId = "unknown"
            var bundleDisplayName = "Unknown App"
            var bundleShortVersionString = "1.0"
            var softwareVersionExternalIdentifier = "0"
            var softwareVersionExternalIdentifiers: [Int] = []

            if let metadata = dict["metadata"] as? [String: Any] {
                bundleId = metadata["softwareVersionBundleId"] as? String ?? "unknown"
                bundleDisplayName = metadata["bundleDisplayName"] as? String ?? "Unknown App"
                bundleShortVersionString = metadata["bundleShortVersionString"] as? String ?? "1.0"
                switch metadata["softwareVersionExternalIdentifier"] {
                case let n as Int:
                    softwareVersionExternalIdentifier = String(n)
                case let n as Int64:
                    softwareVersionExternalIdentifier = String(n)
                case let n as NSNumber:
                    softwareVersionExternalIdentifier = n.stringValue
                case let s as String where !s.isEmpty:
                    softwareVersionExternalIdentifier = s
                default:
                    break
                }
                softwareVersionExternalIdentifiers = metadata["softwareVersionExternalIdentifiers"] as? [Int] ?? []

            }

            var sinfs: [DownloadSinfInfo] = []
            var seenDPInfo: Data?
            var dpInfoConflict = false
            if let sinfsArray = dict["sinfs"] as? [[String: Any]] {

                for (index, sinfDict) in sinfsArray.enumerated() {

                    let sinfId = sinfDict["id"] as? Int ?? index

                    if let sinfData = sinfDict["sinf"] {

                        var finalSinfData: String = ""

                        if let stringData = sinfData as? String {
                            finalSinfData = stringData

                        } else if let dataData = sinfData as? Data {
                            finalSinfData = dataData.base64EncodedString()

                        } else {

                            finalSinfData = "\(sinfData)"

                        }

                        if !finalSinfData.isEmpty && finalSinfData.count > 10 {
                            let sinfInfo = DownloadSinfInfo(
                                id: sinfId,
                                sinf: finalSinfData
                            )
                            sinfs.append(sinfInfo)
                        } else {
                        }
                    } else {
                    }

                    // Mac StoreAgent unwrap needs the 88-byte dpInfo from the same sinf entry.
                    // Conflicting blobs across sinfs → refuse rather than unwrap with the wrong key.
                    if let decoded = Self.decodeDPInfo(sinfDict["dpInfo"]) {
                        if let seen = seenDPInfo, seen != decoded {
                            dpInfoConflict = true
                        } else {
                            seenDPInfo = decoded
                        }
                    }
                }
            } else {
            }
            if let decoded = Self.decodeDPInfo(dict["dpInfo"]) {
                if let seen = seenDPInfo, seen != decoded {
                    dpInfoConflict = true
                } else {
                    seenDPInfo = decoded
                }
            }
            let dpInfoBase64: String? = dpInfoConflict ? nil : seenDPInfo?.base64EncodedString()

            guard !url.isEmpty && !md5.isEmpty else {
                return createDefaultDownloadStoreItem()
            }

            let downloadMetadata = DownloadAppMetadata(
                bundleId: bundleId,
                bundleDisplayName: bundleDisplayName,
                bundleShortVersionString: bundleShortVersionString,
                softwareVersionExternalIdentifier: softwareVersionExternalIdentifier,
                softwareVersionExternalIdentifiers: softwareVersionExternalIdentifiers
            )

            return DownloadStoreItem(
                url: url,
                md5: md5,
                sinfs: sinfs,
                metadata: downloadMetadata,
                dpInfoBase64: dpInfoBase64
            )
        } else {
            return createDefaultDownloadStoreItem()
        }
    }

    private static func decodeDPInfo(_ raw: Any?) -> Data? {
        MacPackageDecryptor.decodeDPInfo(raw)
    }

    /// Decrypt Mac App Store CDN payload with the hand-rolled StoreAgent unwrap.
    /// Nonisolated so large `.pkg` unwrap can run off the main actor.
    nonisolated private static func unwrapMacPackageIfNeeded(
        at encryptedURL: URL,
        storeItem: DownloadStoreItem
    ) throws -> URL {
        do {
            return try MacPackageDecryptor.unwrap(source: encryptedURL, storeItem: storeItem)
        } catch {
            throw NSError(
                domain: "DownloadManager",
                code: -40,
                userInfo: [NSLocalizedDescriptionKey: error.localizedDescription]
            )
        }
    }

    private func completeMacUnwrap(
        downloadId: String,
        destinationURL: URL,
        storeItem: DownloadStoreItem,
        result: DownloadResult
    ) {
        Task.detached(priority: .userInitiated) {
            do {
                // Bind unwrap hardware to the same GUID DownloadDispatch just used.
                let downloadGUID = GUIDCache.shared.get()
                guard MachineIdentityProvider.isValidGUID(downloadGUID) else {
                    throw MacPackageDecryptor.Failure.invalidHardware("DownloadDispatch GUID unavailable")
                }
                MacPackageDecryptor.writeBoundGUID(downloadGUID, for: destinationURL)

                let finalURL = try Self.unwrapMacPackageIfNeeded(
                    at: destinationURL,
                    storeItem: storeItem
                )
                // Re-affirm binding on the committed path (may differ if source was misnamed .ipa).
                MacPackageDecryptor.writeBoundGUID(downloadGUID, for: finalURL)

                let size = (try? FileManager.default.attributesOfItem(atPath: finalURL.path)[.size] as? Int64)
                    ?? result.fileSize
                // Never report success for a missing/tiny output — treat as unwrap failure.
                guard size > 64 else {
                    throw MacPackageDecryptor.Failure.incompleteOutput("committed package is \(size) bytes")
                }
                let unwrapped = DownloadResult(
                    downloadId: result.downloadId,
                    fileURL: finalURL,
                    fileSize: size,
                    metadata: result.metadata,
                    sinfs: result.sinfs,
                    expectedMD5: result.expectedMD5
                )
                await MainActor.run {
                    self.downloadDeviceFamilies.removeValue(forKey: downloadId)
                    self.safeComplete(downloadId: downloadId, result: .success(unwrapped))
                }
            } catch {
                // Best-effort: scrub staging leftovers next to the encrypted source.
                let parent = destinationURL.deletingLastPathComponent()
                if let files = try? FileManager.default.contentsOfDirectory(
                    at: parent,
                    includingPropertiesForKeys: nil
                ) {
                    for file in files where file.lastPathComponent.contains(".unwrapping-") {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
                await MainActor.run {
                    self.downloadDeviceFamilies.removeValue(forKey: downloadId)
                    self.safeComplete(
                        downloadId: downloadId,
                        result: .failure(.fileSystemError(
                            "Mac package decrypt failed: \(error.localizedDescription)"
                        ))
                    )
                }
            }
        }
    }

    /// ipatool-style gate: reject when the IPA doesn't declare the requested platform.
    private func finishIPADownload(
        downloadId: String,
        family: DeviceFamily,
        result: DownloadResult,
        packageURL: URL
    ) {
        downloadDeviceFamilies.removeValue(forKey: downloadId)
        if let expected = family.expectedSupportedPlatform,
           family.requiresPlatformVersionPin {
            // TV / Watch / Vision: never fail-open when the archive can't be inspected.
            switch Self.validatePackagePlatform(at: packageURL, expected: expected) {
            case .valid:
                break
            case .mismatch(let message), .impossible(let message):
                safeComplete(
                    downloadId: downloadId,
                    result: .failure(.fileSystemError(message))
                )
                return
            }
        }
        safeComplete(downloadId: downloadId, result: .success(result))
    }

    /// Validate `CFBundleSupportedPlatforms` / `DTPlatformName` against the requested family.
    /// Distinguishes valid / mismatch / impossible so callers never treat "couldn't read" as success.
    private static func validatePackagePlatform(
        at ipaURL: URL,
        expected: String
    ) -> PackagePlatformValidation.Outcome {
        guard let data = try? Data(contentsOf: ipaURL, options: [.mappedIfSafe]),
              let eocd = FastZipArchive.findEndOfCentralDirectory(in: data),
              let entries = try? FastZipArchive.readCentralDirectory(from: data, eocd: eocd) else {
            return .impossible("Could not read package archive to verify \(expected) support")
        }

        let filenames = entries.map(\.filename)
        let candidatePaths = PackagePlatformValidation.infoPlistCandidatePaths(
            filenames: filenames,
            expected: expected
        )
        var platformsByPath: [String: [String]] = [:]
        for entry in entries where candidatePaths.contains(entry.filename) {
            guard let infoData = try? FastZipArchive.extractSingleEntry(from: data, entry: entry),
                  let plist = try? PropertyListSerialization.propertyList(
                    from: infoData,
                    options: [],
                    format: nil
                  ) as? [String: Any] else {
                continue
            }
            var platforms: [String] = []
            if let supported = plist["CFBundleSupportedPlatforms"] as? [String] {
                platforms.append(contentsOf: supported)
            }
            if let dt = plist["DTPlatformName"] as? String, !dt.isEmpty {
                platforms.append(dt)
            }
            platformsByPath[entry.filename] = platforms
        }
        return PackagePlatformValidation.evaluate(
            platformsByPath: platformsByPath,
            candidatePaths: candidatePaths,
            expected: expected
        )
    }

    private func createDefaultDownloadStoreItem() -> DownloadStoreItem {
        return DownloadStoreItem(
            url: "",
            md5: "",
            sinfs: [],
            metadata: DownloadAppMetadata(
                bundleId: "unknown",
                bundleDisplayName: "Unknown App",
                bundleShortVersionString: "1.0",
                softwareVersionExternalIdentifier: "0",
                softwareVersionExternalIdentifiers: []
            ),
            dpInfoBase64: nil
        )
    }

    @MainActor
    private func startFileDownload(
        downloadId: String,
        storeItem: DownloadStoreItem,
        destinationURL: URL,
        maxConnections: Int,
        progressHandler: @escaping @Sendable (DownloadProgress) -> Void,
        completion: @escaping @Sendable (Result<DownloadResult, DownloadError>) -> Void
    ) async {
        guard let downloadURL = URL(string: storeItem.url) else {
            DispatchQueue.main.async {
                completion(.failure(.unknownError("dl_err_invalid_url_detail".localized(storeItem.url))))
            }
            return
        }

        let useDirectDownload = Self.useSelfWrittenDownload
            || EnvironmentDetector.shared.isTrollStore
            || EnvironmentDetector.shared.isJailbroken

        if useDirectDownload {
            activeSessionType[downloadId] = "direct"
            await startDirectDownload(
                downloadId: downloadId,
                storeItem: storeItem,
                destinationURL: destinationURL,
                maxConnections: maxConnections,
                progressHandler: progressHandler,
                completion: completion
            )
            return
        }

        locked {
            activeSessionType[downloadId] = "background"

            let session = urlSession

            var request = URLRequest(url: downloadURL)

            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            request.setValue("*/*", forHTTPHeaderField: "Accept")

            let downloadTask: URLSessionDownloadTask

            if let resumeData = resumeDataStore[downloadId] {
                downloadTask = session.downloadTask(withResumeData: resumeData)
                resumeDataStore.removeValue(forKey: downloadId)
            } else if let savedResumeData = loadResumeData(for: downloadId) {
                downloadTask = session.downloadTask(withResumeData: savedResumeData)
            } else {
                downloadTask = session.downloadTask(with: request)
            }

            downloadTask.taskDescription = downloadId

            downloadStartTimes[downloadId] = Date()
            downloadTasks[downloadId] = downloadTask
            progressHandlers[downloadId] = progressHandler

            downloadDestinations[downloadId] = destinationURL
            downloadStoreItems[downloadId] = storeItem
            completionHandlers[downloadId] = completion

            persistContext(for: downloadId)

            downloadTask.resume()
        }
    }

    @MainActor
    private func startDirectDownload(
        downloadId: String,
        storeItem: DownloadStoreItem,
        destinationURL: URL,
        maxConnections: Int,
        progressHandler: @escaping @Sendable (DownloadProgress) -> Void,
        completion: @escaping @Sendable (Result<DownloadResult, DownloadError>) -> Void
    ) async {
        guard let downloadURL = URL(string: storeItem.url) else {
            completion(.failure(.unknownError("dl_err_invalid_url".localized)))
            return
        }

        let shouldStart: Bool = locked {
            if directDownloadTasks[downloadId] != nil || segmentedDownloadIds.contains(downloadId) {
                progressHandlers[downloadId] = progressHandler
                completionHandlers[downloadId] = completion
                return false
            }
            downloadDestinations[downloadId] = destinationURL
            downloadStoreItems[downloadId] = storeItem
            completionHandlers[downloadId] = completion
            progressHandlers[downloadId] = progressHandler
            downloadStartTimes[downloadId] = Date()
            segmentedDownloadIds.insert(downloadId)
            return true
        }
        guard shouldStart else { return }
        persistContext(for: downloadId)

        let existingTasks = await foregroundSession.allTasks
        if let existingTask = existingTasks.first(where: { $0.taskDescription == downloadId }) as? URLSessionDataTask {

            locked {
                directDownloadTasks[downloadId] = existingTask
            }
            return
        }

        let tempDir = NSTemporaryDirectory()
        let tempFileURL = URL(fileURLWithPath: tempDir).appendingPathComponent("\(downloadId).tmp")
        locked { directDownloadTempFiles[downloadId] = tempFileURL }

        await SegmentedIPADownloader.shared.start(
            downloadId: downloadId,
            url: downloadURL,
            tempFileURL: tempFileURL,
            maxConnections: maxConnections,
            onProgress: { [weak self] bytesDownloaded, totalBytes, activeConnections in
                self?.handleSegmentedProgress(
                    downloadId: downloadId,
                    bytesDownloaded: bytesDownloaded,
                    totalBytes: totalBytes,
                    activeConnections: activeConnections
                )
            },
            onFinish: { [weak self] result in
                self?.handleSegmentedCompletion(downloadId: downloadId, result: result)
            }
        )
    }

    private func handleSegmentedProgress(downloadId: String, bytesDownloaded: Int64, totalBytes: Int64, activeConnections: Int) {
        let captured = buildProgressUpdate(
            downloadId: downloadId,
            bytesDownloaded: bytesDownloaded,
            totalBytes: totalBytes,
            activeConnections: activeConnections
        )
        guard let captured, captured.shouldUpdate else { return }
        DispatchQueue.main.async {
            captured.handler(captured.progress)
        }
    }

    private func handleSegmentedCompletion(downloadId: String, result: Result<(tempFileURL: URL, totalBytes: Int64), DownloadError>) {
        _ = locked { segmentedDownloadIds.remove(downloadId) }
        switch result {
        case .success(let payload):
            finalizeDownloadedFile(
                downloadId: downloadId,
                tempFileURL: payload.tempFileURL,
                downloadedFileSize: payload.totalBytes,
                expectedSize: payload.totalBytes
            )
        case .failure(let error):
            safeComplete(downloadId: downloadId, result: .failure(error))
        }
    }

    @MainActor
    private func retryWithForegroundDownload(
        downloadId: String,
        storeItem: DownloadStoreItem,
        destinationURL: URL
    ) {

        let tempDir = NSTemporaryDirectory()
        let tempFileURL = URL(fileURLWithPath: tempDir).appendingPathComponent("\(downloadId).tmp")

        locked {
            downloadDestinations[downloadId] = destinationURL
            downloadStoreItems[downloadId] = storeItem
            downloadStartTimes[downloadId] = Date()
            directDownloadBytesWritten[downloadId] = 0
            activeSessionType[downloadId] = "foreground_retry"
            directDownloadTempFiles[downloadId] = tempFileURL
        }

        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: tempFileURL.path) {
            try? fileManager.removeItem(at: tempFileURL)
        }
        fileManager.createFile(atPath: tempFileURL.path, contents: nil)

        if let fileHandle = try? FileHandle(forWritingTo: tempFileURL) {
            locked { directDownloadFileHandles[downloadId] = fileHandle }
        }

        guard let downloadURL = URL(string: storeItem.url) else {
            safeComplete(downloadId: downloadId, result: .failure(.unknownError("dl_err_invalid_url".localized)))
            return
        }

        var request = URLRequest(url: downloadURL)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("*/*", forHTTPHeaderField: "Accept")

        let dataTask = foregroundSession.dataTask(with: request)
        dataTask.taskDescription = downloadId
        locked { directDownloadTasks[downloadId] = dataTask }

        dataTask.resume()
    }

    private func verifyFileIntegrity(fileURL: URL, expectedMD5: String) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return false
        }
        defer { try? handle.close() }

        var hasher = Insecure.MD5()
        while true {
            guard let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty else {
                break
            }
            hasher.update(data: chunk)
        }

        let calculatedMD5 = hasher.finalize().map { String(format: "%02hhx", $0) }.joined()
        return calculatedMD5.lowercased() == expectedMD5.lowercased()
    }

    func pauseDownload(downloadId: String) {
        let tasks: [URLSessionTask] = locked {
            var tasks: [URLSessionTask] = []
            if let task = downloadTasks[downloadId] { tasks.append(task) }
            if let task = directDownloadTasks[downloadId] { tasks.append(task) }
            if !tasks.isEmpty {
                suspendedTaskIds.insert(downloadId)
            }
            return tasks
        }
        tasks.forEach { $0.suspend() }
        if locked({ segmentedDownloadIds.contains(downloadId) }) {
            SegmentedIPADownloader.shared.pause(downloadId: downloadId)
        }
    }

    func resumeDownload(downloadId: String) {
        let tasks: [URLSessionTask] = locked {
            var tasks: [URLSessionTask] = []
            if suspendedTaskIds.remove(downloadId) != nil {
                if let task = downloadTasks[downloadId] { tasks.append(task) }
                if let task = directDownloadTasks[downloadId] { tasks.append(task) }
            }
            return tasks
        }
        tasks.forEach { $0.resume() }
        if locked({ segmentedDownloadIds.contains(downloadId) }) {
            SegmentedIPADownloader.shared.resume(downloadId: downloadId)
        }
    }

    func hasSuspendedTasks(for downloadId: String) -> Bool {
        let directSuspended = locked { suspendedTaskIds.contains(downloadId) }
        if directSuspended { return true }
        if locked({ segmentedDownloadIds.contains(downloadId) }) {
            return SegmentedIPADownloader.shared.isPaused(downloadId: downloadId)
        }
        return false
    }

    func cancelDownload(downloadId: String) {
        let tasks: [URLSessionTask] = locked {
            var tasks: [URLSessionTask] = []
            if let task = downloadTasks[downloadId] {
                tasks.append(task)
                downloadTasks.removeValue(forKey: downloadId)
            }
            if let task = directDownloadTasks[downloadId] {
                tasks.append(task)
                directDownloadTasks.removeValue(forKey: downloadId)
            }
            return tasks
        }
        tasks.forEach { $0.cancel() }
        if locked({ segmentedDownloadIds.contains(downloadId) }) {
            SegmentedIPADownloader.shared.cancel(downloadId: downloadId)
        }
        _ = locked { startingDownloads.remove(downloadId) }
    }

    func purgeDownloadArtifacts(downloadId: String) {
        _ = locked { segmentedDownloadIds.remove(downloadId) }
        SegmentedIPADownloader.shared.discard(downloadId: downloadId)
        cleanupDownload(downloadId: downloadId)
    }

    var activeDownloadIds: Set<String> {
        get async {
            let tasks = await urlSession.allTasks
            let ids = tasks.compactMap { task -> String? in
                guard let desc = task.taskDescription, !desc.isEmpty else { return nil }
                return desc
            }
            var result = Set(ids)
            let segmentedIds: Set<String> = locked {
                result.formUnion(downloadTasks.keys)
                result.formUnion(directDownloadTasks.keys)
                result.formUnion(segmentedDownloadIds)
                result.subtract(suspendedTaskIds)
                return Set(segmentedDownloadIds)
            }
            let pausedSegmented = segmentedIds.filter { SegmentedIPADownloader.shared.isPaused(downloadId: $0) }
            result.subtract(pausedSegmented)
            return result
        }
    }

    func hasActiveDownload(for downloadId: String) -> Bool {
        locked {
            if startingDownloads.contains(downloadId) {
                return true
            }
            if downloadTasks[downloadId] != nil {
                return true
            }
            if directDownloadTasks[downloadId] != nil {
                return true
            }
            return segmentedDownloadIds.contains(downloadId)
        }
    }

    func hasBackgroundTask(for downloadId: String) async -> Bool {
        let backgroundTasks = await urlSession.allTasks
        let hasBg = backgroundTasks.contains { task in
            task.taskDescription == downloadId
        }
        if hasBg {
            return true
        }
        let directTasks = await foregroundSession.allTasks
        let hasDirect = directTasks.contains { task in
            task.taskDescription == downloadId
        }
        return hasDirect
    }

    func attachHandlers(
        for downloadId: String,
        progressHandler: @escaping @Sendable (DownloadProgress) -> Void,
        completion: @escaping @Sendable (Result<DownloadResult, DownloadError>) -> Void
    ) {
        locked {
            progressHandlers[downloadId] = progressHandler
            completionHandlers[downloadId] = completion
        }
    }

    private func safeComplete(downloadId: String, result: Result<DownloadResult, DownloadError>) {
        let handler: (@Sendable (Result<DownloadResult, DownloadError>) -> Void)? = locked {
            guard !completedDownloads.contains(downloadId) else { return nil }
            completedDownloads.insert(downloadId)
            return completionHandlers[downloadId]
        }
        guard let handler else { return }

        DispatchQueue.main.async { [weak self] in
            handler(result)
            self?.cleanupDownload(downloadId: downloadId)
        }
    }

    private func cleanupDownload(downloadId: String) {
        locked {
        downloadTasks.removeValue(forKey: downloadId)
        progressHandlers.removeValue(forKey: downloadId)
        completionHandlers.removeValue(forKey: downloadId)
        downloadStartTimes.removeValue(forKey: downloadId)
        lastProgressUpdate.removeValue(forKey: downloadId)
        lastUIUpdate.removeValue(forKey: downloadId)
        smoothedSpeed.removeValue(forKey: downloadId)
        downloadDestinations.removeValue(forKey: downloadId)
        downloadStoreItems.removeValue(forKey: downloadId)
        directDownloadTasks.removeValue(forKey: downloadId)
        directDownloadData.removeValue(forKey: downloadId)
        directDownloadExpectedSize.removeValue(forKey: downloadId)
        directDownloadBytesWritten.removeValue(forKey: downloadId)
        segmentedDownloadIds.remove(downloadId)
        suspendedTaskIds.remove(downloadId)

        if let fileHandle = directDownloadFileHandles[downloadId] {
            try? fileHandle.close()
        }
        directDownloadFileHandles.removeValue(forKey: downloadId)

        directDownloadTempFiles.removeValue(forKey: downloadId)

        isRetryingDownload.remove(downloadId)
        autoRetriedDownloads.remove(downloadId)
        removePersistedContext(for: downloadId)
        }
    }

    private func generateGUID() -> String {
        return UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).uppercased()
    }

    private func mapStoreError(_ failureType: String, customerMessage: String?) -> DownloadError {
        switch failureType {
        case "INVALID_ITEM":
            return .appNotFound(customerMessage ?? "dl_err_app_not_found_short".localized)
        case "INVALID_LICENSE":
            return .licenseError(customerMessage ?? "dl_err_license_invalid".localized)
        case "INVALID_CREDENTIALS":
            return .authenticationError(customerMessage ?? "dl_err_auth_failed".localized)
        default:
            return .unknownError(customerMessage ?? "dl_err_unknown".localized)
        }
    }
}

extension AppStoreDownloadManager {
    private func downloadId(for task: URLSessionTask) -> String? {
        if let taskDesc = task.taskDescription, !taskDesc.isEmpty {
            return taskDesc
        }
        return downloadTasks.first(where: { $0.value == task })?.key
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {

        guard let downloadId: String = locked({ self.downloadId(for: downloadTask) }) else { return }

        let resolved: (destination: URL, storeItem: DownloadStoreItem)? = locked {
            if downloadDestinations[downloadId] == nil || downloadStoreItems[downloadId] == nil,
               let context = persistedContexts[downloadId] {
                downloadDestinations[downloadId] = URL(fileURLWithPath: context.destinationPath)
                downloadStoreItems[downloadId] = context.storeItem
                restoreDeviceFamily(from: context, downloadId: downloadId)
            }
            guard let destinationURL = downloadDestinations[downloadId],
                  let storeItem = downloadStoreItems[downloadId] else { return nil }
            return (destinationURL, storeItem)
        }

        guard let destinationURL = resolved?.destination,
              let storeItem = resolved?.storeItem else {
            safeComplete(downloadId: downloadId, result: .failure(.fileSystemError("dl_err_local_file_missing".localized)))
            return
        }

        var actualLocation = location
        if !FileManager.default.fileExists(atPath: location.path) {

            let tempDownloadPath = destinationURL.path + ".download"
            if FileManager.default.fileExists(atPath: tempDownloadPath) {
                actualLocation = URL(fileURLWithPath: tempDownloadPath)
            } else if let foundURL = findDownloadedFile(
                downloadId: downloadId,
                location: location,
                destinationURL: destinationURL,
                expectedSize: downloadTask.countOfBytesReceived
            ) {
                actualLocation = foundURL
            } else if let lastResortURL = lastResortFileSearch(
                expectedSize: downloadTask.countOfBytesReceived,
                downloadId: downloadId
            ) {
                actualLocation = lastResortURL
            }
        }

        guard FileManager.default.fileExists(atPath: actualLocation.path) else {
            Task { @MainActor in
                self.isRetryingDownload.insert(downloadId)
                self.retryWithForegroundDownload(
                    downloadId: downloadId,
                    storeItem: storeItem,
                    destinationURL: destinationURL
                )
            }
            return
        }

        do {

            let targetDirectory = destinationURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: targetDirectory.path) {
                try FileManager.default.createDirectory(at: targetDirectory, withIntermediateDirectories: true, attributes: nil)
            }

            if actualLocation.path != destinationURL.path {
                let tempTargetURL = destinationURL.appendingPathExtension("tmp")
                if FileManager.default.fileExists(atPath: tempTargetURL.path) {
                    try FileManager.default.removeItem(at: tempTargetURL)
                }
                try FileManager.default.moveItem(at: actualLocation, to: tempTargetURL)

                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    do {
                        _ = try FileManager.default.replaceItemAt(
                            destinationURL,
                            withItemAt: tempTargetURL,
                            backupItemName: nil,
                            options: []
                        )
                    } catch {
                        try? FileManager.default.removeItem(at: destinationURL)
                        try FileManager.default.moveItem(at: tempTargetURL, to: destinationURL)
                    }
                } else {
                    try FileManager.default.moveItem(at: tempTargetURL, to: destinationURL)
                }
            }

            if !storeItem.md5.isEmpty {
                let isValid = verifyDownloadedFile(
                    downloadId: downloadId,
                    fileURL: destinationURL,
                    expectedMD5: storeItem.md5
                )
                if !isValid {
                    safeComplete(downloadId: downloadId, result: .failure(.fileSystemError("dl_err_md5_mismatch".localized)))
                    return
                }
            }

            let result = DownloadResult(
                downloadId: downloadId,
                fileURL: destinationURL,
                fileSize: downloadTask.countOfBytesReceived,
                metadata: DownloadAppMetadata(
                    bundleId: storeItem.metadata.bundleId,
                    bundleDisplayName: storeItem.metadata.bundleDisplayName,
                    bundleShortVersionString: storeItem.metadata.bundleShortVersionString,
                    softwareVersionExternalIdentifier: storeItem.metadata.softwareVersionExternalIdentifier,
                    softwareVersionExternalIdentifiers: storeItem.metadata.softwareVersionExternalIdentifiers
                ),
                sinfs: storeItem.sinfs,
                expectedMD5: storeItem.md5
            )

            Task { @MainActor in
                let family = self.resolvedDeviceFamily(for: downloadId, destinationURL: destinationURL)

                // Mac Store assets are encrypted `.pkg` — unwrap off-main with AppleAuth StoreAgent.
                if destinationURL.pathExtension.lowercased() == "pkg"
                    || family == .mac {
                    self.completeMacUnwrap(
                        downloadId: downloadId,
                        destinationURL: destinationURL,
                        storeItem: storeItem,
                        result: result
                    )
                    return
                }

                if destinationURL.pathExtension.lowercased() != "ipa" {
                    self.downloadDeviceFamilies.removeValue(forKey: downloadId)
                    self.safeComplete(downloadId: downloadId, result: .success(result))
                    return
                }

                IPAProcessor.shared.processIPA(at: destinationURL, withSinfs: storeItem.sinfs) { processingResult in
                switch processingResult {
                case .success(let processedIPA):

                    Task {
                        do {

                            guard let metadata = result.metadata else {
                                self.finishIPADownload(
                                    downloadId: downloadId,
                                    family: family,
                                    result: result,
                                    packageURL: destinationURL
                                )
                                return
                            }

                            let finalIPA = try await self.generateiTunesMetadata(
                                for: processedIPA.path,
                                bundleId: metadata.bundleId,
                                displayName: metadata.bundleDisplayName,
                                version: metadata.bundleShortVersionString,
                                externalVersionId: Int(metadata.softwareVersionExternalIdentifier) ?? 0,
                                externalVersionIds: metadata.softwareVersionExternalIdentifiers
                            )

                            let finalResult = DownloadResult(
                                downloadId: result.downloadId,
                                fileURL: URL(fileURLWithPath: finalIPA),
                                fileSize: result.fileSize,
                                metadata: result.metadata,
                                sinfs: result.sinfs,
                                expectedMD5: result.expectedMD5
                            )

                            self.finishIPADownload(
                                downloadId: downloadId,
                                family: family,
                                result: finalResult,
                                packageURL: URL(fileURLWithPath: finalIPA)
                            )
                        } catch {
                            self.finishIPADownload(
                                downloadId: downloadId,
                                family: family,
                                result: result,
                                packageURL: destinationURL
                            )
                        }
                    }
                case .failure(_):

                    self.finishIPADownload(
                        downloadId: downloadId,
                        family: family,
                        result: result,
                        packageURL: destinationURL
                    )
                }
            }
            }
        } catch {
            downloadDeviceFamilies.removeValue(forKey: downloadId)
            safeComplete(downloadId: downloadId, result: .failure(.fileSystemError("dl_err_move_failed".localized(error.localizedDescription))))
        }
    }
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {

        let captured: WriteCapture? = locked {
            guard let downloadId = self.downloadId(for: downloadTask),
                  let progressHandler = progressHandlers[downloadId],
                  downloadStartTimes[downloadId] != nil else {
                return nil
            }
            return WriteCapture(id: downloadId, handler: progressHandler,
                                last: lastProgressUpdate[downloadId])
        }
        guard let captured else { return }
        let downloadId = captured.id
        let progressHandler = captured.handler
        let currentTime = Date()

        var instantSpeed: Double = 0.0
        var isFirstTick = false
        if let lastUpdate = captured.last {
            let timeDiff = currentTime.timeIntervalSince(lastUpdate.time)
            if timeDiff > 0 {
                let bytesDiff = totalBytesWritten - lastUpdate.bytes
                instantSpeed = Double(bytesDiff) / timeDiff
            }
        } else {
            isFirstTick = true
        }

        let speed: Double = locked {
            if isFirstTick {
                lastProgressUpdate[downloadId] = (totalBytesWritten, currentTime)
                smoothedSpeed.removeValue(forKey: downloadId)
                return 0.0
            }
            if let previous = smoothedSpeed[downloadId] {
                let smoothed = 0.25 * instantSpeed + 0.75 * previous
                smoothedSpeed[downloadId] = smoothed
                return smoothed
            }
            smoothedSpeed[downloadId] = instantSpeed
            return instantSpeed
        }

        var remainingTime: TimeInterval = 0.0
        if speed > 0 && totalBytesExpectedToWrite > totalBytesWritten {
            let remainingBytes = totalBytesExpectedToWrite - totalBytesWritten
            remainingTime = Double(remainingBytes) / speed
        }
        let progressValue = totalBytesExpectedToWrite > 0 ?
            Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0.0
        let progress = DownloadProgress(
            downloadId: downloadId,
            bytesDownloaded: totalBytesWritten,
            totalBytes: totalBytesExpectedToWrite,
            progress: progressValue,
            speed: speed,
            remainingTime: remainingTime,
            status: DownloadStatus.downloading
        )

        let shouldUpdate: Bool = locked {
            let lastUIUpdateTime = lastUIUpdate[downloadId] ?? Date.distantPast
            let should = currentTime.timeIntervalSince(lastUIUpdateTime) >= 0.1 || progressValue >= 1.0

            lastProgressUpdate[downloadId] = (bytes: totalBytesWritten, time: currentTime)
            if should {
                lastUIUpdate[downloadId] = currentTime

                if persistedContexts[downloadId] != nil {
                    persistContext(
                        for: downloadId,
                        bytesDownloaded: totalBytesWritten,
                        totalBytes: totalBytesExpectedToWrite
                    )
                }
            }
            return should
        }

        if shouldUpdate {
            DispatchQueue.main.async {
                progressHandler(progress)
            }
        }
    }

    private func findDownloadedFile(
        downloadId: String,
        location: URL,
        destinationURL: URL,
        expectedSize: Int64
    ) -> URL? {
        let fileManager = FileManager.default
        let tempDir = NSTemporaryDirectory()
        let cachesDir = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? ""
        let libraryDir = NSSearchPathForDirectoriesInDomains(.libraryDirectory, .userDomainMask, true).first ?? ""
        let docsDir = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first ?? ""

        var searchPaths: [String] = []

        let standardPaths = [
            tempDir + location.lastPathComponent,
            tempDir + "\(downloadId).tmp",
            tempDir + "\(downloadId).download",
            cachesDir + "/\(location.lastPathComponent)",
            cachesDir + "/\(downloadId).tmp",
            cachesDir + "/\(downloadId).download",
            cachesDir + "/com.apple.nsurlsessiond/Downloads/\(location.lastPathComponent)",
            cachesDir + "/com.apple.nsurlsessiond/Downloads/\(downloadId)",
            cachesDir + "/com.apple.CFNetworkDownload_\(downloadId).tmp",
            libraryDir + "/Caches/\(location.lastPathComponent)",
            libraryDir + "/Caches/\(downloadId).tmp",
            libraryDir + "/Caches/com.apple.nsurlsessiond/Downloads/\(location.lastPathComponent)",
            libraryDir + "/Caches/com.apple.CFNetworkDownload_\(downloadId).tmp",
            destinationURL.path + ".download",
            destinationURL.deletingLastPathComponent().path + "/\(location.lastPathComponent)",
            destinationURL.deletingLastPathComponent().path + "/\(downloadId).tmp",
            docsDir + "/\(location.lastPathComponent)",
            docsDir + "/\(downloadId).tmp",
            docsDir + "/Downloads/\(location.lastPathComponent)"
        ]
        searchPaths.append(contentsOf: standardPaths)

        let isTrollStore = EnvironmentDetector.shared.isTrollStore
        let isJailbroken = EnvironmentDetector.shared.isJailbroken

        if isTrollStore || isJailbroken {
            let bundleId = Bundle.main.bundleIdentifier ?? ""
            let trollStorePaths = [
                "/var/mobile/Library/Caches/\(location.lastPathComponent)",
                "/var/mobile/Library/Caches/com.apple.nsurlsessiond/Downloads/\(location.lastPathComponent)",
                "/private/var/mobile/Library/Caches/\(location.lastPathComponent)",
                "/private/var/mobile/Library/Caches/com.apple.nsurlsessiond/Downloads/\(location.lastPathComponent)",
                "/var/mobile/Containers/Data/Application/\(bundleId)/tmp/\(location.lastPathComponent)",
                "/var/mobile/Containers/Data/Application/\(bundleId)/Library/Caches/\(location.lastPathComponent)",
                "/var/tmp/\(location.lastPathComponent)",
                "/private/var/tmp/\(location.lastPathComponent)",
                "/tmp/\(location.lastPathComponent)",
                "/var/mobile/tmp/\(location.lastPathComponent)",
                "/private/var/mobile/tmp/\(location.lastPathComponent)"
            ]
            searchPaths.append(contentsOf: trollStorePaths)
        }

        for path in searchPaths {
            if fileManager.fileExists(atPath: path) {
                do {
                    let attrs = try fileManager.attributesOfItem(atPath: path)
                    let fileSize = attrs[.size] as? Int64 ?? 0
                    if expectedSize > 0 {
                        let sizeDiff = abs(fileSize - expectedSize)
                        let sizeRatio = Double(sizeDiff) / Double(expectedSize)
                        if sizeRatio < 0.05 {
                            return URL(fileURLWithPath: path)
                        } else {
                        }
                    } else {
                        return URL(fileURLWithPath: path)
                    }
                } catch {
                    if fileManager.fileExists(atPath: path) {
                        return URL(fileURLWithPath: path)
                    }
                }
            }
        }

        if let deepSearchResult = deepSearchForFile(
            in: cachesDir,
            expectedSize: expectedSize,
            downloadId: downloadId,
            locationLastPath: location.lastPathComponent
        ) {
            return deepSearchResult
        }

        if isTrollStore || isJailbroken {
            let systemCacheDirs = [
                "/var/mobile/Library/Caches",
                "/private/var/mobile/Library/Caches"
            ]
            for dir in systemCacheDirs {
                if let result = deepSearchForFile(
                    in: dir,
                    expectedSize: expectedSize,
                    downloadId: downloadId,
                    locationLastPath: location.lastPathComponent
                ) {
                    return result
                }
            }
        }

        return nil
    }

    private func deepSearchForFile(
        in directory: String,
        expectedSize: Int64,
        downloadId: String,
        locationLastPath: String
    ) -> URL? {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(atPath: directory) else {
            return nil
        }

        var candidates: [(path: String, size: Int64)] = []
        let maxCandidates = 50
        var checkedCount = 0
        let maxCheck = 500

        while let filePath = enumerator.nextObject() as? String, checkedCount < maxCheck {
            checkedCount += 1
            let fullPath = (directory as NSString).appendingPathComponent(filePath)
            let fileName = (fullPath as NSString).lastPathComponent

            let isPossibleMatch = fileName.contains(locationLastPath)
                || fileName.contains(downloadId)
                || fileName.hasSuffix(".ipa")
                || fileName.hasSuffix(".pkg")
                || fileName.hasSuffix(".tmp")
                || fileName.hasSuffix(".download")

            if isPossibleMatch {
                do {
                    let attrs = try fileManager.attributesOfItem(atPath: fullPath)
                    let fileSize = attrs[.size] as? Int64 ?? 0

                    if expectedSize > 0 {
                        let sizeDiff = abs(fileSize - expectedSize)
                        let sizeRatio = Double(sizeDiff) / Double(expectedSize)
                        if sizeRatio < 0.05 {
                            return URL(fileURLWithPath: fullPath)
                        } else if sizeRatio < 0.3 {
                            candidates.append((fullPath, fileSize))
                        }
                    } else {
                        candidates.append((fullPath, fileSize))
                    }
                } catch {
                    continue
                }
            }

            if candidates.count >= maxCandidates {
                break
            }
        }

        if !candidates.isEmpty {
            let bestMatch = candidates.min { abs($0.size - expectedSize) < abs($1.size - expectedSize) }
            if let best = bestMatch {
                return URL(fileURLWithPath: best.path)
            }
        }

        return nil
    }

    private func lastResortFileSearch(expectedSize: Int64, downloadId: String) -> URL? {
        let fileManager = FileManager.default
        let tempDir = NSTemporaryDirectory()
        let cachesDir = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? ""
        let libraryDir = NSSearchPathForDirectoriesInDomains(.libraryDirectory, .userDomainMask, true).first ?? ""
        let docsDir = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first ?? ""

        var searchDirs = [tempDir, cachesDir, libraryDir + "/Caches", docsDir]

        let isTrollStore = EnvironmentDetector.shared.isTrollStore
        let isJailbroken = EnvironmentDetector.shared.isJailbroken
        if isTrollStore || isJailbroken {
            searchDirs.append(contentsOf: [
                "/var/tmp",
                "/private/var/tmp",
                "/tmp",
                "/var/mobile/Library/Caches",
                "/private/var/mobile/Library/Caches"
            ])
        }

        var candidates: [(path: String, size: Int64, modDate: Date)] = []

        for dir in searchDirs {
            guard let enumerator = fileManager.enumerator(atPath: dir) else { continue }
            var checked = 0
            while let filePath = enumerator.nextObject() as? String, checked < 1000 {
                checked += 1
                let fullPath = (dir as NSString).appendingPathComponent(filePath)
                let fileName = (fullPath as NSString).lastPathComponent

                let isPossible = fileName.hasSuffix(".ipa")
                    || fileName.hasSuffix(".pkg")
                    || fileName.hasSuffix(".tmp")
                    || fileName.hasSuffix(".download")
                    || fileName.contains("CFNetwork")
                    || fileName.contains("nsurlsession")
                    || fileName.contains(downloadId)

                guard isPossible else { continue }

                do {
                    let attrs = try fileManager.attributesOfItem(atPath: fullPath)
                    let fileSize = attrs[.size] as? Int64 ?? 0
                    let modDate = attrs[.modificationDate] as? Date ?? Date.distantPast

                    if expectedSize > 0 {
                        let sizeDiff = abs(fileSize - expectedSize)
                        let sizeRatio = Double(sizeDiff) / Double(expectedSize)
                        if sizeRatio < 0.5 {
                            candidates.append((fullPath, fileSize, modDate))
                        }
                    } else if fileSize > 1024 * 1024 {
                        candidates.append((fullPath, fileSize, modDate))
                    }
                } catch {
                    continue
                }
            }
        }

        if !candidates.isEmpty {
            candidates.sort { $0.modDate > $1.modDate }
            if expectedSize > 0 {
                candidates.sort { abs($0.size - expectedSize) < abs($1.size - expectedSize) }
            }
            if let best = candidates.first {
                return URL(fileURLWithPath: best.path)
            }
        }

        return nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let downloadId = dataTask.taskDescription, !downloadId.isEmpty else {
            completionHandler(.allow)
            return
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let responseError = NSError(domain: "DownloadManager", code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "dl_err_failed_retry".localized + " (HTTP \(http.statusCode))"])
            locked { directDownloadResponseErrors[downloadId] = responseError }
            completionHandler(.cancel)
            dataTask.cancel()
            return
        }
        let expectedSize = response.expectedContentLength
        locked { directDownloadExpectedSize[downloadId] = expectedSize }
        completionHandler(.allow)
    }

    private func buildProgressUpdate(downloadId: String, bytesDownloaded: Int64, totalBytes: Int64, activeConnections: Int = 1) -> (progress: DownloadProgress, handler: @Sendable (DownloadProgress) -> Void, shouldUpdate: Bool)? {
        guard let progressHandler = progressHandlers[downloadId],
              downloadStartTimes[downloadId] != nil else {
            return nil
        }

        let currentTime = Date()
        var speed: Double = 0.0
        if let lastUpdate = lastProgressUpdate[downloadId] {
            let timeDiff = currentTime.timeIntervalSince(lastUpdate.time)
            if timeDiff > 0 {
                let bytesDiff = bytesDownloaded - lastUpdate.bytes
                let instantSpeed = Double(bytesDiff) / timeDiff
                speed = smoothedSpeed[downloadId].map { 0.25 * instantSpeed + 0.75 * $0 } ?? instantSpeed
                smoothedSpeed[downloadId] = speed
                lastProgressUpdate[downloadId] = (bytesDownloaded, currentTime)
            }
        } else {
            lastProgressUpdate[downloadId] = (bytesDownloaded, currentTime)
            smoothedSpeed.removeValue(forKey: downloadId)
        }

        var remainingTime: TimeInterval = 0
        if speed > 0 && totalBytes > 0 {
            remainingTime = Double(totalBytes - bytesDownloaded) / speed
        }

        let progressValue = totalBytes > 0 ? Double(bytesDownloaded) / Double(totalBytes) : 0.0
        let progress = DownloadProgress(
            downloadId: downloadId,
            bytesDownloaded: bytesDownloaded,
            totalBytes: totalBytes,
            progress: progressValue,
            speed: speed,
            remainingTime: remainingTime,
            status: .downloading,
            activeConnections: activeConnections
        )

        let lastUIUpdateTime = lastUIUpdate[downloadId] ?? Date.distantPast
        let shouldUpdate = currentTime.timeIntervalSince(lastUIUpdateTime) >= 0.1 || progressValue >= 1.0

        if shouldUpdate {
            lastUIUpdate[downloadId] = currentTime
        }
        return (progress, progressHandler, shouldUpdate)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let captured: (outcome: (progress: DownloadProgress, handler: @Sendable (DownloadProgress) -> Void, shouldUpdate: Bool), downloadId: String)? = locked {
            guard let downloadId = dataTask.taskDescription, !downloadId.isEmpty else { return nil }

            if let fileHandle = directDownloadFileHandles[downloadId] {
                do {
                    try fileHandle.seekToEnd()
                    fileHandle.write(data)
                    directDownloadBytesWritten[downloadId] = (directDownloadBytesWritten[downloadId] ?? 0) + Int64(data.count)
                } catch {

                }
            }

            let totalBytesWritten = directDownloadBytesWritten[downloadId] ?? 0
            let totalBytesExpected = directDownloadExpectedSize[downloadId] ?? 0
            guard let outcome = buildProgressUpdate(downloadId: downloadId, bytesDownloaded: totalBytesWritten, totalBytes: totalBytesExpected) else {
                return nil
            }
            return (outcome, downloadId)
        }

        guard let captured, captured.outcome.shouldUpdate else { return }
        DispatchQueue.main.async {
            captured.outcome.handler(captured.outcome.progress)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let dataTask = task as? URLSessionDataTask, let tid = dataTask.taskDescription, !tid.isEmpty {
            handleDirectDownloadCompletion(downloadId: tid, error: error)
            return
        }

        guard let downloadTask = task as? URLSessionDownloadTask else { return }
        let captured: CompleteCapture? = locked {
            guard let downloadId = self.downloadId(for: downloadTask),
                  let destinationURL = downloadDestinations[downloadId],
                  let storeItem = downloadStoreItems[downloadId] else {
                return nil
            }
            if isRetryingDownload.contains(downloadId) || completedDownloads.contains(downloadId) {
                return nil
            }
            return CompleteCapture(id: downloadId, destination: destinationURL, storeItem: storeItem)
        }
        guard let captured else { return }
        let downloadId = captured.id
        let destinationURL = captured.destination
        let storeItem = captured.storeItem

        if let error = error {

            if let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                locked { resumeDataStore[downloadId] = resumeData }
            }

            let errorCode = (error as NSError).code
            let isDecodingFailure = errorCode == NSURLErrorDownloadDecodingFailedMidStream
                || errorCode == NSURLErrorDownloadDecodingFailedToComplete

            if isDecodingFailure {
                resumeDataStore.removeValue(forKey: downloadId)
                deleteResumeData(for: downloadId)

                if let salvaged = lastResortFileSearch(
                    expectedSize: downloadTask.countOfBytesReceived,
                    downloadId: downloadId
                ) {
                    NSLog("[Download] \(downloadId) decoding failure \(errorCode), salvaged complete file")
                    self.urlSession(session, downloadTask: downloadTask, didFinishDownloadingTo: salvaged)
                    return
                }

                let shouldForegroundRetry: Bool = locked {
                    if autoRetriedDownloads.contains(downloadId) { return false }
                    autoRetriedDownloads.insert(downloadId)
                    return true
                }
                if shouldForegroundRetry {
                    NSLog("[Download] \(downloadId) decoding failure \(errorCode), switching to foreground data task")
                    Task { @MainActor in
                        self.isRetryingDownload.insert(downloadId)
                        self.retryWithForegroundDownload(
                            downloadId: downloadId,
                            storeItem: storeItem,
                            destinationURL: destinationURL
                        )
                    }
                    return
                }
            }

            let received = downloadTask.countOfBytesReceived
            let expected = downloadTask.countOfBytesExpectedToReceive
            let allBytesReceived = expected > 0 && received >= expected

            let shouldTailRetry: Bool = locked { allBytesReceived && !isDecodingFailure && !autoRetriedDownloads.contains(downloadId) }
            if shouldTailRetry {
                NSLog("[Download] \(downloadId) \(received)/\(expected) tail error, retry once")
                autoRetryBackgroundDownload(downloadId: downloadId)
                return
            }

            if let nsError = error as NSError? {

                if nsError.domain == NSURLErrorDomain {

                    switch nsError.code {
                    case NSURLErrorNotConnectedToInternet:
                        safeComplete(downloadId: downloadId, result: .failure(.networkError(NSError(domain: "DownloadManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "dl_err_offline".localized]))))
                    case NSURLErrorTimedOut:
                        safeComplete(downloadId: downloadId, result: .failure(.networkError(NSError(domain: "DownloadManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "dl_err_timeout".localized]))))
                    case NSURLErrorCancelled:
                        safeComplete(downloadId: downloadId, result: .failure(.unknownError("download_cancelled".localized)))
                    default:
                        let shouldResumeRetry: Bool = locked {
                            !isDecodingFailure && !autoRetriedDownloads.contains(downloadId) && resumeDataStore[downloadId] != nil
                        }
                        if shouldResumeRetry {
                            NSLog("[Download] \(downloadId) NSURLError \(nsError.code), retry once")
                            autoRetryBackgroundDownload(downloadId: downloadId)
                            return
                        }
                        safeComplete(downloadId: downloadId, result: .failure(.networkError(NSError(domain: "DownloadManager", code: nsError.code, userInfo: [NSLocalizedDescriptionKey: "dl_err_failed_retry".localized + " (NSURLError \(nsError.code), \(responseDetail(downloadTask)))"]))))
                    }
                } else if nsError.domain == "NSCocoaErrorDomain" {

                    safeComplete(downloadId: downloadId, result: .failure(.fileSystemError("dl_err_file_operation".localized)))
                } else {

                    safeComplete(downloadId: downloadId, result: .failure(.unknownError("dl_err_unknown_during".localized)))
                }
            } else {

                safeComplete(downloadId: downloadId, result: .failure(.unknownError("dl_err_failed_detail".localized(error.localizedDescription))))
            }
        }
    }

    private func responseDetail(_ task: URLSessionTask) -> String {
        guard let http = task.response as? HTTPURLResponse else {
            return "no-response recv=\(task.countOfBytesReceived)/\(task.countOfBytesExpectedToReceive)"
        }
        let encoding = http.value(forHTTPHeaderField: "Content-Encoding") ?? "-"
        let transfer = http.value(forHTTPHeaderField: "Transfer-Encoding") ?? "-"
        let length = http.value(forHTTPHeaderField: "Content-Length") ?? "-"
        let cache = http.value(forHTTPHeaderField: "X-Cache") ?? "-"
        let host = http.url?.host ?? "-"
        return "HTTP \(http.statusCode) enc=\(encoding) te=\(transfer) len=\(length) recv=\(task.countOfBytesReceived)/\(task.countOfBytesExpectedToReceive) cache=\(cache) host=\(host)"
    }

    /// On CDN HTTP 403: mint/refresh license, fetch a new song bag, restart the file download once.
    @discardableResult
    private func retryCDNAfterLicenseIfNeeded(downloadId: String) -> Bool {
        let already: Bool = locked { licenseRetriedDownloads.contains(downloadId) }
        guard !already else { return false }
        let ctx: (appIdentifier: String, account: Account, appVersion: String?, maxConnections: Int)? = locked {
            licenseRetriedDownloads.insert(downloadId)
            return downloadLicenseContexts[downloadId]
        }
        guard let ctx,
              let destination = locked({ downloadDestinations[downloadId] }),
              let progressHandler = locked({ progressHandlers[downloadId] }),
              let completion = locked({ completionHandlers[downloadId] })
        else { return false }

        let family = locked { downloadDeviceFamilies[downloadId] } ?? .phone
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let liveAccount = AppStore.this.selectedAccount ?? ctx.account
                _ = try? await StoreRequest.shared.purchase(
                    appIdentifier: ctx.appIdentifier,
                    account: liveAccount,
                    deviceFamily: family
                )
                let plist = try await StoreRequest.shared.downloadRawPlist(
                    appIdentifier: ctx.appIdentifier,
                    account: liveAccount,
                    appVersion: ctx.appVersion,
                    deviceFamily: family
                )
                guard let songList = plist["songList"] as? [[String: Any]],
                      let first = songList.first,
                      let storeItem = self.convertToDownloadStoreItem(from: first)
                else {
                    self.safeComplete(
                        downloadId: downloadId,
                        result: .failure(.licenseError("dl_err_not_purchased".localized))
                    )
                    return
                }
                self.locked {
                    self.directDownloadTasks.removeValue(forKey: downloadId)
                    self.directDownloadTempFiles.removeValue(forKey: downloadId)
                    self.directDownloadBytesWritten.removeValue(forKey: downloadId)
                    self.directDownloadExpectedSize.removeValue(forKey: downloadId)
                }
                await self.startFileDownload(
                    downloadId: downloadId,
                    storeItem: storeItem,
                    destinationURL: destination,
                    maxConnections: ctx.maxConnections,
                    progressHandler: progressHandler,
                    completion: completion
                )
            } catch {
                self.safeComplete(
                    downloadId: downloadId,
                    result: .failure(.networkError(error))
                )
            }
        }
        return true
    }

    private func autoRetryBackgroundDownload(downloadId: String) {
        guard !autoRetriedDownloads.contains(downloadId) else { return }
        autoRetriedDownloads.insert(downloadId)

        Task { @MainActor [weak self] in
            guard let self else { return }
            let captured: (storeItem: DownloadStoreItem, destination: URL, progress: @Sendable (DownloadProgress) -> Void, completion: @Sendable (Result<DownloadResult, DownloadError>) -> Void)? = self.locked {
                guard let storeItem = self.downloadStoreItems[downloadId],
                      let destination = self.downloadDestinations[downloadId],
                      let progressHandler = self.progressHandlers[downloadId],
                      let completion = self.completionHandlers[downloadId] else { return nil }
                self.downloadTasks.removeValue(forKey: downloadId)
                return (storeItem, destination, progressHandler, completion)
            }
            guard let captured else { return }
            let storeItem = captured.storeItem
            let destination = captured.destination
            let progressHandler = captured.progress
            let completion = captured.completion
            await self.startFileDownload(
                downloadId: downloadId,
                storeItem: storeItem,
                destinationURL: destination,
                maxConnections: DownloadConnectionSettings.defaultValue,
                progressHandler: progressHandler,
                completion: completion
            )
        }
    }

    private func handleDirectDownloadCompletion(downloadId: String, error: Error?) {
        let hasContext: Bool = locked {
            guard downloadDestinations[downloadId] != nil,
                  downloadStoreItems[downloadId] != nil else { return false }
            if let fileHandle = directDownloadFileHandles[downloadId] {
                try? fileHandle.close()
                directDownloadFileHandles.removeValue(forKey: downloadId)
            }
            return true
        }
        guard hasContext else {
            NSLog("[Download] \(downloadId) 完成回调缺少目标或元数据，放弃本次下载")
            safeComplete(downloadId: downloadId, result: .failure(.fileSystemError("dl_err_local_file_missing".localized)))
            return
        }

        if let error = error {
            let nsError = error as NSError

            if let storedError = locked({ directDownloadResponseErrors.removeValue(forKey: downloadId) }) {
                // Arcade / historical CDN URLs often 403 until a fresh GAME license + bag.
                if storedError.code == 403, retryCDNAfterLicenseIfNeeded(downloadId: downloadId) {
                    return
                }
                safeComplete(downloadId: downloadId, result: .failure(.networkError(storedError)))
                return
            }

            let received: Int64 = locked { directDownloadBytesWritten[downloadId] ?? 0 }
            let expected: Int64 = locked { directDownloadExpectedSize[downloadId] ?? 0 }
            let allBytesReceived = expected > 0 && received >= expected

            if allBytesReceived {
                NSLog("[Download] \(downloadId) \(nsError.domain)/\(nsError.code) but \(received)/\(expected) received")
            } else if nsError.domain == NSURLErrorDomain {
                switch nsError.code {
                case NSURLErrorNotConnectedToInternet:
                    safeComplete(downloadId: downloadId, result: .failure(.networkError(NSError(domain: "DownloadManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "dl_err_offline".localized]))))
                case NSURLErrorTimedOut:
                    safeComplete(downloadId: downloadId, result: .failure(.networkError(NSError(domain: "DownloadManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "dl_err_timeout".localized]))))
                case NSURLErrorCancelled:
                    safeComplete(downloadId: downloadId, result: .failure(.unknownError("download_cancelled".localized)))
                default:
                    safeComplete(downloadId: downloadId, result: .failure(.networkError(NSError(domain: "DownloadManager", code: nsError.code, userInfo: [NSLocalizedDescriptionKey: "dl_err_failed_retry".localized + " (NSURLError \(nsError.code))"]))))
                }
                return
            } else {
                safeComplete(downloadId: downloadId, result: .failure(.unknownError("dl_err_failed_detail".localized(error.localizedDescription))))
                return
            }
        }

        var downloadedFileSize: Int64 = 0

        let recordedTempFile: URL? = locked { directDownloadTempFiles[downloadId] }
        if let tempFileURL = recordedTempFile,
           FileManager.default.fileExists(atPath: tempFileURL.path),
           let fileSize = try? FileManager.default.attributesOfItem(atPath: tempFileURL.path)[.size] as? NSNumber,
           fileSize.int64Value > 0 {
            downloadedFileSize = fileSize.int64Value

        }

        guard let tempFileURL = recordedTempFile,
              FileManager.default.fileExists(atPath: tempFileURL.path),
              downloadedFileSize > 0 else {
            safeComplete(downloadId: downloadId, result: .failure(.fileSystemError("dl_err_empty_data".localized)))
            return
        }

        let expectedSize: Int64 = locked { directDownloadExpectedSize[downloadId] ?? 0 }
        finalizeDownloadedFile(
            downloadId: downloadId,
            tempFileURL: tempFileURL,
            downloadedFileSize: downloadedFileSize,
            expectedSize: expectedSize
        )
    }

    private func finalizeDownloadedFile(downloadId: String, tempFileURL: URL, downloadedFileSize: Int64, expectedSize: Int64) {
        let captured: (destination: URL, storeItem: DownloadStoreItem)? = locked {
            guard let destinationURL = downloadDestinations[downloadId],
                  let storeItem = downloadStoreItems[downloadId] else { return nil }
            return (destinationURL, storeItem)
        }
        guard let destinationURL = captured?.destination,
              let storeItem = captured?.storeItem else {
            safeComplete(downloadId: downloadId, result: .failure(.fileSystemError("dl_err_local_file_missing".localized)))
            return
        }

        if expectedSize > 0, downloadedFileSize != expectedSize {
            safeComplete(downloadId: downloadId, result: .failure(.networkError(NSError(domain: "DownloadManager", code: -3, userInfo: [NSLocalizedDescriptionKey: "dl_err_size_mismatch".localized(downloadedFileSize, expectedSize)]))))
            return
        }
        let expectedMD5 = storeItem.md5
        if !expectedMD5.isEmpty,
           !verifyFileIntegrity(fileURL: tempFileURL, expectedMD5: expectedMD5) {
            safeComplete(downloadId: downloadId, result: .failure(.networkError(NSError(domain: "DownloadManager", code: -4, userInfo: [NSLocalizedDescriptionKey: "dl_err_checksum_failed".localized]))))
            return
        }
        _ = locked { directDownloadResponseErrors.removeValue(forKey: downloadId) }

        do {
            let targetDirectory = destinationURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: targetDirectory.path) {
                try FileManager.default.createDirectory(at: targetDirectory, withIntermediateDirectories: true, attributes: nil)
            }

            let tempTargetURL = destinationURL.appendingPathExtension("tmp")

            if FileManager.default.fileExists(atPath: tempTargetURL.path) {
                try FileManager.default.removeItem(at: tempTargetURL)
            }

            try FileManager.default.moveItem(at: tempFileURL, to: tempTargetURL)

            if FileManager.default.fileExists(atPath: destinationURL.path) {
                do {
                    _ = try FileManager.default.replaceItemAt(
                        destinationURL,
                        withItemAt: tempTargetURL,
                        backupItemName: nil,
                        options: []
                    )
                } catch {
                    try? FileManager.default.removeItem(at: destinationURL)
                    try FileManager.default.moveItem(at: tempTargetURL, to: destinationURL)
                }
            } else {
                try FileManager.default.moveItem(at: tempTargetURL, to: destinationURL)
            }

            let result = DownloadResult(
                downloadId: downloadId,
                fileURL: destinationURL,
                fileSize: downloadedFileSize,
                metadata: DownloadAppMetadata(
                    bundleId: storeItem.metadata.bundleId,
                    bundleDisplayName: storeItem.metadata.bundleDisplayName,
                    bundleShortVersionString: storeItem.metadata.bundleShortVersionString,
                    softwareVersionExternalIdentifier: storeItem.metadata.softwareVersionExternalIdentifier,
                    softwareVersionExternalIdentifiers: storeItem.metadata.softwareVersionExternalIdentifiers
                ),
                sinfs: storeItem.sinfs,
                expectedMD5: storeItem.md5
            )

            Task { @MainActor in
                let family = self.resolvedDeviceFamily(for: downloadId, destinationURL: destinationURL)
                if destinationURL.pathExtension.lowercased() == "pkg" || family == .mac {
                    self.completeMacUnwrap(
                        downloadId: downloadId,
                        destinationURL: destinationURL,
                        storeItem: storeItem,
                        result: result
                    )
                    return
                }

                IPAProcessor.shared.processIPA(at: destinationURL, withSinfs: storeItem.sinfs) { processingResult in
                    switch processingResult {
                    case .success(let processedIPA):

                        Task {
                            do {
                                guard let metadata = result.metadata else {
                                    self.finishIPADownload(
                                        downloadId: downloadId,
                                        family: family,
                                        result: result,
                                        packageURL: destinationURL
                                    )
                                    return
                                }

                                let finalIPA = try await self.generateiTunesMetadata(
                                    for: processedIPA.path,
                                    bundleId: metadata.bundleId,
                                    displayName: metadata.bundleDisplayName,
                                    version: metadata.bundleShortVersionString,
                                    externalVersionId: Int(metadata.softwareVersionExternalIdentifier) ?? 0,
                                    externalVersionIds: metadata.softwareVersionExternalIdentifiers
                                )

                                let finalResult = DownloadResult(
                                    downloadId: result.downloadId,
                                    fileURL: URL(fileURLWithPath: finalIPA),
                                    fileSize: result.fileSize,
                                    metadata: result.metadata,
                                    sinfs: result.sinfs,
                                    expectedMD5: result.expectedMD5
                                )

                                self.finishIPADownload(
                                    downloadId: downloadId,
                                    family: family,
                                    result: finalResult,
                                    packageURL: URL(fileURLWithPath: finalIPA)
                                )
                            } catch {
                                self.finishIPADownload(
                                    downloadId: downloadId,
                                    family: family,
                                    result: result,
                                    packageURL: destinationURL
                                )
                            }
                        }
                    case .failure(_):
                        self.finishIPADownload(
                            downloadId: downloadId,
                            family: family,
                            result: result,
                            packageURL: destinationURL
                        )
                    }
                }
            }
        } catch {
            safeComplete(downloadId: downloadId, result: .failure(.fileSystemError("dl_err_write_failed".localized(error.localizedDescription))))
        }
    }
}

enum DownloadByteFormatter {
    static let file: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()
}

struct DownloadProgress {
    let downloadId: String
    let bytesDownloaded: Int64
    let totalBytes: Int64
    let progress: Double
    let speed: Double
    let remainingTime: TimeInterval
    let status: DownloadStatus
    var activeConnections: Int = 0
    var formattedProgress: String {
        return String(format: "%.1f%%", progress * 100)
    }
    var formattedSize: String {
        let formatter = DownloadByteFormatter.file
        return "\(formatter.string(fromByteCount: bytesDownloaded)) / \(formatter.string(fromByteCount: totalBytes))"
    }
    var formattedSpeed: String {
        return "\(DownloadByteFormatter.file.string(fromByteCount: Int64(speed)))/s"
    }
    var formattedRemainingTime: String {
        if remainingTime <= 0 {
            return "--:--"
        }
        let hours = Int(remainingTime) / 3600
        let minutes = (Int(remainingTime) % 3600) / 60
        let seconds = Int(remainingTime) % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }
}

struct DownloadResult {
    let downloadId: String
    let fileURL: URL
    let fileSize: Int64
    var metadata: DownloadAppMetadata?
    var sinfs: [DownloadSinfInfo]?
    var expectedMD5: String?
}

enum DownloadError: LocalizedError {
    case invalidURL(String)
    case appNotFound(String)
    case licenseError(String)
    case authenticationError(String)
    case downloadNotFound(String)
    case fileSystemError(String)
    case integrityCheckFailed(String)
    case licenseCheckFailed(String)
    case networkError(Error)
    case unknownError(String)
    var errorDescription: String? {
        switch self {
        case .invalidURL(let message):
            return "dl_err_invalid_url_generic".localized(message)
        case .appNotFound(let message):
            return "dl_err_app_not_found".localized(message)
        case .licenseError(let message):
            return "dl_err_license_error".localized(message)
        case .authenticationError(let message):
            return "dl_err_auth_error".localized(message)
        case .downloadNotFound(let message):
            return "dl_err_download_not_found".localized(message)
        case .fileSystemError(let message):
            return "dl_err_file_system".localized(message)
        case .integrityCheckFailed(let message):
            return "dl_err_integrity_check".localized(message)
        case .licenseCheckFailed(let message):
            return "dl_err_license_check".localized(message)
        case .networkError(let error):
            return "dl_err_network".localized(error.localizedDescription)
        case .unknownError(let message):
            return "dl_err_unknown_detail".localized(message)
        }
    }
}

struct UnifiedDownloadRequest: Identifiable, Codable {
    let id: String
    let bundleIdentifier: String
    let name: String
    let version: String
    let identifier: String
    let iconURL: String?
    let versionId: String?
    var status: DownloadStatus
    var progress: Double
    let createdAt: Date
    var completedAt: Date?
    var filePath: String?
    var errorMessage: String?

    enum CodingKeys: String, CodingKey {
        case id, bundleIdentifier, name, version, identifier, iconURL, versionId, status, progress
        case createdAt, completedAt, filePath, errorMessage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        bundleIdentifier = try container.decode(String.self, forKey: .bundleIdentifier)
        name = try container.decode(String.self, forKey: .name)
        version = try container.decode(String.self, forKey: .version)
        identifier = try container.decode(String.self, forKey: .identifier)
        iconURL = try container.decodeIfPresent(String.self, forKey: .iconURL)
        versionId = try container.decodeIfPresent(String.self, forKey: .versionId)
        status = try container.decode(DownloadStatus.self, forKey: .status)
        progress = try container.decode(Double.self, forKey: .progress)

        let createdAtString = try container.decode(String.self, forKey: .createdAt)
        createdAt = ISO8601DateFormatter().date(from: createdAtString) ?? Date()

        if let completedAtString = try container.decodeIfPresent(String.self, forKey: .completedAt) {
            completedAt = ISO8601DateFormatter().date(from: completedAtString)
        }

        filePath = try container.decodeIfPresent(String.self, forKey: .filePath)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(bundleIdentifier, forKey: .bundleIdentifier)
        try container.encode(name, forKey: .name)
        try container.encode(version, forKey: .version)
        try container.encode(identifier, forKey: .identifier)
        try container.encodeIfPresent(iconURL, forKey: .iconURL)
        try container.encodeIfPresent(versionId, forKey: .versionId)
        try container.encode(status, forKey: .status)
        try container.encode(progress, forKey: .progress)

        let dateFormatter = ISO8601DateFormatter()
        try container.encode(dateFormatter.string(from: createdAt), forKey: .createdAt)

        if let completedAt = completedAt {
            try container.encode(dateFormatter.string(from: completedAt), forKey: .completedAt)
        }

        try container.encodeIfPresent(filePath, forKey: .filePath)
        try container.encodeIfPresent(errorMessage, forKey: .errorMessage)
    }
}

extension AppStoreDownloadManager {

    private func generateiTunesMetadata(
        for ipaPath: String,
        bundleId: String,
        displayName: String,
        version: String,
        externalVersionId: Int,
        externalVersionIds: [Int]?
    ) async throws -> String {

        let metadataDict: [String: Any] = [
            "appleId": bundleId,
            "artistId": 0,
            "artistName": displayName,
            "bundleId": bundleId,
            "bundleVersion": version,
            "copyright": "Copyright © 2025",
            "drmVersionNumber": 0,
            "fileExtension": "ipa",
            "fileName": "\(displayName).ipa",
            "genre": "Productivity",
            "genreId": 6007,
            "itemId": 0,
            "itemName": displayName,
            "kind": "software",
            "playlistName": "iOS Apps",
            "price": 0.0,
            "priceDisplay": "Free",
            "rating": "4+",
            "releaseDate": "2025-01-01T00:00:00Z",
            "s": 143441,
            "softwareIcon57x57URL": "",
            "softwareIconNeedsShine": false,
            "softwareSupportedDeviceIds": [1, 2],
            "softwareVersionBundleId": bundleId,
            "softwareVersionExternalIdentifier": externalVersionId,
            "softwareVersionExternalIdentifiers": externalVersionIds ?? [],
            "subgenres": [],
            "vendorId": 0,
            "versionRestrictions": 0
        ]

        let plistData = try PropertyListSerialization.data(
            fromPropertyList: metadataDict,
            format: .xml,
            options: 0
        )

        let success = FastZipArchive.shared.addFiles(
            toZipAtPath: ipaPath,
            files: [("iTunesMetadata.plist", plistData)]
        )

        guard success else {
            throw NSError(domain: "iTunesMetadataProcessing", code: 1, userInfo: [NSLocalizedDescriptionKey: "dl_err_metadata_plist".localized])
        }

        return ipaPath
    }
}
