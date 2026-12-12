import Foundation
import UIKit

/// Runs FairPlay from the **on-device folder** queued by a-Shell `delvek-boot`.
///
/// FairPlay does **not** run in a-Shell. The shell only writes:
///   Documents/Delvek/fairplay/inbox/*.json
/// (plus pasteboard) after Apple ID + password + 2FA. This app (iOS 27+)
/// consumes that job and runs FairPlayedCore.
@MainActor
enum FairPlayBootHandoff {
    static let pasteboardMarker = "DELVEK_FAIRPLAY_JOB_V1"
    static let minIOSMajor = 27
    static let folderRelative = "Delvek/fairplay"

    struct Job: Codable {
        var v: Int?
        var kind: String?
        var minIOS: Int?
        var folder: String?
        var runsInShell: Bool?
        var appleId: String
        var password: String
        var code: String?
        var adamId: String
        var versionId: String
        var versionString: String?
        var bundleId: String?
        var trackName: String?
        var asCode: String?
    }

    static var isSupportedOS: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    static func handleDeepLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        guard ["delvek", "airshare", "bambooapp"].contains(scheme) else { return false }
        guard url.host?.lowercased() == "fairplay" else { return false }
        Task { await runFromFolderOrPasteboard() }
        return true
    }

    static func runFromFolderOrPasteboard() async {
        guard isSupportedOS else {
            presentAlert(
                title: "iOS \(minIOSMajor)+ required",
                message: "On-device FairPlay (Documents/Delvek/fairplay) needs iOS \(minIOSMajor) or later. It does not run in a-Shell."
            )
            return
        }

        ensureFolder()

        guard var job = readJob() else {
            presentAlert(
                title: "No FairPlay job",
                message: "In a-Shell run delvek → Decrypt, enter Apple ID + 2FA. The job lands in Documents/Delvek/fairplay/inbox (not in the shell)."
            )
            return
        }

        UIPasteboard.general.string = nil

        let email = job.appleId.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = job.password
        let code = job.code?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, !password.isEmpty else {
            presentAlert(title: "Missing Apple ID", message: "Email and password are required.")
            return
        }
        guard let adam64 = Int64(job.adamId), adam64 > 0, !job.versionId.isEmpty else {
            presentAlert(title: "Bad job", message: "adamId / versionId missing in FairPlay folder inbox.")
            return
        }
        let adam = Int(adam64)

        do {
            try await AppStore.shared.loginAccount(
                email: email,
                password: password,
                code: (code?.isEmpty == false) ? code : nil
            )
        } catch {
            job.password = ""
            presentAlert(title: "Apple ID sign-in failed", message: error.localizedDescription)
            return
        }
        job.password = ""
        scrubInboxSecrets()

        let trackName = (job.trackName?.isEmpty == false) ? job.trackName! : "App \(adam)"
        let version = (job.versionString?.isEmpty == false) ? job.versionString! : "0"
        let bundle = job.bundleId ?? ""

        let downloadId = UnifiedDownloadManager.shared.addDownload(
            bundleIdentifier: bundle,
            name: trackName,
            version: version,
            identifier: adam,
            iconURL: nil,
            versionId: job.versionId,
            price: 0,
            currency: "USD",
            deviceFamily: .phone
        )

        guard let request = UnifiedDownloadManager.shared.downloadRequests.first(where: { $0.id == downloadId }) else {
            presentAlert(title: "Download failed", message: "Could not queue Store download.")
            return
        }

        UnifiedDownloadManager.shared.startDownload(for: request)
        TabRouter.shared.select(.downloads)

        writeResultNote(
            """
            queued \(trackName) (\(bundle)) v\(version) adam=\(adam)
            FairPlay runs in DELvEK after download — not in a-Shell.
            folder: Documents/\(folderRelative)
            """
        )

        presentAlert(
            title: "FairPlay folder job started",
            message: "Signed in as \(email). Downloading \(trackName). FairPlay runs here on iOS \(minIOSMajor)+ from Documents/\(folderRelative) — not in the shell."
        )
    }

    // MARK: - On-device folder

    private static func documents() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static func fairplayRoot() -> URL {
        documents().appendingPathComponent(folderRelative, isDirectory: true)
    }

    private static func ensureFolder() {
        let root = fairplayRoot()
        let inbox = root.appendingPathComponent("inbox", isDirectory: true)
        let out = root.appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let manifest = root.appendingPathComponent("manifest.json")
        if !FileManager.default.fileExists(atPath: manifest.path) {
            let body: [String: Any] = [
                "name": "fairplay-on-device",
                "path": "Documents/\(folderRelative)",
                "minIOS": minIOSMajor,
                "runsIn": "native-DELvEK",
                "runsInShell": false,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: manifest, options: .atomic)
            }
        }
    }

    private static func readJob() -> Job? {
        if let text = UIPasteboard.general.string, let job = decodeJob(from: text) {
            return job
        }
        let inbox = fairplayRoot().appendingPathComponent("inbox", isDirectory: true)
        let latest = inbox.appendingPathComponent("latest.json")
        if let data = try? Data(contentsOf: latest),
           let job = try? JSONDecoder().decode(Job.self, from: data) {
            return job
        }
        // Newest job-*.json in inbox
        let files = (try? FileManager.default.contentsOfDirectory(
            at: inbox,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let jobs = files.filter { $0.lastPathComponent.hasPrefix("job-") && $0.pathExtension == "json" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
        for url in jobs {
            if let data = try? Data(contentsOf: url),
               let job = try? JSONDecoder().decode(Job.self, from: data) {
                return job
            }
        }
        return nil
    }

    private static func decodeJob(from text: String) -> Job? {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix(pasteboardMarker) {
            body = String(body.dropFirst(pasteboardMarker.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = body.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Job.self, from: data)
    }

    private static func scrubInboxSecrets() {
        let inbox = fairplayRoot().appendingPathComponent("inbox", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "json" {
            guard var obj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] else { continue }
            obj["password"] = ""
            obj["code"] = ""
            if let data = try? JSONSerialization.data(withJSONObject: obj) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private static func writeResultNote(_ text: String) {
        let out = fairplayRoot().appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let url = out.appendingPathComponent("last-run.txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func presentAlert(title: String, message: String) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
            let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController
                ?? scene.windows.first?.rootViewController
        else { return }

        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        var presenter = root
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        presenter.present(alert, animated: true)
    }
}
