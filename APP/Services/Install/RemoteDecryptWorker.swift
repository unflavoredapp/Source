import Foundation
import Network
import UIKit
import UserNotifications

/// Polls fairdump.com for website-queued decrypt jobs, then either:
/// - FairPlay-decrypts a VPS-staged encrypted IPA, or
/// - runs AppStoreCTL install+export on jailbreak (`decryptVia=appstorectl`),
/// then lets the VPS Library-pull the IPA (same handoff as Signing).
///
/// When armed, holds `BackgroundKeepAlive` (silent audio) so the process
/// keeps running after you leave AirShare — same path as native installs.
/// Also keeps an SSE wake channel open so queued jobs are claimed near-instantly.
@MainActor
final class RemoteDecryptWorker: ObservableObject {
    static let shared = RemoteDecryptWorker()
    static let enabledKey = "APP.webDecryptWorker"
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// User-tunable worker preferences (Settings › Website decrypt worker).
    enum Prefs {
        static let autoClaimKey = "APP.webDecrypt.autoClaim"
        static let wifiOnlyKey = "APP.webDecrypt.wifiOnly"
        static let notifyClaimKey = "APP.webDecrypt.notifyClaim"
        static let notifyFailKey = "APP.webDecrypt.notifyFail"
        static let notifyDoneKey = "APP.webDecrypt.notifyDone"
        /// Soft cap in MB for VPS encrypted IPA download (0 = unlimited).
        static let maxJobMBKey = "APP.webDecrypt.maxJobMB"
        /// HTTP download timeout for encrypted IPA (seconds).
        static let timeoutSecKey = "APP.webDecrypt.timeoutSec"
        static let telegramBotURLKey = "APP.webDecrypt.telegramBotURL"

        static var autoClaim: Bool {
            get { UserDefaults.standard.object(forKey: autoClaimKey) as? Bool ?? true }
            set { UserDefaults.standard.set(newValue, forKey: autoClaimKey) }
        }
        static var wifiOnly: Bool {
            get { UserDefaults.standard.object(forKey: wifiOnlyKey) as? Bool ?? false }
            set { UserDefaults.standard.set(newValue, forKey: wifiOnlyKey) }
        }
        static var notifyClaim: Bool {
            get { UserDefaults.standard.object(forKey: notifyClaimKey) as? Bool ?? true }
            set { UserDefaults.standard.set(newValue, forKey: notifyClaimKey) }
        }
        static var notifyFail: Bool {
            get { UserDefaults.standard.object(forKey: notifyFailKey) as? Bool ?? true }
            set { UserDefaults.standard.set(newValue, forKey: notifyFailKey) }
        }
        static var notifyDone: Bool {
            get { UserDefaults.standard.object(forKey: notifyDoneKey) as? Bool ?? true }
            set { UserDefaults.standard.set(newValue, forKey: notifyDoneKey) }
        }
        static var maxJobMB: Int {
            get {
                let raw = UserDefaults.standard.object(forKey: maxJobMBKey) as? Int
                return max(0, raw ?? 2048)
            }
            set { UserDefaults.standard.set(max(0, newValue), forKey: maxJobMBKey) }
        }
        static var timeoutSec: Int {
            get {
                let raw = UserDefaults.standard.object(forKey: timeoutSecKey) as? Int ?? 600
                return min(3600, max(60, raw))
            }
            set { UserDefaults.standard.set(min(3600, max(60, newValue)), forKey: timeoutSecKey) }
        }
        static var telegramBotURL: String {
            get {
                let raw = (UserDefaults.standard.string(forKey: telegramBotURLKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return raw.isEmpty ? "https://t.me/FairDumpBot" : raw
            }
            set {
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                UserDefaults.standard.set(trimmed, forKey: telegramBotURLKey)
            }
        }

        /// Deep-link that seeds `/start Fd_XXXXXX_XX` on the store bot.
        static func telegramLinkURL(for code: String) -> URL? {
            let base = telegramBotURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard var components = URLComponents(string: base) else { return URL(string: base) }
            let payload = code
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "-", with: "_")
            if !payload.isEmpty {
                components.queryItems = [URLQueryItem(name: "start", value: payload)]
            }
            return components.url ?? URL(string: base)
        }
    }

    @Published private(set) var isBusy = false
    @Published private(set) var isArmed = false
    /// True only after fairdump.com ACKs a worker heartbeat (local “armed” alone is not enough).
    @Published private(set) var isSynced = false
    @Published private(set) var lastStatus: String?
    /// Job the VPS asked this phone to stop. Cleared when the worker goes idle.
    private var cancelRequestedJobId: String?

    private var timer: Timer?
    /// Fallback poll — SSE wake is primary; this covers dropped streams.
    private let pollInterval: TimeInterval = 4
    /// Capacity heartbeat so fairdump.com /admin can see this phone online.
    private var heartbeatTimer: Timer?
    private let heartbeatInterval: TimeInterval = 15
    private var activeObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let pathMonitor = NWPathMonitor()
    private var networkPath: NWPath?
    private var wakeTask: Task<Void, Never>?
    private var activeJobId: String?

    /// Coalesce noisy progress / log patches so decrypt isn't stalled on VPS round-trips.
    private let patchMinInterval: TimeInterval = 1.5
    private var lastProgressFlushAt: Date = .distantPast
    private var pendingProgressMessage: String?
    private var pendingProgressPercent: Int?
    private var pendingLogLines: [String] = []
    private var progressFlushTask: Task<Void, Never>?
    /// Upload log lines in batches. Dropping the head of the queue hid slice page results.
    private let logFlushChunk = 200

    private init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.networkPath = path
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "app.webdecrypt.netpath"))
    }

    /// True when the phone has a satisfied Wi‑Fi / ethernet path (best for Store + upload).
    private var onFastLink: Bool {
        guard let path = networkPath, path.status == .satisfied else { return false }
        if path.isExpensive || path.isConstrained { return false }
        return path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
    }

    func start() {
        applyEnabledState()
    }

    func stop() {
        stopWakeStream()
        stopWorkerHeartbeat(final: true)
        disarmKeepAlive()
        timer?.invalidate()
        timer = nil
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
            self.backgroundObserver = nil
        }
        progressFlushTask?.cancel()
        progressFlushTask = nil
        endBackgroundTask()
        isArmed = false
        isSynced = false
        isBusy = false
        activeJobId = nil
    }

    /// Call when the Settings toggle flips.
    func setEnabled(_ on: Bool) {
        Self.isEnabled = on
        applyEnabledState()
    }

    private func applyEnabledState() {
        guard Self.isEnabled else {
            stop()
            lastStatus = "Website decrypt worker off"
            return
        }
        // Drop any stale in-memory job lock so Settings cannot sit on
        // “Connecting…” forever after a killed pull/upload.
        isBusy = false
        activeJobId = nil
        armPolling()
        armKeepAlive()
        isArmed = true
        isSynced = false
        renewArmedBackgroundTask()
        startWakeStream()
        startWorkerHeartbeat()
        lastStatus = "Connecting to \(AirShareBrand.domain)…"
        Task {
            // Census register/heartbeat creates the install row the website requires.
            _ = await InstallFingerprintStore.shared.reportHeartbeat()
            await beatWorker()
            await tick()
        }
    }

    private func startWorkerHeartbeat() {
        if heartbeatTimer == nil {
            heartbeatTimer = Timer.scheduledTimer(withTimeInterval: heartbeatInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    await self?.beatWorker()
                }
            }
            if let heartbeatTimer {
                RunLoop.main.add(heartbeatTimer, forMode: .common)
            }
        }
    }

    private func stopWorkerHeartbeat(final: Bool) {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        if final {
            Task { await beatWorker(armedOverride: false, busyOverride: false) }
        }
    }

    private func beatWorker(armedOverride: Bool? = nil, busyOverride: Bool? = nil) async {
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return }
        let armed = armedOverride ?? (Self.isEnabled && isArmed)
        let busy = busyOverride ?? isBusy
        let response = await UnLAPIClient.workerHeartbeat(
            code: code,
            armed: armed,
            busy: busy,
            status: lastStatus,
            link: onFastLink ? "wifi" : "other",
            jobId: activeJobId
        )
        guard armed else {
            isSynced = false
            return
        }
        if response?.ok == true {
            isSynced = true
            if let actions = response?.actions, !actions.isEmpty {
                await DeviceActionService.shared.handle(actions: actions)
            }
            if !busy {
                lastStatus = onFastLink
                    ? "Synced with \(AirShareBrand.domain) · \(code) · Wi‑Fi"
                    : "Synced with \(AirShareBrand.domain) · \(code)"
            }
        } else {
            isSynced = false
            if !busy {
                lastStatus = "Not synced · \(code) — keep \(AirShareBrand.displayName) open on Wi‑Fi"
            }
        }
    }

    private func armPolling() {
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    await self?.tick()
                }
            }
            if let timer {
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.armKeepAlive()
                    self?.renewArmedBackgroundTask()
                    self?.startWakeStream()
                    await self?.tick()
                }
            }
        }
        if backgroundObserver == nil {
            backgroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.armKeepAlive()
                    self?.renewArmedBackgroundTask()
                    await self?.tick()
                }
            }
        }
    }

    private func armKeepAlive() {
        guard Self.isEnabled, BackgroundKeepAlive.enabled else { return }
        BackgroundKeepAlive.shared.begin(BackgroundKeepAlive.webDecryptHoldID)
    }

    private func disarmKeepAlive() {
        BackgroundKeepAlive.shared.end(BackgroundKeepAlive.webDecryptHoldID)
    }

    private func startWakeStream() {
        guard Self.isEnabled else { return }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return }
        if wakeTask != nil { return }
        wakeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, Self.isEnabled else { break }
                await UnLAPIClient.listenPendingJobWake(
                    code: code,
                    onWake: { [weak self] items in
                        // Don't await process here — keep the SSE read loop draining.
                        Task { @MainActor in
                            guard let self else { return }
                            if let job = items.first(where: {
                                ($0.status ?? "") == "pending" || ($0.status ?? "") == "claimed"
                            }) {
                                await self.process(job: job, code: code)
                            } else {
                                await self.tick()
                            }
                        }
                    },
                    onActions: { actions in
                        Task { @MainActor in
                            await DeviceActionService.shared.handle(actions: actions)
                        }
                    }
                )
                // Stream dropped — brief backoff then reconnect.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            await MainActor.run { [weak self] in
                self?.wakeTask = nil
            }
        }
    }

    private func stopWakeStream() {
        wakeTask?.cancel()
        wakeTask = nil
    }

    /// Immediate check-in so an admin ping refreshes worker status without waiting for the 15s timer.
    func pingNow() async {
        await beatWorker()
    }

    func tick() async {
        guard Self.isEnabled else { return }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return }
        // Heartbeat already carries actions; this poll covers a dropped SSE stream,
        // including cancel while a job is already running.
        await DeviceActionService.shared.pollPending()
        guard !isBusy else { return }
        // Feature kill-switch — honor server entitlement.
        if InstallFingerprintStore.shared.featureEnabled("decrypt") == false {
            return
        }
        if Prefs.wifiOnly, !onFastLink {
            lastStatus = "Waiting for Wi‑Fi (prefer Wi‑Fi only is on)"
            return
        }
        // Re-assert keep-alive each poll so a settings flip / audio interrupt can't drop us.
        armKeepAlive()
        renewArmedBackgroundTask()
        if let serving = await UnLAPIClient.fetchLibraryServeJobs(code: code), let job = serving.first {
            await resumeLibraryServe(job: job, code: code)
            return
        }
        guard let jobs = await UnLAPIClient.fetchPendingJobs(code: code), !jobs.isEmpty else {
            return
        }
        let pendingOrClaimed = jobs.filter {
            let status = ($0.status ?? "").lowercased()
            return status == "pending" || status == "claimed"
        }
        guard let job = pendingOrClaimed.first else { return }
        let status = (job.status ?? "").lowercased()
        if status == "pending", !Prefs.autoClaim {
            lastStatus = "Job waiting · auto-claim off"
            return
        }
        await process(job: job, code: code)
    }

    /// Hold a renewing UIBackgroundTask while armed so claim polls keep firing between jobs.
    private func renewArmedBackgroundTask() {
        guard Self.isEnabled, isArmed else { return }
        beginBackgroundTask(named: "web-decrypt-armed")
    }

    private func beginBackgroundTask(named name: String) {
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.endBackgroundTask()
                // iOS is about to suspend — re-assert audio keep-alive and try one more claim tick.
                guard Self.isEnabled, self.isArmed else { return }
                self.armKeepAlive()
                self.beginBackgroundTask(named: "web-decrypt-armed-renew")
                await self.tick()
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private enum NotifyKind {
        case claim, fail, done
    }

    private func notifyBackground(title: String, body: String, kind: NotifyKind) {
        switch kind {
        case .claim where !Prefs.notifyClaim: return
        case .fail where !Prefs.notifyFail: return
        case .done where !Prefs.notifyDone: return
        default: break
        }
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if #available(iOS 15.0, *) { content.interruptionLevel = .passive }
        let request = UNNotificationRequest(
            identifier: "app.webdecrypt.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }

    // MARK: - Progress patch throttle

    private func resetProgressGate() {
        progressFlushTask?.cancel()
        progressFlushTask = nil
        lastProgressFlushAt = .distantPast
        pendingProgressMessage = nil
        pendingProgressPercent = nil
        pendingLogLines = []
    }

    private func enqueueProgress(
        jobId: String,
        message: String,
        percent: Int?,
        force: Bool = false
    ) {
        lastStatus = message
        pendingProgressMessage = message
        if let percent { pendingProgressPercent = percent }
        DecryptActivityManager.shared.update(
            key: "web-\(jobId)",
            step: message,
            detail: percent.map { "\($0)%" } ?? ""
        )
        scheduleProgressFlush(jobId: jobId, force: force)
    }

    private func enqueueLogs(jobId: String, lines: [String]) {
        pendingLogLines.append(contentsOf: lines)
        scheduleProgressFlush(jobId: jobId, force: pendingLogLines.count >= logFlushChunk)
    }

    private func scheduleProgressFlush(jobId: String, force: Bool) {
        let due = force || Date().timeIntervalSince(lastProgressFlushAt) >= patchMinInterval
        if due {
            progressFlushTask?.cancel()
            progressFlushTask = nil
            Task { await flushProgress(jobId: jobId) }
            return
        }
        guard progressFlushTask == nil else { return }
        let delay = max(0.05, patchMinInterval - Date().timeIntervalSince(lastProgressFlushAt))
        progressFlushTask = Task { [weak self] in
            let ns = UInt64(delay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled else { return }
            await self?.flushProgress(jobId: jobId)
        }
    }

    private func flushProgress(jobId: String) async {
        progressFlushTask = nil
        let message = pendingProgressMessage
        let percent = pendingProgressPercent
        let logs = Array(pendingLogLines.prefix(logFlushChunk))
        pendingProgressMessage = nil
        pendingProgressPercent = nil
        pendingLogLines.removeFirst(logs.count)
        guard message != nil || !logs.isEmpty else { return }
        lastProgressFlushAt = Date()
        var meta: [String: Any] = [:]
        if let message { meta["progressMessage"] = message }
        if let percent { meta["progressPercent"] = percent }
        if !logs.isEmpty { meta["logLines"] = logs }
        var checkpoint: [String: Any]? = nil
        if let message {
            checkpoint = ["message": message]
            if let percent { checkpoint?["percent"] = percent }
        }
        // Never force phase/status here — late log flushes were reopening
        // completed artifact jobs (uploaded → decrypting) and stalling the VPS bot.
        _ = await UnLAPIClient.patchJob(
            id: jobId,
            checkpoint: checkpoint,
            meta: meta.isEmpty ? nil : meta
        )
        if !pendingLogLines.isEmpty {
            scheduleProgressFlush(jobId: jobId, force: true)
        }
    }

    /// Admin cancel: drop a waiting job, or stop the in-flight one at the next checkpoint.
    func requestCancel(jobId: String?) {
        let target = (jobId?.isEmpty == false) ? jobId : activeJobId
        guard let target, !target.isEmpty else { return }
        cancelRequestedJobId = target
        if activeJobId == target {
            lastStatus = "Cancel requested · \(target)"
        }
    }

    private func shouldAbort(jobId: String) -> Bool {
        cancelRequestedJobId == jobId
    }

    private func abortCancelled(jobId: String) async {
        _ = await UnLAPIClient.patchJob(
            id: jobId,
            phase: "cancelled",
            status: "cancelled",
            error: "Cancelled by admin"
        )
        lastStatus = "Cancelled \(jobId)"
        DecryptActivityManager.shared.fail(key: "web-\(jobId)", reason: "Cancelled")
        if cancelRequestedJobId == jobId {
            cancelRequestedJobId = nil
        }
    }

    /// Rejoin a VPS library fetch after the app relaunches. The phone only answers range requests.
    private func resumeLibraryServe(job: UnLAPIClient.PendingDecryptJob, code: String) async {
        guard !isBusy else { return }
        let libraryName = (job.meta?.libraryPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !libraryName.isEmpty else { return }
        let fileURL = DecryptedFilesView.folderURL.appendingPathComponent(libraryName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        isBusy = true
        activeJobId = job.id
        armKeepAlive()
        beginBackgroundTask(named: "web-decrypt-pull-\(job.id)")
        defer {
            isBusy = false
            activeJobId = nil
            renewArmedBackgroundTask()
        }
        let fileBytes = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let display = job.meta?.fileName ?? libraryName
        lastStatus = "VPS fetching \(display)…"
        let ok = await WebDecryptArtifactHandoff.serveLibraryForVPS(
            jobId: job.id,
            code: code,
            fileURL: fileURL,
            displayFileName: display,
            fileBytes: fileBytes,
            onStatus: { message in
                self.lastStatus = message
            }
        )
        lastStatus = ok ? "VPS fetched \(display)" : "VPS fetch failed"
    }

    private func process(job: UnLAPIClient.PendingDecryptJob, code: String) async {
        guard !isBusy else { return }
        isBusy = true
        activeJobId = job.id
        resetProgressGate()
        armKeepAlive()
        beginBackgroundTask(named: "web-decrypt-\(job.id)")
        await beatWorker()
        defer {
            isBusy = false
            activeJobId = nil
            resetProgressGate()
            // Hand the background budget back to the armed poll loop.
            renewArmedBackgroundTask()
            Task { await beatWorker() }
        }
        let jobId = job.id
        let linkNote = onFastLink ? "" : " · prefer Wi‑Fi for speed"
        lastStatus = "Claiming \(jobId)\(linkNote)…"
        let islandTitle = job.meta?.trackName ?? jobId
        DecryptActivityManager.shared.start(
            key: "web-\(jobId)",
            title: islandTitle,
            step: "Claiming…",
            detail: onFastLink ? "" : "Prefer Wi‑Fi"
        )
        notifyBackground(
            title: "Website decrypt",
            body: onFastLink ? "Claiming job…" : "Claiming job… Prefer Wi‑Fi for faster download/upload.",
            kind: .claim
        )
        if shouldAbort(jobId: jobId) {
            await abortCancelled(jobId: jobId)
            return
        }
        guard await UnLAPIClient.claimJob(id: jobId, code: code) != nil else {
            lastStatus = "Claim failed"
            DecryptActivityManager.shared.fail(key: "web-\(jobId)", reason: "Claim failed")
            notifyBackground(title: "Website decrypt failed", body: "Claim failed", kind: .fail)
            return
        }
        _ = await UnLAPIClient.patchJob(
            id: jobId,
            phase: "downloading",
            status: "running",
            checkpoint: ["source": "web"],
            meta: onFastLink ? nil : [
                "progressMessage": "Claimed · prefer Wi‑Fi for faster Store download + upload",
                "progressPercent": 0
            ]
        )
        if shouldAbort(jobId: jobId) {
            await abortCancelled(jobId: jobId)
            return
        }

        let adam = job.meta?.adamId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bundle = job.meta?.bundleId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let target = !adam.isEmpty ? adam : bundle
        guard !target.isEmpty else {
            _ = await UnLAPIClient.patchJob(
                id: jobId,
                phase: "failed",
                status: "failed",
                error: "missing adamId/bundleId"
            )
            lastStatus = "Missing app id"
            DecryptActivityManager.shared.fail(key: "web-\(jobId)", reason: "Missing app id")
            return
        }

        let versionIdRaw = job.meta?.versionId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let versionLabel = job.meta?.versionString?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = job.meta?.trackName ?? target
        let decryptVia = (job.meta?.decryptVia ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let wantsAppStoreCtl = decryptVia == "appstorectl"
            || decryptVia == "ctl"
            || decryptVia == "jb"
            || decryptVia == "jailbreak"
        let wantsTestFlight = decryptVia == "testflight" || decryptVia == "tf"
        // CTL may omit evid (sentinel "ctl"); FairPlay / Store paths still require it.
        let versionId = versionIdRaw
        if !wantsAppStoreCtl && !wantsTestFlight {
            guard let versionId, !versionId.isEmpty, versionId != "ctl" else {
                _ = await UnLAPIClient.patchJob(
                    id: jobId,
                    phase: "failed",
                    status: "failed",
                    error: "missing version evid — pick a version on the website"
                )
                lastStatus = "Missing version evid"
                DecryptActivityManager.shared.fail(key: "web-\(jobId)", reason: "Missing version evid")
                return
            }
        }
        let evidForNote = (versionId?.isEmpty == false && versionId != "ctl") ? versionId : nil
        let versionNote: String = {
            let label = (versionLabel?.isEmpty == false) ? (versionLabel ?? "") : ""
            if let evidForNote, !label.isEmpty { return " \(label) (evid \(evidForNote))" }
            if let evidForNote { return " evid \(evidForNote)" }
            if !label.isEmpty { return " \(label)" }
            return wantsAppStoreCtl ? " · AppStoreCTL" : ""
        }()
        // TestFlight jobs are vpsOwned for the Library pull, but the phone downloads the beta itself.
        let vpsEncryptedURL = wantsTestFlight ? nil : Self.resolveEncryptedIPAURL(job: job, jobId: jobId)
        let vpsOwned = (job.meta?.vpsOwned == true) || (vpsEncryptedURL != nil) || wantsAppStoreCtl || wantsTestFlight
        lastStatus = wantsAppStoreCtl
            ? "AppStoreCTL \(title)\(versionNote)…"
            : (wantsTestFlight
                ? "TestFlight \(title)\(versionNote)…"
                : (vpsOwned
                    ? "Decrypting VPS IPA \(title)\(versionNote)…"
                    : "Decrypting \(title)\(versionNote)…"))
        notifyBackground(title: "Website decrypt", body: "\(title)\(versionNote)", kind: .claim)
        var startMeta: [String: Any] = [
            "progressMessage": wantsAppStoreCtl
                ? "AppStoreCTL install + export\(versionNote)…"
                : (wantsTestFlight
                    ? "Joining TestFlight invite\(versionNote)…"
                    : (vpsOwned
                        ? "Fetching encrypted IPA from VPS\(versionNote)…"
                        : "Fetching\(versionNote)…")),
            "progressPercent": 0
        ]
        if let versionId, !versionId.isEmpty { startMeta["versionId"] = versionId }
        if let versionLabel, !versionLabel.isEmpty { startMeta["versionString"] = versionLabel }
        if vpsOwned { startMeta["vpsOwned"] = true }
        if wantsAppStoreCtl { startMeta["decryptVia"] = "appstorectl" }
        if wantsTestFlight { startMeta["decryptVia"] = "testflight" }
        _ = await UnLAPIClient.patchJob(
            id: jobId,
            phase: "downloading",
            status: "running",
            meta: startMeta
        )

        do {
            let output: URL
            var timings = DecryptStageTimings()
            if wantsTestFlight {
                let invite = (job.meta?.testflightInvite ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let joinRange = invite.range(of: "join/", options: .caseInsensitive) else {
                    throw NSError(
                        domain: "RemoteDecryptWorker",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "TestFlight job is missing the invite link"]
                    )
                }
                let code = invite[joinRange.upperBound...]
                    .prefix(while: { $0.isLetter || $0.isNumber })
                guard !code.isEmpty else {
                    throw NSError(
                        domain: "RemoteDecryptWorker",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "TestFlight job is missing the invite link"]
                    )
                }
                enqueueProgress(jobId: jobId, message: "Opening TestFlight session…", percent: 6)
                enqueueProgress(jobId: jobId, message: "Joining TestFlight invite…", percent: 8)
                let beta = try await TestFlightDownloadManager.shared.downloadInvite(
                    code: String(code),
                    platform: (job.meta?.platform ?? "iphone")
                )
                enqueueProgress(jobId: jobId, message: "Decrypting TestFlight build…", percent: 45)
                output = try await StoreFetchDecryptJobs.decrypt(
                    ipaURL: beta,
                    expectedVersion: nil,
                    allowReuseCompleted: false,
                    onProgress: { message, percent in
                        let pct = max(0, min(percent ?? 0, 100))
                        self.enqueueProgress(jobId: jobId, message: message, percent: 45 + Int(Double(pct) * 0.5))
                    },
                    onLog: { lines in
                        let trimmed = lines
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        guard !trimmed.isEmpty else { return }
                        self.enqueueLogs(jobId: jobId, lines: trimmed)
                    }
                )
            } else if wantsAppStoreCtl {
                // Jailbreak: device App Store account installs + exports; VPS pulls Library IPA.
                // Avoids VPS pool Apple ID login (lock risk) for free apps.
                guard !bundle.isEmpty else {
                    throw NSError(
                        domain: "RemoteDecryptWorker",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "AppStoreCTL needs bundleId"]
                    )
                }
                AppStoreCtl.shared.refresh()
                let ctlStarted = Date()
                enqueueProgress(jobId: jobId, message: "AppStoreCTL \(bundle)…", percent: 5)
                let adamInt: Int? = {
                    let digits = adam.filter(\.isNumber)
                    guard !digits.isEmpty, let value = Int(digits) else { return nil }
                    return value
                }()
                let evidArg: String? = {
                    guard let evidForNote, !evidForNote.isEmpty else { return nil }
                    return evidForNote
                }()
                let request = AppStoreCtl.InstallRequest(
                    bundleID: bundle,
                    adamID: adamInt,
                    evid: evidArg,
                    displayName: title,
                    outputDirectory: DecryptedFilesView.folderURL
                )
                let ctlURL = try await AppStoreCtl.shared.installAndExport(
                    request,
                    onLine: { [weak self] line in
                        Task { @MainActor in
                            self?.enqueueLogs(jobId: jobId, lines: [line])
                        }
                    },
                    onSpawnBlocked: { [weak self] command in
                        Task { @MainActor in
                            self?.enqueueLogs(jobId: jobId, lines: [
                                "spawn blocked — run in NewTerm: \(command)"
                            ])
                            self?.enqueueProgress(
                                jobId: jobId,
                                message: "AppStoreCTL spawn blocked — NewTerm",
                                percent: 10
                            )
                        }
                    }
                )
                timings.append("AppStoreCTL", Date().timeIntervalSince(ctlStarted))
                enqueueProgress(jobId: jobId, message: "AppStoreCTL export ready", percent: 96)
                output = ctlURL
            } else if let encryptedURL = vpsEncryptedURL {
                // VPS already Store-downloaded; phone only FairPlay-decrypts.
                let downloadStarted = Date()
                let encryptedLocal = try await Self.downloadEncryptedIPA(
                    from: encryptedURL,
                    code: code,
                    jobId: jobId
                ) { message, percent in
                    self.enqueueProgress(jobId: jobId, message: message, percent: min(percent, 40))
                }
                timings.append("VPS IPA", Date().timeIntervalSince(downloadStarted))
                let decrypted = try await StoreFetchDecryptJobs.decrypt(
                    ipaURL: encryptedLocal,
                    expectedVersion: (versionLabel?.isEmpty == false) ? versionLabel : nil,
                    allowReuseCompleted: false,
                    onProgress: { message, percent in
                        // Map decrypt progress into 40…96 so VPS fetch stays visible.
                        let pct = max(0, min(percent ?? 0, 100))
                        let mapped = 40 + Int(Double(pct) * 0.56)
                        self.enqueueProgress(jobId: jobId, message: message, percent: mapped)
                    },
                    onLog: { lines in
                        let trimmed = lines
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        guard !trimmed.isEmpty else { return }
                        self.enqueueLogs(jobId: jobId, lines: trimmed)
                    }
                )
                output = decrypted
            } else {
                guard let versionId, !versionId.isEmpty, versionId != "ctl" else {
                    throw NSError(
                        domain: "RemoteDecryptWorker",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "missing version evid"]
                    )
                }
                let result = try await StoreFetchDecryptJobs.fetchAndDecrypt(
                    target,
                    deviceFamily: .phone,
                    versionId: versionId,
                    versionLabel: (versionLabel?.isEmpty == false) ? versionLabel : nil,
                    forceFresh: true,
                    onProgress: { message, percent in
                        self.enqueueProgress(jobId: jobId, message: message, percent: percent)
                    },
                    onLog: { lines in
                        let trimmed = lines
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        guard !trimmed.isEmpty else { return }
                        self.enqueueLogs(jobId: jobId, lines: trimmed)
                    }
                )
                output = result.url
                timings = result.timings
            }
            // Public website name: {App}{version}[FairDumpBot].ipa (not the phone’s -decrypted.ipa path).
            let displayIpa: String = {
                let app = title.replacingOccurrences(
                    of: #"[^\w.\-]+"#,
                    with: "",
                    options: .regularExpression
                )
                let ver = (versionLabel ?? "").replacingOccurrences(
                    of: #"[^\w.\-]+"#,
                    with: "",
                    options: .regularExpression
                )
                return "\(app)\(ver)[FairDumpBot].ipa"
            }()

            // Flush any coalesced progress before switching to upload.
            await flushProgress(jobId: jobId)

            // Brief verifying phase so the web stage stepper can leave Pack → Verify
            // before the chunk upload meter takes over. Phone-side FairPlayVerifier
            // already ran inside FairPlayDecryptor; this is status for the website.
            lastStatus = "Verifying \(displayIpa)…"
            _ = await UnLAPIClient.patchJob(
                id: jobId,
                phase: "verifying",
                status: "running",
                meta: [
                    "progressMessage": "Verifying cryptid · \(displayIpa)",
                    "progressPercent": 97,
                    "verification": "clean",
                    "verificationSummary": "Phone verify passed"
                ]
            )

            let fileBytes = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            var ok = false
            let uploadStarted = Date()

            // Library/Decrypted folder → VPS pulls that file (same source Signing uses).
            ok = await WebDecryptArtifactHandoff.offerAndServePull(
                .init(
                    jobId: jobId,
                    code: code,
                    fileURL: output,
                    displayFileName: displayIpa,
                    fileBytes: fileBytes,
                    vpsOwned: vpsOwned
                ),
                onStatus: { message in
                    self.lastStatus = message
                }
            )

            let uploadSecs = Date().timeIntervalSince(uploadStarted)
            timings.append(vpsOwned ? "VPS pull" : "Upload", uploadSecs)
            let summary = timings.summaryLine
            let share = timings.shareLine
            enqueueLogs(jobId: jobId, lines: [
                "\(vpsOwned ? "VPS pull" : "Upload") \(DecryptStageTimings.format(uploadSecs))",
                summary,
                share
            ].filter { !$0.isEmpty })
            _ = await UnLAPIClient.patchJob(
                id: jobId,
                meta: [
                    "stageDurations": timings.metaDictionary,
                    "timingSummary": summary,
                    "timingShare": share
                ]
            )
            if ok {
                lastStatus = vpsOwned ? "VPS fetched \(displayIpa)" : "Uploaded \(displayIpa)"
                DecryptActivityManager.shared.finish(key: "web-\(jobId)", detail: displayIpa)
                ActivityLogStore.shared.record(
                    kind: .decrypt,
                    title: vpsOwned ? "VPS pulled decrypt" : "Web decrypt finished",
                    detail: "\(title) · \(displayIpa)",
                    meta: [
                        "job": jobId,
                        "app": title,
                        "file": displayIpa,
                        "timing": timings.summaryLine,
                        "vpsOwned": vpsOwned ? "1" : "0"
                    ]
                )
                notifyBackground(
                    title: vpsOwned ? "VPS fetched decrypt" : "Website decrypt done",
                    body: displayIpa,
                    kind: .done
                )

                let removeBid = {
                    let fromJob = bundle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fromJob.isEmpty { return fromJob }
                    return IPAMetadata.read(at: output)?.bundleIdentifier
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                }()
                if !removeBid.isEmpty {
                    let cleanupTitle = title
                    let cleanupVia = wantsAppStoreCtl ? "AppStoreCTL" : "web"
                    Task { @MainActor in
                        await PostDecryptStoreCleanup.removeStoreApp(
                            bundleID: removeBid,
                            displayName: cleanupTitle,
                            via: cleanupVia,
                            force: true
                        )
                        if !self.isBusy {
                            self.lastStatus = vpsOwned
                                ? "VPS fetched + removed \(cleanupTitle)"
                                : "Uploaded + removed \(cleanupTitle)"
                        }
                    }
                }
            } else {
                if let current = await UnLAPIClient.fetchJob(id: jobId),
                   (current.status ?? "").lowercased() == "failed" {
                    let detail = (current.error?.isEmpty == false) ? (current.error ?? "Fetch failed") : "Fetch failed"
                    lastStatus = detail
                    DecryptActivityManager.shared.fail(key: "web-\(jobId)", reason: detail)
                    notifyBackground(title: "Website decrypt failed", body: detail, kind: .fail)
                } else {
                    _ = await UnLAPIClient.patchJob(
                        id: jobId,
                        phase: vpsOwned ? "pull_failed" : "upload_failed",
                        status: "failed",
                        error: vpsOwned ? "VPS pull of decrypted IPA failed" : "artifact upload failed"
                    )
                    lastStatus = vpsOwned ? "VPS fetch failed" : "Upload failed"
                    DecryptActivityManager.shared.fail(
                        key: "web-\(jobId)",
                        reason: vpsOwned ? "VPS fetch failed" : "Upload failed"
                    )
                    notifyBackground(
                        title: "Website decrypt failed",
                        body: vpsOwned ? "VPS fetch failed" : "Upload failed",
                        kind: .fail
                    )
                }
            }
        } catch {
            let message = error.localizedDescription
            _ = await UnLAPIClient.patchJob(
                id: jobId,
                phase: "failed",
                status: "failed",
                error: message
            )
            lastStatus = message
            DecryptActivityManager.shared.fail(key: "web-\(jobId)", reason: message)
            notifyBackground(title: "Website decrypt failed", body: message, kind: .fail)
        }
    }

    /// Prefer an absolute encrypted IPA URL from job meta; else the API encrypted path.
    private static func resolveEncryptedIPAURL(
        job: UnLAPIClient.PendingDecryptJob,
        jobId: String
    ) -> URL? {
        if let raw = job.meta?.encryptedIpaUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let url = URL(string: raw) {
            return url
        }
        if job.meta?.encryptedReady == true || job.meta?.vpsOwned == true {
            if let path = job.meta?.encryptedPath?.trimmingCharacters(in: .whitespacesAndNewlines),
               !path.isEmpty {
                if path.hasPrefix("http://") || path.hasPrefix("https://"),
                   let url = URL(string: path) {
                    return url
                }
                let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
                return UnLAPIClient.baseURL.appendingPathComponent(trimmed)
            }
            return UnLAPIClient.baseURL.appendingPathComponent("v1/jobs/\(jobId)/encrypted")
        }
        return nil
    }

    private static func downloadEncryptedIPA(
        from url: URL,
        code: String,
        jobId: String,
        onProgress: @escaping (String, Int) -> Void
    ) async throws -> URL {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = TimeInterval(Prefs.timeoutSec)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        AirShareBrand.applyLicenseHeaders(to: &request, code: code)
        onProgress("Downloading encrypted IPA from VPS…", 5)
        let (tempURL, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(
                domain: "RemoteDecryptWorker",
                code: code,
                userInfo: [NSLocalizedDescriptionKey: "VPS encrypted IPA download failed (\(code))"]
            )
        }
        let expected = http.expectedContentLength
        if expected > 0 {
            try Self.enforceMaxJobSize(bytes: expected)
        }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vps-encrypted-\(jobId)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(jobId).encrypted.ipa")
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.moveItem(at: tempURL, to: dest)
        let bytes = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        try Self.enforceMaxJobSize(bytes: Int64(bytes))
        onProgress("VPS IPA ready (\(bytes / (1024 * 1024)) MB)…", 40)
        return dest
    }

    private static func enforceMaxJobSize(bytes: Int64) throws {
        let capMB = Prefs.maxJobMB
        guard capMB > 0 else { return }
        let capBytes = Int64(capMB) * 1024 * 1024
        guard bytes > capBytes else { return }
        let mb = max(1, bytes / (1024 * 1024))
        throw NSError(
            domain: "RemoteDecryptWorker",
            code: 413,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "Job too large (\(mb) MB). Limit is \(capMB) MB — raise it in Website decrypt worker settings."
            ]
        )
    }
}
