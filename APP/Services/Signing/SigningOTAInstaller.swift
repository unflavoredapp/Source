import Foundation
import UIKit

@MainActor
enum SigningOTAInstaller {
    private static var activeServer: LocalInstallServer?
    private static var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private static var cleanupTask: Task<Void, Never>?

    static func install(
        ipaURL: URL,
        info: SigningIPAInfo,
        onPhase: (@MainActor (SigningInstallPhase) -> Void)? = nil
    ) async throws {
        stop()
        onPhase?(.preparing)

        let server = LocalInstallServer()
        let port = try await server.start(
            ipa: ipaURL,
            bundleId: info.bundleIdentifier,
            bundleVersion: info.version,
            title: info.displayName.isEmpty ? info.name : info.displayName
        )
        activeServer = server
        print("[SignInstall] ForgeSign local server ready on 127.0.0.1:\(port)")
        onPhase?(.connecting)
        server.onIPAProgress = { fraction in
            Task { @MainActor in
                onPhase?(.transferring(fraction))
            }
        }
        InstallKeepAlive.shared.start()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "signing.ota.install") {
            DispatchQueue.main.async {
                guard backgroundTask != .invalid else { return }
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
                stop()
            }
        }

        do {
            let sessionConfig = URLSessionConfiguration.ephemeral
            sessionConfig.timeoutIntervalForRequest = 8
            sessionConfig.connectionProxyDictionary = [:]
            let probeSession = URLSession(configuration: sessionConfig)

            guard let healthURL = URL(string: "\(server.installBaseURL)/health") else {
                throw SigningInstallerError.serverUnavailable
            }
            let (_, healthResponse) = try await probeSession.data(for: URLRequest(url: healthURL))
            guard (healthResponse as? HTTPURLResponse)?.statusCode == 200 else {
                throw SigningInstallerError.serverUnavailable
            }
            onPhase?(.connecting)

            // Probe the local HTTP plist first (offline-capable), then require the
            // HTTPS genPlist wrapper — itms-services rejects plain http:// manifests.
            guard let localManifestURL = URL(string: server.localManifestURL) else {
                throw SigningInstallerError.manifestUnavailable
            }
            var localManifestRequest = URLRequest(url: localManifestURL)
            localManifestRequest.timeoutInterval = 8
            let (localManifestData, localManifestResponse) = try await probeSession.data(for: localManifestRequest)
            guard (localManifestResponse as? HTTPURLResponse)?.statusCode == 200,
                  String(data: localManifestData, encoding: .utf8)?.contains("<plist") == true else {
                throw SigningInstallerError.manifestUnavailable
            }
            print("[SignInstall] local manifest ready: \(localManifestURL.absoluteString)")

            guard let httpsManifestURL = URL(string: server.remoteManifestURL) else {
                throw SigningInstallerError.manifestUnavailable
            }
            var httpsManifestRequest = URLRequest(url: httpsManifestURL)
            httpsManifestRequest.timeoutInterval = 12
            let (httpsManifestData, httpsManifestResponse) = try await probeSession.data(for: httpsManifestRequest)
            guard (httpsManifestResponse as? HTTPURLResponse)?.statusCode == 200,
                  String(data: httpsManifestData, encoding: .utf8)?.contains("<plist") == true else {
                print("[SignInstall] HTTPS genPlist unavailable — refusing http:// itms-services")
                throw SigningInstallerError.manifestUnavailable
            }
            print("[SignInstall] HTTPS manifest ready: \(httpsManifestURL.absoluteString)")

            guard let itmsURL = URL(string: server.itmsServicesURL),
                  UIApplication.shared.canOpenURL(itmsURL) else {
                server.onIPADelivered = {
                    Task { @MainActor in
                        onPhase?(.delivered)
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        stop()
                    }
                }
                cleanupTask = Task {
                    try? await Task.sleep(nanoseconds: 30 * 60 * 1_000_000_000)
                    guard !Task.isCancelled else { return }
                    stop()
                }
                openInstallPage(server: server)
                return
            }

            let opened = await withCheckedContinuation { continuation in
                UIApplication.shared.open(itmsURL, options: [:]) { success in
                    continuation.resume(returning: success)
                }
            }
            print("[SignInstall] itms-services opened: \(opened)")
            if !opened {
                onPhase?(.awaitingSystem)
                server.onIPADelivered = {
                    Task { @MainActor in
                        onPhase?(.delivered)
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        stop()
                    }
                }
                cleanupTask = Task {
                    try? await Task.sleep(nanoseconds: 30 * 60 * 1_000_000_000)
                    guard !Task.isCancelled else { return }
                    stop()
                }
                openInstallPage(server: server)
                return
            }
            onPhase?(.awaitingSystem)

            server.onIPADelivered = {
                print("[SignInstall] IPA delivered to iOS")
                Task { @MainActor in
                    onPhase?(.delivered)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    stop()
                }
            }

            cleanupTask = Task {
                try? await Task.sleep(nanoseconds: 30 * 60 * 1_000_000_000)
                guard !Task.isCancelled else { return }
                stop()
            }
            _ = port
        } catch {
            print("[SignInstall] ForgeSign install failed: \(error.localizedDescription)")
            onPhase?(.failed(error.localizedDescription))
            stop()
            throw error
        }
    }

    private static func openInstallPage(server: LocalInstallServer) {
        guard let pageURL = URL(string: "\(server.installBaseURL)/\(server.installToken)/install") else {
            return
        }
        UIApplication.shared.open(pageURL, options: [:]) { _ in }
    }

    static func stop() {
        cleanupTask?.cancel()
        cleanupTask = nil
        activeServer?.stop()
        activeServer = nil
        InstallKeepAlive.shared.stop()
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}
