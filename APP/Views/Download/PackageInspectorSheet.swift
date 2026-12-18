import SwiftUI

/// Deep on-device IPA inspector — Info.plist, frameworks, injected dylibs, entitlements.
struct PackageInspectorSheet: View {
    let ipaURL: URL
    var appName: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager

    @State private var result: IPABundleInspector.Result?
    @State private var failure: String?
    @State private var loading = true

    private var accent: Color { themeManager.accentColor }
    private var title: String { appName ?? ipaURL.deletingPathExtension().lastPathComponent }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("Analyzing package…")
                        .tint(accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let failure {
                    emptyState(systemImage: "exclamationmark.triangle", title: "Couldn’t inspect", detail: failure)
                } else if let result {
                    content(result)
                } else {
                    emptyState(
                        systemImage: "shippingbox",
                        title: "Empty package",
                        detail: "No Payload/.app found in this IPA."
                    )
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .task { await load() }
    }

    private func emptyState(systemImage: String, title: String, detail: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func content(_ result: IPABundleInspector.Result) -> some View {
        List {
            Section("Identity") {
                row("Name", string(result.plist["CFBundleDisplayName"] ?? result.plist["CFBundleName"]))
                row("Bundle ID", string(result.plist["CFBundleIdentifier"]), mono: true)
                row("Version", string(result.plist["CFBundleShortVersionString"]))
                row("Build", string(result.plist["CFBundleVersion"]))
                row("Executable", string(result.plist["CFBundleExecutable"]), mono: true)
                row("Min iOS", string(result.plist["MinimumOSVersion"]))
            }

            if !result.frameworks.isEmpty {
                Section("Frameworks (\(result.frameworks.count))") {
                    ForEach(result.frameworks, id: \.self) { name in
                        Text(name)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Injected dylibs (\(result.dylibs.count))") {
                if result.dylibs.isEmpty {
                    Text("None detected — clean load commands")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(result.dylibs, id: \.self) { path in
                        Text(path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(accent)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
            }

            if !result.entitlements.isEmpty {
                Section("Entitlements (\(result.entitlements.count))") {
                    ForEach(entitlementRows(result.entitlements), id: \.key) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.key)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            Text(item.value)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack {
            Text(label).font(.system(size: 13))
            Spacer()
            Text(value.isEmpty ? "—" : value)
                .font(.system(size: 12, weight: .medium, design: mono ? .monospaced : .default))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func string(_ any: Any?) -> String {
        switch any {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let a as [Any]: return a.map { "\($0)" }.joined(separator: ", ")
        default: return any.map { "\($0)" } ?? ""
        }
    }

    private func entitlementRows(_ dict: [String: Any]) -> [(key: String, value: String)] {
        dict.keys.sorted().map { key in
            (key, pretty(dict[key]))
        }
    }

    private func pretty(_ value: Any?) -> String {
        guard let value else { return "—" }
        if let data = try? PropertyListSerialization.data(
            fromPropertyList: value,
            format: .xml,
            options: 0
        ), let s = String(data: data, encoding: .utf8) {
            return s
                .replacingOccurrences(of: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n", with: "")
                .replacingOccurrences(of: "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n", with: "")
                .replacingOccurrences(of: "<plist version=\"1.0\">\n", with: "")
                .replacingOccurrences(of: "</plist>\n", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "\(value)"
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let url = ipaURL
        let inspected = await Task.detached(priority: .userInitiated) {
            IPABundleInspector.inspect(fileURL: url)
        }.value
        if let inspected {
            result = inspected
        } else {
            failure = "Couldn’t read Payload from \(url.lastPathComponent)"
        }
    }
}
