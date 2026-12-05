import SwiftUI

/// Settings › Storage — cache / temp cleanup for on-device data.
struct SettingsStorageView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @State private var documentsBytes: Int64 = 0
    @State private var cachesBytes: Int64 = 0
    @State private var tmpBytes: Int64 = 0
    @State private var status = ""
    @State private var busy = false

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            Section {
                LabeledContent("settings_storage_documents".localized, value: Self.format(documentsBytes))
                LabeledContent("settings_storage_caches".localized, value: Self.format(cachesBytes))
                LabeledContent("settings_storage_tmp".localized, value: Self.format(tmpBytes))
            } header: {
                Text("settings_storage_usage".localized)
            } footer: {
                Text("settings_storage_usage_footer".localized)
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
        .task { await refreshSizes() }
    }

    private func refreshSizes() async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        documentsBytes = docs.map { Self.folderSize($0) } ?? 0
        cachesBytes = caches.map { Self.folderSize($0) } ?? 0
        tmpBytes = Self.folderSize(tmp)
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

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func folderSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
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
