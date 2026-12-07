import Foundation
import UIKit

/// Polls airshare.lol for website-queued decrypt jobs, runs the same
/// Store → native grab/decrypt pipeline as the app, then uploads the IPA.
@MainActor
final class RemoteDecryptWorker: ObservableObject {
    static let shared = RemoteDecryptWorker()

    @Published private(set) var isBusy = false
    @Published private(set) var lastStatus: String?

    private var timer: Timer?
    private var runningTask: Task<Void, Never>?
    private let pollInterval: TimeInterval = 12

    private init() {}

    private var activeObserver: NSObjectProtocol?

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.tick()
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    await self?.tick()
                }
            }
        }
        Task { await tick() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func tick() async {
        guard !isBusy else { return }
        let code = InstallFingerprintStore.shared.code
        guard !code.isEmpty else { return }
        // Feature kill-switch — honor server entitlement.
        if InstallFingerprintStore.shared.featureEnabled("decrypt") == false {
            return
        }
        guard let jobs = await UnLAPIClient.fetchPendingJobs(code: code), !jobs.isEmpty else {
            return
        }
        guard let job = jobs.first(where: { ($0.status ?? "") == "pending" || ($0.status ?? "") == "claimed" }) else {
            return
        }
        await process(job: job, code: code)
    }

    private func process(job: UnLAPIClient.PendingDecryptJob, code: String) async {
        isBusy = true
        defer { isBusy = false }
        let jobId = job.id
        lastStatus = "Claiming \(jobId)…"
        guard await UnLAPIClient.claimJob(id: jobId, code: code) != nil else {
            lastStatus = "Claim failed"
            return
        }
        _ = await UnLAPIClient.patchJob(
            id: jobId,
            phase: "downloading",
            status: "running",
            checkpoint: ["source": "web"]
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
            } else {
                _ = await UnLAPIClient.patchJob(
                    id: jobId,
                    phase: "upload_failed",
                    status: "failed",
                    error: "artifact upload failed"
                )
                lastStatus = "Upload failed"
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
        }
    }
}
