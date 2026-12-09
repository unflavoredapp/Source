import Foundation
import SwiftUI
import UIKit

enum DecryptJobState {
    case importing
    case ready
    case running
    case completed
    case failed
    case cancelled

    var title: String {
        switch self {
        case .importing: return "decrypt_state_importing".localized
        case .ready: return "decrypt_state_ready".localized
        case .running: return "decrypt_state_running".localized
        case .completed: return "decrypt_state_completed".localized
        case .failed: return "decrypt_state_failed".localized
        case .cancelled: return "decrypt_state_cancelled".localized
        }
    }

    var consoleOutcome: DecryptConsoleOutcome {
        switch self {
        case .importing, .ready: return .idle
        case .running: return .running
        case .completed: return .completed
        case .failed: return .failed
        case .cancelled: return .cancelled
        }
    }

    var isFinished: Bool {
        self == .completed || self == .failed || self == .cancelled
    }
}

struct IPAMetadata {
    let appName: String
    let bundleIdentifier: String
    let version: String
    let iconPNG: Data?
    /// `CFBundleSupportedPlatforms` / `DTPlatformName` from the primary Info.plist.
    let supportedPlatforms: [String]

    /// Best-effort family from package platforms (Watch/TV/Vision/iPhone).
    var inferredDeviceFamily: DeviceFamily {
        let normalized = Set(
            supportedPlatforms.map {
                $0.replacingOccurrences(of: " ", with: "").lowercased()
            }
        )
        if normalized.contains("watchos") { return .watch }
        if normalized.contains("appletvos") || normalized.contains("tvos") { return .tv }
        if normalized.contains("xros") || normalized.contains("visionos") { return .vision }
        if normalized.contains("macos") || normalized.contains("osx") { return .mac }
        return .phone
    }

    /// AppStoreCTL only installs onto this phone/pad — never for TV/Watch/Vision/Mac IPAs.
    var supportsAppStoreCtl: Bool { inferredDeviceFamily.supportsAppStoreCtl }

    var supportsOnDeviceFairPlayDecrypt: Bool {
        inferredDeviceFamily.supportsOnDeviceFairPlayDecrypt
    }

    static func read(at url: URL) -> IPAMetadata? {
        // Mac Store packages are `.pkg` / XAR — stub metadata so inbox + Library can re-unwrap.
        if url.pathExtension.lowercased() == "pkg" {
            return IPAMetadata(
                appName: url.deletingPathExtension().lastPathComponent,
                bundleIdentifier: "",
                version: "",
                iconPNG: nil,
                supportedPlatforms: ["MacOS"]
            )
        }

        guard let data = try? Data(contentsOf: url, options: .alwaysMapped),
              let eocd = FastZipArchive.findEndOfCentralDirectory(in: data),
              let entries = try? FastZipArchive.readCentralDirectory(from: data, eocd: eocd)
        else { return nil }

        let filenames = entries.map(\.filename)
        // Prefer top-level Payload/*.app/Info.plist for metadata + family inference.
        // (Nested Watch companions inside phone IPAs must not flip the package to .watch.)
        let topLevelPath = filenames.first(where: { name in
            let parts = name.split(separator: "/")
            return parts.count == 3
                && parts[0] == "Payload"
                && parts[1].hasSuffix(".app")
                && parts[2] == "Info.plist"
        })
        guard let topLevelPath,
              let infoEntry = entries.first(where: { $0.filename == topLevelPath }),
              let infoData = try? FastZipArchive.extractSingleEntry(from: data, entry: infoEntry),
              let info = try? PropertyListSerialization.propertyList(
                from: infoData, format: nil
              ) as? [String: Any]
        else { return nil }

        var platforms: [String] = []
        if let supported = info["CFBundleSupportedPlatforms"] as? [String] {
            platforms.append(contentsOf: supported)
        }
        if let dt = info["DTPlatformName"] as? String, !dt.isEmpty {
            platforms.append(dt)
        }

        let bundleIdentifier = info["CFBundleIdentifier"] as? String ?? ""
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String)
            ?? (info["CFBundleVersion"] as? String)
            ?? ""

        let appPrefix = String(infoEntry.filename.dropLast("Info.plist".count))
        let iconPNG = IPAIconExtractor.iconPNG(
            from: data,
            entries: entries,
            infoPlist: info,
            appPrefix: appPrefix
        )

        return IPAMetadata(
            appName: name,
            bundleIdentifier: bundleIdentifier,
            version: version,
            iconPNG: iconPNG,
            supportedPlatforms: platforms
        )
    }
}

enum DecryptInboxError: LocalizedError {
    case notIPA
    case copyFailed(String)
    case duplicate

    var errorDescription: String? {
        switch self {
        case .notIPA: return "decrypt_err_not_ipa".localized
        case .copyFailed(let detail): return "decrypt_err_copy".localized + " (\(detail))"
        case .duplicate: return "decrypt_dup_skipped".localized
        }
    }
}

@MainActor
final class DecryptJob: ObservableObject, Identifiable {
    let id = UUID()
    let url: URL
    let createdAt: Date
    let size: Int64
    let metadata: IPAMetadata

    @Published var state: DecryptJobState = .ready
    @Published var message: String?
    @Published var outputURL: URL?
    @Published var outputSize: Int64 = 0
    @Published private(set) var failedPaths: [String] = []

    let log = DecryptLog()

    init(url: URL, size: Int64, metadata: IPAMetadata, createdAt: Date = Date()) {
        self.url = url
        self.size = size
        self.metadata = metadata
        self.createdAt = createdAt
    }

    var displayName: String {
        metadata.appName.isEmpty ? url.deletingPathExtension().lastPathComponent : metadata.appName
    }

    var subtitle: String {
        var parts: [String] = []
        if !metadata.version.isEmpty { parts.append(metadata.version) }
        if !metadata.bundleIdentifier.isEmpty { parts.append(metadata.bundleIdentifier) }
        if size > 0 { parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        return parts.joined(separator: " · ")
    }

    var fileName: String {
        url.lastPathComponent
    }

    var outputSizeText: String? {
        guard outputSize > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: outputSize, countStyle: .file)
    }

    func resetFailures() {
        failedPaths = []
    }

    func recordFailure(_ path: String) {
        guard !failedPaths.contains(path) else { return }
        failedPaths.append(path)
    }
}

@MainActor
final class DecryptInboxStore: ObservableObject {
    static let shared = DecryptInboxStore()

    @Published private(set) var jobs: [DecryptJob] = []
    @Published private(set) var isImporting = false
    /// For the decrypt-failure alert: app name + reason
    @Published var failureAlert: String?

    private let fileManager = FileManager.default
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    var inboxURL: URL {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("DecryptInbox", isDirectory: true)
    }

    private var outputURL: URL {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Decrypted", isDirectory: true)
    }

    var readyCount: Int {
        jobs.filter { $0.state == .ready }.count
    }

    private init() {
        try? fileManager.createDirectory(at: inboxURL, withIntermediateDirectories: true)
        reload()
        if ProcessInfo.processInfo.arguments.contains("--fp-selftest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, let job = self.jobs.first(where: { $0.state == .ready }) else { return }
                self.start(job)
            }
        }
    }

    func reload() {
        let contents = (try? fileManager.contentsOfDirectory(
            at: inboxURL,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let urls = contents.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "ipa" || ext == "pkg"
        }
        let paths = Set(urls.map { $0.standardizedFileURL.path })

        jobs.removeAll { !paths.contains($0.url.standardizedFileURL.path) }

        var added: [DecryptJob] = []
        for url in urls where !jobs.contains(where: { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let isPkg = url.pathExtension.lowercased() == "pkg"
            let metadata = IPAMetadata.read(at: url)
                ?? IPAMetadata(
                    appName: url.deletingPathExtension().lastPathComponent,
                    bundleIdentifier: "",
                    version: "",
                    iconPNG: nil,
                    supportedPlatforms: isPkg ? ["MacOS"] : []
                )
            let job = DecryptJob(
                url: url,
                size: size,
                metadata: metadata,
                createdAt: values?.creationDate ?? Date.distantPast
            )
            if let existing = existingOutput(for: url) {
                job.state = .completed
                job.outputURL = existing
            }
            added.append(job)
        }
        if !added.isEmpty {
            jobs.append(contentsOf: added)
            sortJobs()
        }
    }

    @discardableResult
    func importIPAs(from sources: [URL]) async -> [String] {
        guard !sources.isEmpty else { return [] }
        isImporting = true
        defer { isImporting = false }

        var failures: [String] = []
        for source in sources {
            do {
                let job = try await importIPA(from: source)
                // Reusing a Library-path job must not insert a second inbox row.
                if !jobs.contains(where: { $0.id == job.id }) {
                    jobs.insert(job, at: 0)
                    SoundEffects.play(.rise)
                }
                pump()
            } catch {
                failures.append("\(source.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        return failures
    }

    private func importIPA(from source: URL) async throws -> DecryptJob {
        let ext = source.pathExtension.lowercased()
        guard ext == "ipa" || ext == "pkg" || ext == "zip" else {
            throw DecryptInboxError.notIPA
        }
        var name = source.lastPathComponent
        if ext.isEmpty {
            name += ".ipa"
        } else if !name.lowercased().hasSuffix(".\(ext)") {
            name += ".\(ext)"
        }

        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .standardizedFileURL.path
        let sourcePath = source.standardizedFileURL.path
        // Library / already-local Documents IPA: decrypt in place (or hardlink) — avoid a second full copy.
        let alreadyLocal = sourcePath.hasPrefix(docs + "/")
        let destination: URL
        if alreadyLocal {
            destination = source.standardizedFileURL
        } else {
            destination = uniqueDestination(for: name)
            do {
                try await Task.detached(priority: .userInitiated) { [destination] in
                    try FileManager.default.createDirectory(
                        at: destination.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try? FileManager.default.removeItem(at: destination)
                    }
                    // Prefer hardlink when same volume; fall back to copy for security-scoped imports.
                    do {
                        try FileManager.default.linkItem(at: source, to: destination)
                    } catch {
                        try FileManager.default.copyItem(at: source, to: destination)
                    }
                }.value
            } catch {
                try? fileManager.removeItem(at: destination)
                throw DecryptInboxError.copyFailed(error.localizedDescription)
            }
        }

        let metadata = await Task.detached(priority: .userInitiated) {
            IPAMetadata.read(at: destination)
        }.value

        guard let metadata else {
            if !alreadyLocal { try? fileManager.removeItem(at: destination) }
            throw DecryptInboxError.notIPA
        }

        let size = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)

        if let existing = jobs.first(where: {
            $0.url.standardizedFileURL.path == destination.path
        }) {
            return existing
        }

        let isDuplicate = jobs.contains { existing in
            existing.metadata.bundleIdentifier == metadata.bundleIdentifier
                && existing.metadata.version == metadata.version
                && existing.size == size
                && existing.url.standardizedFileURL.path != destination.path
        }
        if isDuplicate {
            if !alreadyLocal { try? fileManager.removeItem(at: destination) }
            throw DecryptInboxError.duplicate
        }

        let job = DecryptJob(url: destination, size: size, metadata: metadata)
        if let existing = existingOutput(for: destination) {
            job.state = .completed
            job.outputURL = existing
        }
        return job
    }

    func start(_ job: DecryptJob) {
        guard job.state != .running, job.state != .importing else { return }
        if job.state.isFinished {
            job.state = .ready
            job.message = nil
            job.outputURL = nil
            job.log.reset(title: "INIT")
        }
        if DecryptCoordinator.shared.isBusy {
            pump()
        } else {
            run(job)
        }
    }

    func startAll() {
        for job in jobs where job.state.isFinished {
            job.state = .ready
            job.message = nil
            job.outputURL = nil
            job.log.reset(title: "INIT")
        }
        pump()
    }

    func cancel(_ job: DecryptJob) {
        guard job.state == .running else { return }
        DecryptCoordinator.shared.cancel()
    }

    func remove(_ job: DecryptJob) {
        if job.state == .running { DecryptCoordinator.shared.cancel() }
        try? fileManager.removeItem(at: job.url)
        jobs.removeAll { $0.id == job.id }
        pump()
    }

    func clearFinished() {
        for job in jobs where job.state.isFinished {
            try? fileManager.removeItem(at: job.url)
        }
        jobs.removeAll { $0.state.isFinished }
    }

    private func pump() {
        guard !DecryptCoordinator.shared.isBusy else { return }
        guard let next = jobs
            .filter({ $0.state == .ready })
            .min(by: { $0.createdAt < $1.createdAt }) else { return }
        run(next)
    }

    private func run(_ job: DecryptJob) {
        SoundEffects.play(.press)
        let token = DecryptCoordinator.shared.begin(requestID: job.id)
        job.state = .running
        job.message = nil
        job.outputURL = nil
        job.log.reset(title: "INIT")
        job.log.isExpanded = true
        job.resetFailures()

        DecryptActivityManager.shared.start(
            key: IslandTaskKey.decrypt(job.id),
            title: job.displayName,
            step: "preparing".localized
        )

        beginBackgroundAssertion()

        // Mac Store packages: hand-rolled StoreAgent unwrap (dpInfo), never FairPlay zip extract.
        if job.metadata.inferredDeviceFamily == .mac
            || MacPackageDecryptor.shouldUseStoreAgentUnwrap(
                url: job.url,
                deviceFamily: job.metadata.inferredDeviceFamily
            ) {
            runViaMacUnwrap(job, token: token)
            return
        }

        // Prefer AppStoreCTL only for phone/pad packages it can install on this device.
        // TV / Watch / Vision acquisitions must FairPlay-mremap the CDN IPA (CTL can't install them).
        if AppStoreCtl.shared.isPreferred,
           job.metadata.supportsAppStoreCtl,
           !job.metadata.bundleIdentifier.isEmpty {
            runViaAppStoreCtl(job, token: token)
            return
        }

        // Non-phone/pad packages: always allow FairPlay even when CTL prefer is on.
        let bypassCtl = !job.metadata.supportsAppStoreCtl
        if bypassCtl {
            job.log.append(
                "note   \(job.metadata.inferredDeviceFamily.displayName) package — FairPlay path (CTL cannot install)",
                level: .info
            )
        }
        runViaFairPlay(job, token: token, bypassCtlPreferGate: bypassCtl)
    }

    private func runViaMacUnwrap(_ job: DecryptJob, token: DecryptCancelToken) {
        Task { @MainActor in
            do {
                job.log.append("note   Mac package — hand-rolled StoreAgent unwrap", level: .info)
                // Resolve Store track id from bundle id when the inbox job has no adam id.
                var adamId = 0
                if !job.metadata.bundleIdentifier.isEmpty {
                    if let hit = try? await iTunesClient.shared.lookup(
                        bundleIdentifier: job.metadata.bundleIdentifier,
                        countryCode: AppStore.this.sessionStorefrontCountry,
                        deviceFamily: .mac
                    ) {
                        adamId = hit.trackId
                    }
                }
                guard adamId > 0 else {
                    throw MacPackageDecryptor.Failure.resolve(
                        "Mac unwrap needs a Store track id (sign in and ensure the Mac title is owned)"
                    )
                }
                let unwrapped = try await MacPackageDecryptJobs.unwrapLocalPackage(
                    at: job.url,
                    adamId: adamId,
                    versionId: nil
                ) { event in
                    job.log.consume(event)
                }
                job.log.finish()
                DecryptCoordinator.shared.finish(requestID: job.id)
                endBackgroundAssertion()
                if token.isCancelled {
                    job.state = .cancelled
                    job.message = "dc_err_cancelled".localized
                    SoundEffects.play(.fall)
                    DecryptActivityManager.shared.fail(
                        key: IslandTaskKey.decrypt(job.id),
                        reason: job.message ?? "",
                        cancelled: true
                    )
                } else {
                    SoundEffects.play(.success)
                    job.state = .completed
                    job.outputURL = unwrapped
                    job.outputSize = (try? FileManager.default.attributesOfItem(atPath: unwrapped.path)[.size] as? Int64) ?? 0
                    job.message = "mac_unwrap_ok".localized
                    DecryptActivityManager.shared.finish(
                        key: IslandTaskKey.decrypt(job.id),
                        detail: job.outputSizeText ?? ""
                    )
                }
                ActivityLogStore.shared.decryptFinished(
                    name: job.displayName,
                    bundleID: job.metadata.bundleIdentifier,
                    success: job.state == .completed,
                    output: job.outputURL?.path,
                    message: job.message,
                    via: "Mac · StoreAgent unwrap",
                    transcript: job.log.transcriptText,
                    extra: [
                        "input": job.url.path,
                        "input_name": job.fileName,
                        "size": "\(job.size)",
                        "adamId": "\(adamId)",
                        "state": "\(job.state)"
                    ]
                )
            } catch {
                job.log.append(error.localizedDescription, level: .failure)
                job.log.finish()
                DecryptCoordinator.shared.finish(requestID: job.id)
                endBackgroundAssertion()
                job.state = token.isCancelled ? .cancelled : .failed
                job.message = error.localizedDescription
                failureAlert = "\(job.displayName)\n\n\(error.localizedDescription)"
                SoundEffects.play(token.isCancelled ? .fall : .error)
                DecryptActivityManager.shared.fail(
                    key: IslandTaskKey.decrypt(job.id),
                    reason: job.message ?? "",
                    cancelled: job.state == .cancelled
                )
                ActivityLogStore.shared.decryptFinished(
                    name: job.displayName,
                    bundleID: job.metadata.bundleIdentifier,
                    success: false,
                    output: nil,
                    message: job.message,
                    via: "Mac · StoreAgent unwrap",
                    transcript: job.log.transcriptText,
                    extra: [
                        "input": job.url.path,
                        "input_name": job.fileName,
                        "size": "\(job.size)",
                        "state": "\(job.state)"
                    ]
                )
            }
        }
    }

    private func runViaFairPlay(
        _ job: DecryptJob,
        token: DecryptCancelToken,
        bypassCtlPreferGate: Bool
    ) {
        let family = job.metadata.inferredDeviceFamily
        Task { @MainActor in
            let record = await DecryptService.decryptFull(
                ipaPath: job.url.path,
                cancelToken: token,
                bypassCtlPreferGate: bypassCtlPreferGate,
                deviceFamily: family,
                onEvent: { event in
                    job.log.consume(event)
                    if case .phase(let phase) = event {
                        Task { @MainActor in
                            DecryptActivityManager.shared.update(
                                key: IslandTaskKey.decrypt(job.id),
                                step: phase
                            )
                        }
                    }
                    if case .entry(let relativePath, let status, _) = event, status < 0 {
                        Task { @MainActor in job.recordFailure(relativePath) }
                    }
                }
            )
            job.log.finish()
            DecryptCoordinator.shared.finish(requestID: job.id)
            endBackgroundAssertion()

            if token.isCancelled {
                job.state = .cancelled
                job.message = "dc_err_cancelled".localized
                SoundEffects.play(.fall)
            } else if record.status == .completed {
                SoundEffects.play(.success)
                job.state = .completed
                if let path = record.outputPath {
                    job.outputURL = URL(fileURLWithPath: path)
                    job.outputSize = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
                }
                job.message = record.message
            } else if AppStoreCtlError.looksLikeFairPlayENOMEM(record.message),
                      job.metadata.supportsAppStoreCtl,
                      !job.metadata.bundleIdentifier.isEmpty,
                      !bypassCtlPreferGate,
                      EnvironmentDetector.shared.isJailbroken {
                // FairPlay ENOMEM on JB → AppStoreCTL install/export (phone/pad only).
                job.log.append("note   FairPlay ENOMEM — switching to AppStoreCTL", level: .warning)
                DecryptActivityManager.shared.update(
                    key: IslandTaskKey.decrypt(job.id),
                    step: "AppStoreCTL"
                )
                runViaAppStoreCtl(job, token: token)
                return
            } else {
                job.state = .failed
                var reason = record.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                // Clarify TV/Watch/Vision FairPlay failures vs phone CTL path.
                if !job.metadata.supportsAppStoreCtl {
                    let hint = String(
                        format: "dc_err_family_fairplay".localized,
                        job.metadata.inferredDeviceFamily.displayName
                    )
                    if reason.isEmpty {
                        reason = hint
                    } else if !reason.localizedCaseInsensitiveContains(job.metadata.inferredDeviceFamily.displayName) {
                        reason = "\(reason)\n\n\(hint)"
                    }
                    job.log.append(hint, level: .warning)
                }
                job.message = reason.isEmpty ? record.message : reason
                failureAlert = reason.isEmpty
                    ? job.displayName
                    : "\(job.displayName)\n\n\(reason)"
                SoundEffects.play(.error)
            }

            if job.state == .completed {
                // Clear any on-device App Store copy of this bundle so Sign → Install can replace it.
                if !job.metadata.bundleIdentifier.isEmpty {
                    await PostDecryptStoreCleanup.removeStoreApp(
                        bundleID: job.metadata.bundleIdentifier,
                        displayName: job.displayName,
                        via: "FairPlay",
                        force: false,
                        log: job.log
                    )
                }
                DecryptActivityManager.shared.finish(
                    key: IslandTaskKey.decrypt(job.id),
                    detail: job.outputSizeText ?? ""
                )
            } else {
                DecryptActivityManager.shared.fail(
                    key: IslandTaskKey.decrypt(job.id),
                    reason: job.message ?? "",
                    cancelled: job.state == .cancelled
                )
            }

            ActivityLogStore.shared.decryptFinished(
                name: job.displayName,
                bundleID: job.metadata.bundleIdentifier,
                success: job.state == .completed,
                output: job.outputURL?.path ?? job.outputURL?.lastPathComponent,
                message: job.message,
                via: "FairPlay",
                transcript: job.log.transcriptText,
                extra: [
                    "input": job.url.path,
                    "input_name": job.fileName,
                    "size": "\(job.size)",
                    "output_size": "\(job.outputSize)",
                    "failed_paths": job.failedPaths.joined(separator: "\n"),
                    "state": "\(job.state)"
                ]
            )

            pump()
        }
    }

    /// Install + export via appstorectl for inbox jobs when Prefer AppStoreCTL is on.
    private func runViaAppStoreCtl(_ job: DecryptJob, token: DecryptCancelToken) {
        job.log.reset(title: "APPSTORECTL")
        job.log.append("▸ INSTALL  \(job.metadata.bundleIdentifier)")
        DecryptActivityManager.shared.update(
            key: IslandTaskKey.decrypt(job.id),
            step: "AppStoreCTL"
        )

        let request = AppStoreCtl.InstallRequest(
            bundleID: job.metadata.bundleIdentifier,
            adamID: nil,
            displayName: job.displayName,
            outputDirectory: DecryptedFilesView.folderURL
        )

        Task { @MainActor in
            do {
                AppStoreCtl.shared.refresh()
                let url = try await AppStoreCtl.shared.installAndExport(
                    request,
                    onLine: { [weak job] line in
                        Task { @MainActor in
                            job?.log.append(line)
                        }
                    },
                    onSpawnBlocked: { [weak job] _ in
                        Task { @MainActor in
                            job?.message = "appstorectl_waiting_newterm".localized
                        }
                    }
                )
                guard !token.isCancelled else {
                    job.state = .cancelled
                    job.message = "dc_err_cancelled".localized
                    job.log.append("▸ CANCEL", level: .warning)
                    job.log.finish()
                    DecryptCoordinator.shared.finish(requestID: job.id)
                    endBackgroundAssertion()
                    DecryptActivityManager.shared.fail(
                        key: IslandTaskKey.decrypt(job.id),
                        reason: job.message ?? "",
                        cancelled: true
                    )
                    SoundEffects.play(.fall)
                    pump()
                    return
                }
                job.outputURL = url
                job.outputSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
                job.state = .completed
                job.message = url.lastPathComponent
                job.log.append("▸ DONE  \(url.lastPathComponent)", level: .success)
                await PostDecryptStoreCleanup.removeStoreApp(
                    bundleID: job.metadata.bundleIdentifier,
                    displayName: job.displayName,
                    via: "AppStoreCTL",
                    force: true,
                    log: job.log
                )
                job.log.finish()
                DecryptCoordinator.shared.finish(requestID: job.id)
                endBackgroundAssertion()
                DecryptActivityManager.shared.finish(
                    key: IslandTaskKey.decrypt(job.id),
                    detail: job.outputSizeText ?? ""
                )
                ActivityLogStore.shared.decryptFinished(
                    name: job.displayName,
                    bundleID: job.metadata.bundleIdentifier,
                    success: true,
                    output: url.path,
                    message: "appstorectl install + export",
                    via: "AppStoreCTL",
                    transcript: job.log.transcriptText,
                    extra: [
                        "input": job.url.path,
                        "input_name": job.fileName,
                        "output_name": url.lastPathComponent
                    ]
                )
                NotificationCenter.default.post(name: NSNotification.Name("DecryptedFilesChanged"), object: nil)
                SoundEffects.play(.success)
            } catch let ctl as AppStoreCtlError where ctl.allowsFairPlayFallback {
                // CTL spawn EPERM / missing deps — FairPlay mremap on the inbox IPA.
                job.log.append("▸ FAIL  \(ctl.localizedDescription)", level: .failure)
                job.log.append("note   falling back to FairPlay on inbox IPA", level: .warning)
                DecryptActivityManager.shared.update(
                    key: IslandTaskKey.decrypt(job.id),
                    step: "FairPlay"
                )
                runViaFairPlay(job, token: token, bypassCtlPreferGate: true)
                return
            } catch {
                job.state = .failed
                job.message = error.localizedDescription
                job.log.append("▸ FAIL  \(error.localizedDescription)", level: .failure)
                job.log.finish()
                DecryptCoordinator.shared.finish(requestID: job.id)
                endBackgroundAssertion()
                failureAlert = "\(job.displayName)\n\n\(error.localizedDescription)"
                DecryptActivityManager.shared.fail(
                    key: IslandTaskKey.decrypt(job.id),
                    reason: job.message ?? "",
                    cancelled: false
                )
                ActivityLogStore.shared.decryptFinished(
                    name: job.displayName,
                    bundleID: job.metadata.bundleIdentifier,
                    success: false,
                    output: nil,
                    message: error.localizedDescription,
                    via: "AppStoreCTL",
                    transcript: job.log.transcriptText,
                    extra: [
                        "input": job.url.path,
                        "error": error.localizedDescription
                    ]
                )
                SoundEffects.play(.error)
            }
            pump()
        }
    }

    private func beginBackgroundAssertion() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "decrypt-inbox") { [weak self] in
            Task { @MainActor in self?.endBackgroundAssertion() }
        }
    }

    private func endBackgroundAssertion() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func sortJobs() {
        jobs.sort { $0.createdAt > $1.createdAt }
    }

    private func existingOutput(for source: URL) -> URL? {
        let stem = source.deletingPathExtension().lastPathComponent
        for suffix in ["-decrypted.ipa", "-PARTIAL.ipa", "-decrypted.pkg"] {
            let candidate = outputURL.appendingPathComponent(stem + suffix)
            if fileManager.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    private func uniqueDestination(for name: String) -> URL {
        var candidate = inboxURL.appendingPathComponent(name)
        var index = 2
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = inboxURL.appendingPathComponent("\(base)-\(index).\(ext)")
            index += 1
        }
        return candidate
    }
}
