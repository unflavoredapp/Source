import Foundation
import SwiftUI

/// Console session for an AppStoreCTL install/export run (mirrors decrypt console UX).
@MainActor
final class AppStoreCtlSession: ObservableObject, Identifiable {
    let id = UUID()
    let title: String
    let bundleID: String
    let adamID: Int?
    let evid: String?
    let iconURL: URL?

    /// Same pattern as `DecryptJob.log` — owned object, not `@Published`, so it can
    /// be passed straight into `DecryptConsoleView`'s `@ObservedObject` parameter.
    let log = DecryptLog()
    @Published var outcome: DecryptConsoleOutcome = .idle
    @Published var outputURL: URL?
    @Published var message: String?
    /// Copyable NewTerm command when spawn is blocked.
    @Published var terminalCommand: String?

    init(
        title: String,
        bundleID: String,
        adamID: Int?,
        evid: String? = nil,
        iconURL: URL? = nil
    ) {
        self.title = title
        self.bundleID = bundleID
        self.adamID = adamID
        self.evid = evid
        self.iconURL = iconURL
    }

    func start() {
        guard outcome != .running else { return }
        outcome = .running
        message = nil
        terminalCommand = nil
        outputURL = nil
        log.reset(title: "APPSTORECTL")
        log.append("▸ INSTALL  \(bundleID)")
        if let adamID, adamID > 0 {
            log.append("adamId  \(adamID)")
        }
        if let evid, !evid.isEmpty {
            log.append("evid   \(evid)")
        }
        log.append("mode   background worker · terminal-parity CTL")

        let request = AppStoreCtl.InstallRequest(
            bundleID: bundleID,
            adamID: adamID,
            evid: evid,
            displayName: title,
            outputDirectory: DecryptedFilesView.folderURL
        )

        Task { [weak self] in
            guard let self else { return }
            do {
                AppStoreCtl.shared.logInAppAccount { [weak self] line in
                    Task { @MainActor in self?.log.append(line) }
                }
                let url = try await AppStoreCtl.shared.installAndExport(
                    request,
                    onLine: { [weak self] line in
                        Task { @MainActor in
                            self?.log.append(line)
                        }
                    },
                    onSpawnBlocked: { [weak self] command in
                        Task { @MainActor in
                            self?.terminalCommand = command
                            self?.message = "appstorectl_waiting_newterm".localized
                        }
                    }
                )
                await self.finishSuccess(url: url, via: "AppStoreCTL")
            } catch let ctl as AppStoreCtlError where ctl.allowsFairPlayFallback {
                // Spawn EPERM / missing CLI — hand-roll FairPlay on a Store CDN IPA.
                self.terminalCommand = ctl.terminalCommand
                self.log.append("▸ FAIL  \(ctl.localizedDescription)", level: .failure)
                self.log.append(
                    "note   AppStoreCTL unavailable from this host — falling back to Store CDN + FairPlay",
                    level: .warning
                )
                if let tip = ctl.terminalCommand, !tip.isEmpty {
                    self.log.append("tip    NewTerm still works: \(tip)", level: .info)
                }
                self.message = "Falling back to Store download + FairPlay…"
                do {
                    let url = try await self.fallBackToStoreFairPlay()
                    await self.finishSuccess(url: url, via: "FairPlay · CTL spawn fallback")
                } catch {
                    self.finishFailure(error)
                }
            } catch {
                self.finishFailure(error)
            }
        }
    }

    func cancel() {
        // appstorectl has no cancel IPC; mark UI cancelled. The process may finish in background.
        guard outcome == .running else { return }
        outcome = .cancelled
        message = "Cancelled"
        log.append("▸ CANCEL", level: .warning)
        log.finish()
    }

    // MARK: - FairPlay fallback (CTL spawn EPERM)

    /// Resolve → CDN download → FairPlay mremap with Prefer-CTL gate bypassed.
    private func fallBackToStoreFairPlay() async throws -> URL {
        let target: String
        if let adamID, adamID > 0 {
            target = String(adamID)
        } else {
            target = bundleID
        }

        log.append("▸ CDN", level: .info)
        let app = try await StoreFetchDecryptJobs.resolveApp(target, deviceFamily: .phone)
        log.append(
            "cdn    resolved \(app.trackName) (\(app.bundleId))",
            level: .info
        )

        let ipa = try await StoreFetchDecryptJobs.fetch(
            app: app,
            deviceFamily: .phone,
            versionId: evid,
            onProgress: { [weak self] message, _ in
                await MainActor.run {
                    self?.log.append(message, level: .info)
                }
            }
        )
        log.append("cdn    \(ipa.lastPathComponent)", level: .info)

        log.append("▸ FAIRPLAY  \(bundleID)", level: .info)
        log.append("note   Prefer AppStoreCTL bypassed — hand-rolled FairPlay after CTL spawn EPERM", level: .info)
        message = nil

        let token = DecryptCoordinator.shared.begin(requestID: id)
        defer { DecryptCoordinator.shared.finish(requestID: id) }

        let record = await DecryptService.decryptFull(
            ipaPath: ipa.path,
            cancelToken: token,
            bypassCtlPreferGate: true,
            deviceFamily: .phone
        ) { [weak self] event in
            Task { @MainActor in
                self?.log.consume(event)
            }
        }

        guard record.status == .completed, let path = record.outputPath else {
            throw StoreFetchDecryptJobs.JobError.decryptFailed(
                record.message ?? "FairPlay decrypt failed"
            )
        }
        return URL(fileURLWithPath: path)
    }

    private func finishSuccess(url: URL, via: String) async {
        outputURL = url
        outcome = .completed
        message = url.lastPathComponent
        log.append("▸ DONE  \(url.lastPathComponent)", level: .success)
        // Drop the App Store install so a signed IPA can land on the Home Screen.
        await PostDecryptStoreCleanup.removeStoreApp(
            bundleID: bundleID,
            displayName: title,
            via: via,
            force: true,
            log: log
        )
        log.finish()
        ActivityLogStore.shared.decryptFinished(
            name: title,
            bundleID: bundleID,
            success: true,
            output: url.path,
            message: "\(via) install + export",
            via: via,
            transcript: log.transcriptText,
            extra: [
                "adamId": adamID.map(String.init) ?? "",
                "output_name": url.lastPathComponent
            ]
        )
        NotificationCenter.default.post(name: NSNotification.Name("DecryptedFilesChanged"), object: nil)
        SoundEffects.play(.rise)
    }

    private func finishFailure(_ error: Error) {
        outcome = .failed
        message = error.localizedDescription
        if let ctl = error as? AppStoreCtlError {
            terminalCommand = ctl.terminalCommand ?? terminalCommand
        }
        log.append("▸ FAIL  \(error.localizedDescription)", level: .failure)
        log.finish()
        ActivityLogStore.shared.decryptFinished(
            name: title,
            bundleID: bundleID,
            success: false,
            output: nil,
            message: error.localizedDescription,
            via: "AppStoreCTL",
            transcript: log.transcriptText,
            extra: [
                "adamId": adamID.map(String.init) ?? "",
                "error": error.localizedDescription
            ]
        )
        SoundEffects.play(.error)
    }
}
