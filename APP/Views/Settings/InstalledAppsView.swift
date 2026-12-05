//
// Brand: AirShare
//  InstalledAppsView.swift
//  Lists user apps on this device and uninstalls them through the Native VPN + pairing connection.
//

import Combine
import SwiftUI
import UIKit
import IDeviceSwift

extension DeviceApp {
    /// "412 MB", or nil when the device didn't report a size.
    var sizeText: String? {
        sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }
}

/// Minimal expiry helper — full reminder scheduling ships with a later ExpiryRadar port.
enum ExpiryRadar {
    static let remindersKey = "APP.certExpiryReminders"
    @MainActor static func expiry(for bundleID: String) -> Date? {
        SigningHistoryStore.shared.records
            .first(where: { $0.bundleId == bundleID })?
            .profileExpiresAt
    }
    static func label(_ date: Date) -> String {
        let days = Calendar.current.dateComponents([.day], from: Date(), to: date).day ?? 0
        if days < 0 { return "Expired" }
        if days == 0 { return "Expires today" }
        return "Expires in \(days) day\(days == 1 ? "" : "s")"
    }
    static func scheduleReminders(for _: [DeviceApp]) {}
}

/// Stub actions for uninstall side-effects (clean reinstall / undo need signed-store wiring).
@MainActor
final class DeviceAppActions: ObservableObject {
    static let shared = DeviceAppActions()
    @Published var error: String?
    private init() {}
    func noteUninstalled(_ app: DeviceApp) { _ = app }
    func cleanReinstall(_ app: DeviceApp) async {
        error = "Clean reinstall isn't wired yet. Re-sign from Signed and install again."
        _ = app
    }
}

@MainActor
final class InstalledAppsModel: ObservableObject {
    @Published private(set) var apps: [DeviceApp] = []
    @Published private(set) var loading = false
    @Published private(set) var loadedOnce = false
    @Published private(set) var removing: [String: Double] = [:]
    @Published private(set) var cleaning = false
    @Published var error: String?
    @Published var cleanupNote: String?

    private let manager = DeviceInstallationManager.shared
    private var loadTask: Task<Void, Never>?

    var isBusy: Bool { loading || cleaning || !removing.isEmpty }
    var totalBytes: Int64 { apps.reduce(0) { $0 + ($1.sizeBytes ?? 0) } }

    func reload() {
        guard !loading, removing.isEmpty else { return }
        loading = true
        error = nil
        loadTask = Task {
            do {
                let list = try await manager.installedApps(mode: manager.mode)
                apps = list.filter { $0.bundleID != Bundle.main.bundleIdentifier }
                loadedOnce = true
                ExpiryRadar.scheduleReminders(for: apps)
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    func cancel() { loadTask?.cancel() }

    func uninstall(_ app: DeviceApp) {
        guard removing[app.bundleID] == nil else { return }
        removing[app.bundleID] = 0
        error = nil
        Task {
            do {
                try await manager.uninstall(bundleIdentifier: app.bundleID, mode: manager.mode) { [weak self] value in
                    Task { @MainActor in
                        guard self?.removing[app.bundleID] != nil else { return }
                        self?.removing[app.bundleID] = value
                    }
                }
                apps.removeAll { $0.bundleID == app.bundleID }
                DeviceAppActions.shared.noteUninstalled(app)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch is CancellationError {
            } catch {
                self.error = "Couldn't uninstall \(app.name): \(error.localizedDescription)"
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            removing[app.bundleID] = nil
        }
    }

    func cleanStaging() {
        guard !isBusy else { return }
        cleaning = true
        cleanupNote = nil
        error = nil
        Task {
            do {
                let result = try await manager.cleanStaging(mode: manager.mode)
                cleanupNote = result.removed == 0
                    ? "Nothing to clean up. The device's upload folder is empty."
                    : "Removed \(result.removed) leftover upload\(result.removed == 1 ? "" : "s") (\(ByteCountFormatter.string(fromByteCount: result.bytes, countStyle: .file)))."
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            cleaning = false
        }
    }
}

struct InstalledAppsScreen: View {
    private enum Sort: String { case name, size }

    @EnvironmentObject private var themeManager: ThemeManager
    @StateObject private var model = InstalledAppsModel()
    @AppStorage("APP.installedAppsSort") private var sortRaw = Sort.name.rawValue
    @AppStorage(ExpiryRadar.remindersKey) private var reminders = true
    @State private var search = ""
    @State private var pending: DeviceApp?
    @State private var selecting = false
    @State private var selected: Set<String> = []

    private var accent: Color { themeManager.accentColor }
    private var sort: Sort { Sort(rawValue: sortRaw) ?? .name }

    private var filtered: [DeviceApp] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = q.isEmpty ? model.apps
            : model.apps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
        switch sort {
        case .name: return list
        case .size: return list.sorted { ($0.sizeBytes ?? -1) > ($1.sizeBytes ?? -1) }
        }
    }

    var body: some View {
        List {
            if let error = model.error {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
            if model.loading && !model.loadedOnce {
                HStack(spacing: 12) {
                    ProgressView().tint(accent)
                    Text("Connecting to this device…").foregroundStyle(.secondary)
                }
            } else if model.loadedOnce && model.apps.isEmpty {
                Text("No user-installed apps found.").foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(filtered) { app in row(app) }
                } footer: {
                    Text("\(model.apps.count) apps\(model.totalBytes > 0 ? " · " + ByteCountFormatter.string(fromByteCount: model.totalBytes, countStyle: .file) : ""). Swipe left or long-press an app to uninstall it. Uninstalling also deletes the app's data. System apps and AirShare itself aren't listed.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if model.loadedOnce {
                Section {
                    Button { model.cleanStaging() } label: {
                        HStack(spacing: 12) {
                            if model.cleaning { ProgressView().tint(accent) } else { Image(systemName: "sparkles") }
                            Text("Clean up leftover uploads").fontWeight(.semibold)
                            Spacer()
                        }
                        .foregroundStyle(model.isBusy ? Color.secondary : accent)
                    }
                    .disabled(model.isBusy)
                    Toggle(isOn: $reminders) {
                        Label("Remind me before certificates expire", systemImage: "bell.badge")
                    }
                    .tint(accent)
                } footer: {
                    Text((model.cleanupNote.map { $0 + " " } ?? "") + "Interrupted installs can leave IPAs in the device's upload folder.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(
            selecting
                ? "\(selected.count) Selected"
                : "settings_storage_apps_delete".localized
        )
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 14) {
                    if model.loading { ProgressView().tint(accent) }
                    else if !selecting {
                        Menu {
                            Picker("Sort by", selection: $sortRaw) {
                                Label("Name", systemImage: "textformat").tag(Sort.name.rawValue)
                                Label("Size", systemImage: "internaldrive").tag(Sort.size.rawValue)
                            }
                            Button { model.reload() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                                .disabled(model.isBusy)
                        } label: { Image(systemName: "arrow.up.arrow.down.circle") }
                    }
                    if selecting, !selected.isEmpty {
                        Button("library_delete_selected".localized, role: .destructive) {
                            let targets = model.apps.filter { selected.contains($0.bundleID) }
                            for app in targets { model.uninstall(app) }
                            withAnimation(.easeInOut(duration: 0.16)) {
                                selecting = false
                                selected = []
                            }
                        }
                        .disabled(model.isBusy)
                    }
                    if !model.apps.isEmpty {
                        Button(selecting ? "Cancel" : "Select") {
                            withAnimation(.easeInOut(duration: 0.16)) { selecting.toggle(); selected = [] }
                        }
                        .disabled(model.isBusy)
                    }
                }
                .tint(accent)
            }
        }
        .refreshable { model.reload() }
        .confirmationDialog(pending.map { "Uninstall \($0.name)?" } ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Uninstall", role: .destructive) { if let app = pending { model.uninstall(app) }; pending = nil }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text("This removes the app and all of its data from this device.")
        }
        .task { if !model.loadedOnce { model.reload() } }
        .onDisappear { model.cancel() }
    }

    private func row(_ app: DeviceApp) -> some View {
        let progress = model.removing[app.bundleID]
        let expiry = ExpiryRadar.expiry(for: app.bundleID)
        let detail = [app.version.isEmpty ? nil : "v\(app.version)", app.sizeText].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected.contains(app.bundleID) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24)).foregroundStyle(selected.contains(app.bundleID) ? accent : Color.secondary)
            }
            Image(systemName: "app.fill").font(.system(size: 20)).foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).foregroundStyle(.primary).lineLimit(1)
                Text(detail.isEmpty ? app.bundleID : detail + " · " + app.bundleID)
                    .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                if let expiry {
                    Text(ExpiryRadar.label(expiry)).font(.caption.weight(.semibold))
                        .foregroundStyle(expiry.timeIntervalSinceNow < 3 * 86_400 ? Color.orange : Color.secondary)
                }
                if let progress { ProgressView(value: progress).tint(accent) }
            }
            Spacer(minLength: 0)
            if progress != nil { Text("Removing…").font(.caption).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard selecting else { return }
            if selected.contains(app.bundleID) { selected.remove(app.bundleID) } else { selected.insert(app.bundleID) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !selecting {
                Button(role: .destructive) { pending = app } label: { Label("Uninstall", systemImage: "trash") }
                    .disabled(progress != nil)
            }
        }
        .contextMenu {
            if !selecting {
                Button(role: .destructive) { pending = app } label: { Label("Uninstall", systemImage: "trash") }
                    .disabled(progress != nil)
                Button { selecting = true; selected = [app.bundleID] } label: { Label("Select Several", systemImage: "checkmark.circle") }
            }
        }
    }
}
