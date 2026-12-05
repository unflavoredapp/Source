import SwiftUI

/// Settings › Storage — device free space, deletable apps, Library packages, cache cleanup.
struct SettingsStorageView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var downloads = UnifiedDownloadManager.shared

    @State private var deviceTotal: Int64 = 0
    @State private var deviceFree: Int64 = 0
    @State private var documentsBytes: Int64 = 0
    @State private var cachesBytes: Int64 = 0
    @State private var tmpBytes: Int64 = 0
    @State private var libraryBytes: Int64 = 0
    @State private var status = ""
    @State private var busy = false

    private var accent: Color { themeManager.accentColor }
    private var deviceUsed: Int64 { max(0, deviceTotal - deviceFree) }
    private var deviceUsedFraction: Double {
        guard deviceTotal > 0 else { return 0 }
        return min(1, Double(deviceUsed) / Double(deviceTotal))
    }

    private var libraryPackages: [DownloadRequest] {
        downloads.downloadRequests
            .filter { $0.runtime.status == .completed }
            .sorted { ($0.runtime.completedBytes) > ($1.runtime.completedBytes) }
    }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("settings_storage_device".localized)
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text(Self.format(deviceFree) + " " + "settings_storage_free".localized)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    ProgressView(value: deviceUsedFraction)
                        .tint(deviceUsedFraction > 0.9 ? Color.orange : accent)

                    HStack {
                        Text("settings_storage_used_of".localized(
                            arguments: [
                                "used": Self.format(deviceUsed),
                                "total": Self.format(deviceTotal)
                            ]
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("settings_storage_device_header".localized)
            } footer: {
                Text("settings_storage_device_footer".localized)
                    .font(.caption)
            }

            Section {
                LabeledContent("settings_storage_documents".localized, value: Self.format(documentsBytes))
                LabeledContent("settings_storage_library_ipas".localized, value: Self.format(libraryBytes))
                LabeledContent("settings_storage_caches".localized, value: Self.format(cachesBytes))
                LabeledContent("settings_storage_tmp".localized, value: Self.format(tmpBytes))
            } header: {
                Text("settings_storage_airshare".localized)
            } footer: {
                Text("settings_storage_usage_footer".localized)
                    .font(.caption)
            }

            Section {
                NavigationLink {
                    InstalledAppsScreen()
                        .environmentObject(themeManager)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settings_storage_apps_delete".localized)
                            Text("settings_storage_apps_delete_hint".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "trash.circle")
                    }
                }

                NavigationLink {
                    SettingsStorageLibraryView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settings_storage_library_manage".localized)
                            Text(
                                libraryPackages.isEmpty
                                    ? "settings_storage_library_empty".localized
                                    : "settings_storage_library_count".localized(
                                        arguments: [
                                            "count": "\(libraryPackages.count)",
                                            "size": Self.format(libraryBytes)
                                        ]
                                    )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "square.stack.3d.up")
                    }
                }
            } header: {
                Text("settings_storage_free_space".localized)
            } footer: {
                Text("settings_storage_free_space_footer".localized)
                    .font(.caption)
            }

            Section {
                Button {
                    clearImageMemory()
                } label: {
                    Label("settings_storage_clear_images".localized, systemImage: "photo.on.rectangle.angled")
                }
                .disabled(busy)

                Button {
                    clearURLCache()
                } label: {
                    Label("settings_storage_clear_network".localized, systemImage: "network")
                }
                .disabled(busy)

                Button(role: .destructive) {
                    clearTemporary()
                } label: {
                    Label("settings_storage_clear_tmp".localized, systemImage: "trash")
                }
                .disabled(busy)
            } header: {
                Text("settings_storage_actions".localized)
            } footer: {
                Text(status.isEmpty ? "settings_storage_actions_footer".localized : status)
                    .font(.caption)
            }
        }
        .listStyle(.insetGrouped)
        .tint(accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("storage".localized)
        .navigationBarTitleDisplayMode(.inline)
        // Refresh when opening and when returning from delete screens.
        .onAppear { Task { await refreshSizes() } }
        .refreshable { await refreshSizes() }
    }

    private func refreshSizes() async {
        let snapshot = await Task.detached(priority: .utility) { () -> (
            total: Int64, free: Int64, docs: Int64, caches: Int64, tmp: Int64, library: Int64
        ) in
            let home = URL(fileURLWithPath: NSHomeDirectory())
            var total: Int64 = 0
            var free: Int64 = 0
            if let values = try? home.resourceValues(forKeys: [
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityForImportantUsageKey
            ]) {
                total = Int64(values.volumeTotalCapacity ?? 0)
                free = Int64(values.volumeAvailableCapacityForImportantUsage ?? 0)
            }
            let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            let cachesURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            let tmpURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            let downloadsURL = docsURL?.appendingPathComponent("Downloads", isDirectory: true)
            return (
                total,
                free,
                docsURL.map { Self.folderSize($0) } ?? 0,
                cachesURL.map { Self.folderSize($0) } ?? 0,
                Self.folderSize(tmpURL),
                downloadsURL.map { Self.folderSize($0) } ?? 0
            )
        }.value

        deviceTotal = snapshot.total
        deviceFree = snapshot.free
        documentsBytes = snapshot.docs
        cachesBytes = snapshot.caches
        tmpBytes = snapshot.tmp
        libraryBytes = snapshot.library
    }

    private func clearImageMemory() {
        busy = true
        ImageLoader.shared.clearMemoryCache()
        status = "settings_storage_cleared_images".localized
        busy = false
        Task { await refreshSizes() }
    }

    private func clearURLCache() {
        busy = true
        URLCache.shared.removeAllCachedResponses()
        status = "settings_storage_cleared_network".localized
        busy = false
        Task { await refreshSizes() }
    }

    private func clearTemporary() {
        busy = true
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        if let items = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for item in items {
                try? FileManager.default.removeItem(at: item)
            }
        }
        status = "settings_storage_cleared_tmp".localized
        busy = false
        Task { await refreshSizes() }
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func folderSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard
                let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                values.isRegularFile == true,
                let size = values.fileSize
            else { continue }
            total += Int64(size)
        }
        return total
    }
}

/// Library IPA packages you can delete to free Documents space.
struct SettingsStorageLibraryView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var downloads = UnifiedDownloadManager.shared
    @State private var pending: DownloadRequest?

    private var accent: Color { themeManager.accentColor }

    private var packages: [DownloadRequest] {
        downloads.downloadRequests
            .filter { $0.runtime.status == .completed }
            .sorted { lhs, rhs in
                packageBytes(lhs) > packageBytes(rhs)
            }
    }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            if packages.isEmpty {
                Text("settings_storage_library_empty".localized)
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(packages) { request in
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.app.fill")
                                .foregroundStyle(accent)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(request.name)
                                    .font(.system(size: 15, weight: .medium))
                                Text(Self.detail(for: request))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text(SettingsStorageView.format(packageBytes(request)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                pending = request
                            } label: {
                                Label("library_delete_selected".localized, systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { indexSet in
                        let targets = indexSet.map { packages[$0] }
                        for request in targets {
                            delete(request)
                        }
                    }
                } footer: {
                    Text("settings_storage_library_footer".localized)
                        .font(.caption)
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_storage_library_manage".localized)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            pending.map { "settings_storage_delete_named".localized(arguments: ["name": $0.name]) } ?? "",
            isPresented: Binding(
                get: { pending != nil },
                set: { if !$0 { pending = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("delete".localized, role: .destructive) {
                if let request = pending { delete(request) }
                pending = nil
            }
            Button("cancel".localized, role: .cancel) { pending = nil }
        }
    }

    private func packageBytes(_ request: DownloadRequest) -> Int64 {
        if request.runtime.completedBytes > 0 { return request.runtime.completedBytes }
        guard let path = request.localFilePath else { return 0 }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return (attrs?[.size] as? Int64) ?? 0
    }

    private func delete(_ request: DownloadRequest) {
        if let path = request.localFilePath {
            try? FileManager.default.removeItem(atPath: path)
        }
        downloads.deleteDownload(request: request)
        downloads.saveDownloadTasks()
    }

    private static func detail(for request: DownloadRequest) -> String {
        var parts: [String] = []
        if !request.version.isEmpty { parts.append("v\(request.version)") }
        if !request.bundleIdentifier.isEmpty { parts.append(request.bundleIdentifier) }
        return parts.isEmpty ? (request.localFilePath ?? "") : parts.joined(separator: " · ")
    }
}
