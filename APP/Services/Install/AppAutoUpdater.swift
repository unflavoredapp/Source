//
// Brand: UNlicense
//  AppAutoUpdater.swift
//  Keeps apps you installed through UNlicense up to date. Checks your sources for a newer
//  version, downloads the IPA, signs with the active certificate, and installs (Native when selected).
//

import Foundation
import SwiftUI
import UIKit
import UserNotifications
import Network

struct TrackedApp: Codable, Identifiable, Equatable {
    var id: String { bundleID }
    let bundleID: String
    var name: String
    var version: String
    var autoUpdate: Bool? = nil      // nil / true = include in automatic updates
    var skipped: String? = nil       // source version the user chose to skip

    var isAuto: Bool { autoUpdate != false }
}

/// Lightweight stand-in for AirShare's SignedEntry used by rollback UI.
struct SignedRollbackTarget: Identifiable, Equatable {
    let id: UUID
    let bundleID: String
    let name: String
    let version: String
    let ipaURL: URL
}

@MainActor
final class AppAutoUpdater: ObservableObject {
    static let shared = AppAutoUpdater()
    static let enabledKey = "APP.autoUpdateApps"
    static let wifiOnlyKey = "APP.autoUpdateWifiOnly"
    static let chargingOnlyKey = "APP.autoUpdateChargingOnly"
    static let certRefreshKey = "APP.autoCertRefresh"
    private static let trackedKey = "APP.trackedApps"
    private static let lastCheckKey = "APP.lastAppUpdateCheck"

    @Published private(set) var tracked: [TrackedApp] = []
    @Published private(set) var available: [String: String] = [:]   // bundleID -> newer source version
    @Published private(set) var busy = false
    @Published private(set) var status = ""

    private let monitor = NWPathMonitor()
    private var path: NWPath?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.trackedKey),
           let list = try? JSONDecoder().decode([TrackedApp].self, from: data) { tracked = list }
        monitor.pathUpdateHandler = { [weak self] p in Task { @MainActor in self?.path = p } }
        monitor.start(queue: DispatchQueue(label: "app.netpath"))
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    static var autoEnabled: Bool { NativeInstaller.isSelected && UserDefaults.standard.bool(forKey: enabledKey) }

    // MARK: Tracking

    /// Called by NativeInstaller after every successful install.
    func recordInstalled(bundleID: String, name: String, version: String) {
        guard bundleID != Bundle.main.bundleIdentifier else { return }
        if let i = tracked.firstIndex(where: { $0.bundleID == bundleID }) {
            tracked[i].version = version; tracked[i].name = name
        } else {
            tracked.append(TrackedApp(bundleID: bundleID, name: name, version: version))
        }
        available[bundleID] = nil
        persist()
    }

    func untrack(_ app: TrackedApp) {
        tracked.removeAll { $0.bundleID == app.bundleID }
        available[app.bundleID] = nil
        persist()
    }

    /// Adds every app you've signed in UNlicense (latest signed version of each).
    func trackSignedApps() {
        var latest: [String: SigningHistoryRecord] = [:]
        for r in SigningHistoryStore.shared.records where r.bundleId != Bundle.main.bundleIdentifier {
            if let cur = latest[r.bundleId], cur.date > r.date { continue }
            latest[r.bundleId] = r
        }
        for (_, r) in latest {
            guard !tracked.contains(where: { $0.bundleID == r.bundleId }) else { continue }
            tracked.append(TrackedApp(bundleID: r.bundleId, name: r.displayName, version: r.version))
        }
        persist()
        status = "Tracking \(tracked.count) app\(tracked.count == 1 ? "" : "s")"
    }

    func setAuto(_ on: Bool, for app: TrackedApp) { mutate(app) { $0.autoUpdate = on ? nil : false } }
    func skip(_ app: TrackedApp) {
        guard let v = available[app.bundleID] else { return }
        mutate(app) { $0.skipped = v }
        available[app.bundleID] = nil
    }
    private func mutate(_ app: TrackedApp, _ f: (inout TrackedApp) -> Void) {
        guard let i = tracked.firstIndex(where: { $0.bundleID == app.bundleID }) else { return }
        f(&tracked[i]); persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(tracked) { UserDefaults.standard.set(data, forKey: Self.trackedKey) }
    }

    // MARK: Conditions

    private var blocker: String? {
        let d = UserDefaults.standard
        if d.bool(forKey: Self.wifiOnlyKey) {
            let p = path ?? monitor.currentPath
            if !(p.status == .satisfied && p.usesInterfaceType(.wifi) && !p.isExpensive) { return "Waiting for Wi-Fi" }
        }
        if d.bool(forKey: Self.chargingOnlyKey) {
            let s = UIDevice.current.batteryState
            if s != .charging && s != .full { return "Waiting for the charger" }
        }
        return nil
    }

    // MARK: Triggers

    func autoCheckIfDue() {
        guard Self.autoEnabled, !busy, !tracked.isEmpty else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        guard Date().timeIntervalSince1970 - last > 30 * 60 else { return }
        if let why = blocker { status = why; return }
        Task { await run(.auto) }
    }

    func updateNow() { Task { await run(.all) } }
    func checkOnly() { Task { await run(.check) } }
    func update(_ app: TrackedApp) { Task { await run(.one(app.bundleID)) } }
    func refreshCertificates() { Task { await run(.certs) } }
    func refreshAll() {
        Task {
            await run(.certs)
            await run(.all)
        }
    }
    func rollBack(_ app: TrackedApp) { Task { await rollBackNow(app) } }

    /// The signed build an app would return to (newest one with a different version than the installed one).
    func rollbackTarget(for app: TrackedApp) -> SignedRollbackTarget? {
        let store = SigningHistoryStore.shared
        guard let record = store.records
            .filter({ $0.bundleId == app.bundleID && $0.version != app.version && store.fileExists(for: $0) })
            .sorted(by: { $0.date > $1.date })
            .first else { return nil }
        return SignedRollbackTarget(
            id: record.id,
            bundleID: record.bundleId,
            name: record.displayName,
            version: record.version,
            ipaURL: store.outputURL(for: record)
        )
    }

    /// Latest signed build was made with a different certificate than the active one.
    func needsCertRefresh(_ app: TrackedApp) -> Bool {
        guard let active = SigningStore.shared.selectedCertificate,
              let record = SigningHistoryStore.shared.records.first(where: { $0.bundleId == app.bundleID }) else { return false }
        return (record.certificateName ?? "") != active.displayName
            && (record.certificateID.map { $0 != active.id } ?? true)
    }

    // MARK: Update loop

    enum Mode: Equatable { case auto, all, check, one(String), certs }

    private func beginBackground() -> () -> Void {
        var bg: UIBackgroundTaskIdentifier = .invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "app-app-updates") {
            if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
        }
        return { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }
    }

    private func run(_ mode: Mode) async {
        guard !busy else { return }
        guard !NativeInstaller.shared.isActive else { status = "Waiting — another install is running"; return }
        busy = true
        if mode == .auto { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey) }
        let endBackground = beginBackground()
        defer { busy = false; endBackground() }

        var updated = 0, failed = 0, refreshed = 0
        var jobs: [(TrackedApp, SourceApp, URL)] = []
        let trackedNow = tracked

        if mode != .certs {
            status = "Checking sources…"
            var latest: [String: SourceApp] = [:]
            for source in SourceStore.shared.sources {
                guard let repo = try? await SourceStore.shared.fetch(source) else { continue }
                for group in repo.groups {
                    let app = group.latest
                    guard trackedNow.contains(where: { $0.bundleID == app.bundle }) else { continue }
                    if let cur = latest[app.bundle], !Self.isNewer(app.version, than: cur.version) { continue }
                    latest[app.bundle] = app
                }
            }
            var avail: [String: String] = [:]
            for t in trackedNow {
                guard let app = latest[t.bundleID],
                      Self.isNewer(app.version, than: t.version) else { continue }
                avail[t.bundleID] = app.version
                if t.skipped == app.version, mode != .one(t.bundleID) { continue }
                switch mode {
                case .auto: guard t.isAuto else { continue }
                case .one(let id): guard id == t.bundleID else { continue }
                default: break
                }
                if mode == .check { continue }
                guard let url = app.downloadURL else { failed += 1; continue }
                jobs.append((t, app, url))
            }
            available = avail
            if mode == .check {
                status = avail.isEmpty ? "All tracked apps are up to date" : "\(avail.count) update\(avail.count == 1 ? "" : "s") available"
                return
            }
        }

        let batch = UUID()
        var holding = false
        func hold() { if !holding { DeviceInstallationManager.shared.retainWorkflow(batch); holding = true } }
        defer { if holding { DeviceInstallationManager.shared.releaseWorkflow(batch) } }
        if jobs.count > 1 { hold() }

        for (t, app, _) in jobs {
            status = "Updating \(app.name) \(t.version) → \(app.version)…"
            do {
                try await update(app, tracked: t)
                updated += 1
                mutate(t) { $0.skipped = nil }
                available[t.bundleID] = nil
            } catch {
                failed += 1
                status = "\(app.name): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            }
        }

        let wantCerts = mode == .certs || ((mode == .auto || mode == .all) && UserDefaults.standard.bool(forKey: Self.certRefreshKey))
        if wantCerts {
            let updatedIDs = Set(jobs.map { $0.0.bundleID })
            let todo = tracked.filter { !updatedIDs.contains($0.bundleID) && needsCertRefresh($0) && ($0.isAuto || mode == .certs) }
            if todo.count > 1 { hold() }
            let certName = SigningStore.shared.selectedCertificate?.displayName ?? "active certificate"
            for t in todo {
                status = "Re-signing \(t.name) with \(certName)…"
                do { try await resign(t); refreshed += 1 }
                catch {
                    failed += 1
                    status = "\(t.name): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                }
            }
        }

        if updated == 0 && failed == 0 && refreshed == 0 {
            status = mode == .certs ? "All apps already use the active certificate" : "All tracked apps are up to date"
        } else if failed == 0 {
            var parts: [String] = []
            if updated > 0 { parts.append("Updated \(updated) app\(updated == 1 ? "" : "s")") }
            if refreshed > 0 { parts.append("Re-signed \(refreshed) app\(refreshed == 1 ? "" : "s")") }
            status = parts.joined(separator: " · ")
        } else if updated + refreshed > 0 { status = "Done \(updated + refreshed), \(failed) failed" }
        if updated + refreshed > 0 { notify("Updated \(updated + refreshed) app\(updated + refreshed == 1 ? "" : "s") in UNlicense") }
    }

    private func update(_ app: SourceApp, tracked t: TrackedApp) async throws {
        let store = SigningStore.shared
        guard let certificate = store.selectedCertificate,
              let profile = store.selectedProfile,
              let password = store.password(for: certificate) else {
            throw AppUpdateError.missingCertificate
        }

        let ipa = try await IPADownloader.shared.download(app) { (_: IPADownloader.ByteProgress) in }
        let info = try SigningIPAInfo.read(url: ipa)
        let task = SigningIPTask(
            ipa: info,
            certificate: certificate,
            certificateURL: store.certificateURL(for: certificate),
            profile: profile,
            profileURL: store.profileURL(for: profile),
            password: password,
            bundleIdentifier: t.bundleID,
            displayName: t.name,
            version: app.version,
            removeProvision: false,
            entitlementsPlist: nil,
            injections: [],
            removeWatchApp: false,
            removeTargetPaths: [],
            targetCredentials: [],
            outputDirectory: store.signedOutputDirectory
        )
        let signed = try await SigningEngine.sign(task) { _ in }
        NativeInstaller.registerOriginal(ipa, forSigned: signed)
        // SigningInstaller prefers Native when selected, otherwise keeps the OTA path intact.
        try await SigningInstaller.install(ipaURL: signed)
        recordInstalled(bundleID: t.bundleID, name: t.name, version: app.version)
    }

    private func resign(_ t: TrackedApp) async throws {
        let history = SigningHistoryStore.shared
        guard let record = history.records.first(where: { $0.bundleId == t.bundleID && history.fileExists(for: $0) }) else {
            throw AppUpdateError.missingSignedCopy
        }
        let store = SigningStore.shared
        guard let certificate = store.selectedCertificate,
              let profile = store.selectedProfile,
              let password = store.password(for: certificate) else {
            throw AppUpdateError.missingCertificate
        }
        let src = history.outputURL(for: record)
        let info = try SigningIPAInfo.read(url: src)
        let task = SigningIPTask(
            ipa: info,
            certificate: certificate,
            certificateURL: store.certificateURL(for: certificate),
            profile: profile,
            profileURL: store.profileURL(for: profile),
            password: password,
            bundleIdentifier: t.bundleID,
            displayName: t.name,
            version: t.version,
            removeProvision: false,
            entitlementsPlist: nil,
            injections: [],
            removeWatchApp: false,
            removeTargetPaths: [],
            targetCredentials: [],
            outputDirectory: store.signedOutputDirectory
        )
        let signed = try await SigningEngine.sign(task) { _ in }
        NativeInstaller.carryOriginal(from: src, to: signed)
        try await SigningInstaller.install(ipaURL: signed)
        recordInstalled(bundleID: t.bundleID, name: t.name, version: t.version)
    }

    private func rollBackNow(_ t: TrackedApp) async {
        guard !busy else { return }
        guard !NativeInstaller.shared.isActive else { status = "Waiting — another install is running"; return }
        guard let prev = rollbackTarget(for: t) else { status = "No earlier build of \(t.name) to roll back to"; return }
        busy = true
        let endBackground = beginBackground()
        defer { busy = false; endBackground() }
        let from = t.version
        status = "Rolling \(t.name) back to v\(prev.version)…"
        do {
            try await SigningInstaller.install(ipaURL: prev.ipaURL)
            mutate(t) { $0.skipped = from; $0.version = prev.version }
            available[t.bundleID] = nil
            status = "\(t.name) is back on v\(prev.version) — v\(from) skipped"
        } catch {
            status = "\(t.name): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    private func notify(_ text: String) {
        let c = UNMutableNotificationContent()
        c.title = "UNlicense"; c.body = text; c.sound = .default
        let request = UNNotificationRequest(identifier: "app.appupdates", content: c,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }

    private static func isNewer(_ lhs: String, than rhs: String) -> Bool {
        let a = lhs.split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let av = i < a.count ? a[i] : 0, bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}

enum AppUpdateError: LocalizedError {
    case missingCertificate
    case missingSignedCopy

    var errorDescription: String? {
        switch self {
        case .missingCertificate: return "Select a certificate and profile in Signing before auto-updating."
        case .missingSignedCopy: return "No signed IPA on disk to re-sign."
        }
    }
}
