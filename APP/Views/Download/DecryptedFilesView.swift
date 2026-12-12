import SwiftUI
import UIKit

struct DecryptedFileItem: Identifiable {
    let url: URL
    let size: Int64
    let modified: Date
    var metadata: IPAMetadata? = nil

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var isPartial: Bool { name.contains("-PARTIAL") }

    var displayName: String {
        if let metadata, !metadata.appName.isEmpty {
            return metadata.appName
        }
        return name
            .replacingOccurrences(of: "-PARTIAL.ipa", with: "")
            .replacingOccurrences(of: "-decrypted.ipa", with: "")
            .replacingOccurrences(of: "-decrypted.pkg", with: "")
    }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var dateText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: modified)
    }

    var subtitle: String {
        var parts: [String] = []
        if let metadata {
            if !metadata.version.isEmpty { parts.append(metadata.version) }
            if !metadata.bundleIdentifier.isEmpty { parts.append(metadata.bundleIdentifier) }
        }
        parts.append(sizeText)
        return parts.joined(separator: "  ·  ")
    }
}

struct DecryptedFilesView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    @State private var items: [DecryptedFileItem] = []
    @State private var shareItem: ShareFile?
    @State private var pendingDelete: DecryptedFileItem?

    static var folderURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Decrypted", isDirectory: true)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidGlassBackdrop()
                    .environmentObject(themeManager)
                    .ignoresSafeArea()

                List {
                    if items.isEmpty {
                        emptyRow
                    } else {
                        Section {
                            ForEach(items) { item in
                                decryptedFileCard(item)
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            }
                        } header: {
                            Text(summary)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .textCase(nil)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
            }
            .navigationTitle("decrypted_files_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("done".localized) { dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(themeManager.accentColor)
                }
            }
            .sheet(item: $shareItem) { item in
                ActivityView(items: [item.url])
            }
            .confirmationDialog(
                "delete".localized,
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("delete".localized, role: .destructive) {
                    if let target = pendingDelete {
                        try? FileManager.default.removeItem(at: target.url)
                        reload()
                        NotificationCenter.default.post(name: NSNotification.Name("DecryptedFilesChanged"), object: nil)
                    }
                    pendingDelete = nil
                }
                Button("cancel".localized, role: .cancel) {
                    pendingDelete = nil
                }
            } message: {
                Text(pendingDelete?.name ?? "")
            }
            .onAppear { reload() }
        }
    }

    private var summary: String {
        let total = items.reduce(Int64(0)) { $0 + $1.size }
        let size = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        return "decrypted_files_total".localized(items.count, size)
    }

    private var emptyRow: some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox")
                .font(.system(size: 34))
                .foregroundStyle(.tertiary)
            Text("decrypted_files_empty".localized)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func decryptedFileCard(_ item: DecryptedFileItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                fileIcon(item)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(item.subtitle)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(item.name)
                        .font(.system(size: 10))
                        .foregroundStyle(themeManager.accentColor.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                statusPill(item)
            }

            HStack(spacing: 8) {
                cardButton(
                    "decrypt_action_share".localized,
                    icon: "square.and.arrow.up",
                    tint: themeManager.accentColor
                ) {
                    SoundEffects.play(.tap)
                    shareItem = ShareFile(url: item.url)
                }

                if item.url.pathExtension.lowercased() != "pkg" {
                    cardButton(
                        "decrypt_action_sign".localized,
                        icon: "signature",
                        tint: nil
                    ) {
                        SoundEffects.play(.tap)
                        // Leave the files cover before presenting Sign (stacking covers closes the app).
                        dismiss()
                        SigningHandoff.shared.sendAfterPresentationSettles(item.url, presentSheet: true)
                    }
                }

                Spacer(minLength: 4)

                Button {
                    SoundEffects.play(.dismiss)
                    pendingDelete = item
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("delete".localized)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(.ultraThinMaterial)
                .shadow(
                    color: colorScheme == .dark ? Color.black.opacity(0.4) : Color.black.opacity(0.08),
                    radius: colorScheme == .dark ? 10 : 6,
                    x: 0,
                    y: 2
                )
        )
    }

    private func fileIcon(_ item: DecryptedFileItem) -> some View {
        Group {
            if let data = item.metadata?.iconPNG, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(themeManager.accentColor.opacity(0.14))
                    Image(systemName: item.isPartial ? "exclamationmark.triangle.fill" : "lock.open.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(item.isPartial ? Color.orange : themeManager.accentColor)
                }
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func statusPill(_ item: DecryptedFileItem) -> some View {
        let color: Color = item.isPartial ? .orange : .green
        let title = item.isPartial
            ? "decrypted_files_partial".localized
            : "decrypt_state_completed".localized
        return HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().strokeBorder(color.opacity(0.22), lineWidth: 0.5))
    }

    private func cardButton(_ title: String, icon: String, tint: Color?, action: @escaping () -> Void) -> some View {
        let color = tint ?? Color.secondary
        return Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(color.opacity(tint == nil ? 0.06 : 0.12)))
            .overlay(
                Capsule().strokeBorder(
                    tint == nil ? Color.primary.opacity(0.12) : color.opacity(0.25),
                    lineWidth: 0.5
                )
            )
        }
        .buttonStyle(.plain)
    }

    private func reload() {
        let manager = FileManager.default
        try? manager.createDirectory(at: Self.folderURL, withIntermediateDirectories: true)

        let urls = (try? manager.contentsOfDirectory(
            at: Self.folderURL,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        )) ?? []

        let baseItems: [DecryptedFileItem] = urls
            .filter {
                let ext = $0.pathExtension.lowercased()
                return ext == "ipa" || ext == "pkg"
            }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                return DecryptedFileItem(
                    url: url,
                    size: Int64(values?.fileSize ?? 0),
                    modified: values?.contentModificationDate ?? .distantPast,
                    metadata: nil
                )
            }
            .sorted { $0.modified > $1.modified }

        items = baseItems

        Task.detached(priority: .userInitiated) {
            let enriched = baseItems.map { item -> DecryptedFileItem in
                var copy = item
                copy.metadata = IPAMetadata.read(at: item.url)
                return copy
            }
            await MainActor.run {
                // Keep sort order; only refresh metadata when paths still match.
                guard items.map(\.id) == enriched.map(\.id) else {
                    items = enriched
                    return
                }
                items = enriched
            }
        }
    }
}

struct ShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {
        guard let popover = controller.popoverPresentationController else { return }
        popover.sourceView = controller.view
        popover.sourceRect = CGRect(
            x: controller.view.bounds.midX,
            y: controller.view.bounds.midY,
            width: 0,
            height: 0
        )
        popover.permittedArrowDirections = []
    }
}
