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
                self.outputURL = url
                self.outcome = .completed
                self.message = url.lastPathComponent
                self.log.append("▸ DONE  \(url.lastPathComponent)", level: .success)
                // Drop the App Store install so a signed IPA can land on the Home Screen.
                await PostDecryptStoreCleanup.removeStoreApp(
                    bundleID: self.bundleID,
                    displayName: self.title,
                    via: "AppStoreCTL",
                    force: true,
                    log: self.log
                )
                self.log.finish()
                ActivityLogStore.shared.decryptFinished(
                    name: self.title,
                    bundleID: self.bundleID,
                    success: true,
                    output: url.path,
                    message: "appstorectl install + export",
                    via: "AppStoreCTL",
                    transcript: self.log.transcriptText,
                    extra: [
                        "adamId": self.adamID.map(String.init) ?? "",
                        "output_name": url.lastPathComponent
                    ]
                )
                NotificationCenter.default.post(name: NSNotification.Name("DecryptedFilesChanged"), object: nil)
                SoundEffects.play(.rise)
            } catch {
                self.outcome = .failed
                self.message = error.localizedDescription
                if let ctl = error as? AppStoreCtlError {
                    self.terminalCommand = ctl.terminalCommand
                }
                self.log.append("▸ FAIL  \(error.localizedDescription)", level: .failure)
                self.log.finish()
                ActivityLogStore.shared.decryptFinished(
                    name: self.title,
                    bundleID: self.bundleID,
                    success: false,
                    output: nil,
                    message: error.localizedDescription,
                    via: "AppStoreCTL",
                    transcript: self.log.transcriptText,
                    extra: [
                        "adamId": self.adamID.map(String.init) ?? "",
                        "error": error.localizedDescription
                    ]
                )
                SoundEffects.play(.error)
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
}
