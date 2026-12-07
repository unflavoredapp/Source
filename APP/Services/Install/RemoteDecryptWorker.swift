import Foundation
import Network
import UIKit
import UserNotifications

/// Polls airshare.lol for website-queued decrypt jobs, runs the same
/// Store → native grab/decrypt pipeline as the app, then uploads the IPA.
///
/// When armed, holds `BackgroundKeepAlive` (silent audio) so the process
/// keeps running after you leave AirShare — same path as native installs.
@MainActor
final class RemoteDecryptWorker: ObservableObject {
    static let shared = RemoteDecryptWorker()
    static let enabledKey = "APP.webDecryptWorker"
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    @Published private(set) var isBusy = false
    @Published private(set) var isArmed = false
    @Published private(set) var lastStatus: String?

    private var timer: Timer?
    /// Tight poll so queued website jobs get claimed within a few seconds.
    private let pollInterval: TimeInterval = 4
    private var activeObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let pathMonitor = NWPathMonitor()
    private var networkPath: NWPath?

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
        endBackgroundTask()
        isArmed = false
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
        armPolling()
        armKeepAlive()
        isArmed = true
        renewArmedBackgroundTask()
        if lastStatus == nil || lastStatus == "Website decrypt worker off" {
            lastStatus = onFastLink
                ? "Website decrypt worker armed · Wi‑Fi"
                : "Website decrypt worker armed · prefer Wi‑Fi for speed"
        }
        Task { await tick() }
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

    func tick() async {
        guard Self.isEnabled else { return }
        guard !isBusy else { return }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return }
        // Feature kill-switch — honor server entitlement.
        if InstallFingerprintStore.shared.featureEnabled("decrypt") == false {
            return
        }
        // Re-assert keep-alive each poll so a settings flip / audio interrupt can't drop us.
        armKeepAlive()
        renewArmedBackgroundTask()
        guard let jobs = await UnLAPIClient.fetchPendingJobs(code: code), !jobs.isEmpty else {
            return
        }
        guard let job = jobs.first(where: { ($0.status ?? "") == "pending" || ($0.status ?? "") == "claimed" }) else {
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

    private func notifyBackground(title: String, body: String) {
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

    private func process(job: UnLAPIClient.PendingDecryptJob, code: String) async {
        isBusy = true
        armKeepAlive()
        beginBackgroundTask(named: "web-decrypt-\(job.id)")
        defer {
            isBusy = false
            // Hand the background budget back to the armed poll loop.
            renewArmedBackgroundTask()
        }
        let jobId = job.id
        let linkNote = onFastLink ? "" : " · prefer Wi‑Fi for speed"
        lastStatus = "Claiming \(jobId)\(linkNote)…"
        notifyBackground(
            title: "Website decrypt",
            body: onFastLink ? "Claiming job…" : "Claiming job… Prefer Wi‑Fi for faster download/upload."
        )
        guard await UnLAPIClient.claimJob(id: jobId, code: code) != nil else {
            lastStatus = "Claim failed"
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
            return
        }

        let versionId = job.meta?.versionId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let versionLabel = job.meta?.versionString?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = job.meta?.trackName ?? target
        guard let versionId, !versionId.isEmpty else {
            _ = await UnLAPIClient.patchJob(
                id: jobId,
                phase: "failed",
                status: "failed",
                error: "missing version evid — pick a version on the website"
            )
            lastStatus = "Missing version evid"
            return
        }
        let versionNote: String = {
            let label = (versionLabel?.isEmpty == false) ? (versionLabel ?? "") : ""
            if !label.isEmpty { return " \(label) (evid \(versionId))" }
            return " evid \(versionId)"
        }()
        lastStatus = "Decrypting \(title)\(versionNote)…"
        notifyBackground(title: "Website decrypt", body: "\(title)\(versionNote)")
        var startMeta: [String: Any] = [
            "progressMessage": "Refetching\(versionNote)…",
            "progressPercent": 0,
            "versionId": versionId
        ]
        if let versionLabel, !versionLabel.isEmpty { startMeta["versionString"] = versionLabel }
        _ = await UnLAPIClient.patchJob(
            id: jobId,
            phase: "downloading",
            status: "running",
            meta: startMeta
        )

        do {
            let output = try await StoreFetchDecryptJobs.fetchAndDecrypt(
                target,
                deviceFamily: .phone,
                versionId: versionId,
                versionLabel: (versionLabel?.isEmpty == false) ? versionLabel : nil,
                forceFresh: true,
                onProgress: { message, percent in
                    self.lastStatus = message
                    var checkpoint: [String: Any] = ["message": message]
                    if let percent { checkpoint["percent"] = percent }
                    var meta: [String: Any] = ["progressMessage": message]
                    if let percent { meta["progressPercent"] = percent }
                    _ = await UnLAPIClient.patchJob(
                        id: jobId,
                        phase: "decrypting",
                        status: "running",
                        checkpoint: checkpoint,
                        meta: meta
                    )
                },
                onLog: { lines in
                    let trimmed = lines
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    guard !trimmed.isEmpty else { return }
                    // Stream the same FairPlay console lines the in-app decrypt log shows.
                    _ = await UnLAPIClient.patchJob(
                        id: jobId,
                        phase: "decrypting",
                        status: "running",
                        meta: ["logLines": Array(trimmed.suffix(80))]
                    )
                }
            )

            // Upload stays in the 99% band so overall progress never jumps backward from 98.
            lastStatus = "Uploading \(output.lastPathComponent)…"
            _ = await UnLAPIClient.patchJob(
                id: jobId,
                phase: "uploading",
                status: "running",
                meta: [
                    "progressMessage": "Uploading \(output.lastPathComponent)… 99%",
                    "progressPercent": 99
                ]
            )
            var ok = false
            for attempt in 1...3 {
                if attempt > 1 {
                    lastStatus = "Retrying upload (\(attempt)/3)…"
                    _ = await UnLAPIClient.patchJob(
                        id: jobId,
                        phase: "uploading",
                        status: "running",
                        meta: [
                            "progressMessage": "Retrying upload \(attempt)/3 · \(output.lastPathComponent)… 99%",
                            "progressPercent": 99
                        ]
                    )
                }
                ok = await UnLAPIClient.uploadJobArtifact(
                    id: jobId,
                    code: code,
                    fileURL: output,
                    fileName: output.lastPathComponent
                )
                if ok { break }
            }
            if ok {
                lastStatus = "Uploaded \(output.lastPathComponent)"
                ActivityLogStore.shared.record(
                    kind: .decrypt,
                    title: "Web decrypt finished",
                    detail: "\(title) · \(output.lastPathComponent)",
                    meta: [
                        "job": jobId,
                        "app": title,
                        "file": output.lastPathComponent
                    ]
                )
                // Clear the Home Screen / store copy after a successful upload.
                let removeBid = {
                    let fromJob = bundle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fromJob.isEmpty { return fromJob }
                    return IPAMetadata.read(at: output)?.bundleIdentifier
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                }()
                if !removeBid.isEmpty {
                    lastStatus = "Removing \(title) from phone…"
                    _ = await UnLAPIClient.patchJob(
                        id: jobId,
                        phase: "cleanup",
                        status: "completed",
                        meta: [
                            "progressMessage": "Removing \(title) from phone…",
                            "progressPercent": 100
                        ]
                    )
                    await PostDecryptStoreCleanup.removeStoreApp(
                        bundleID: removeBid,
                        displayName: title,
                        via: "web",
                        force: true
                    )
                    lastStatus = "Uploaded + removed \(title)"
                    _ = await UnLAPIClient.patchJob(
                        id: jobId,
                        phase: "uploaded",
                        status: "completed",
                        meta: [
                            "progressMessage": "IPA ready · \(output.lastPathComponent)",
                            "progressPercent": 100
                        ]
                    )
                }
                notifyBackground(title: "Website decrypt done", body: output.lastPathComponent)
            } else {
                _ = await UnLAPIClient.patchJob(
                    id: jobId,
                    phase: "upload_failed",
                    status: "failed",
                    error: "artifact upload failed"
                )
                lastStatus = "Upload failed"
                notifyBackground(title: "Website decrypt failed", body: "Upload failed")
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
            notifyBackground(title: "Website decrypt failed", body: message)
        }
    }
}
