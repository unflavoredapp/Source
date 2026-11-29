import SwiftUI

/// Checklist of harvested injectables before opening the signing sheet.
struct InjectablePickerSheet: View {
    let decryptedIPA: URL
    let candidates: [SigningInjection]
    let excludedCount: Int
    let storeVersion: String
    let repoVersion: String
    let accent: Color
    let onConfirm: ([SigningInjection]) -> Void
    let onCancel: () -> Void

    @State private var selected: Set<UUID>

    init(
        decryptedIPA: URL,
        candidates: [SigningInjection],
        excludedCount: Int,
        storeVersion: String,
        repoVersion: String,
        accent: Color,
        onConfirm: @escaping ([SigningInjection]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.decryptedIPA = decryptedIPA
        self.candidates = candidates
        self.excludedCount = excludedCount
        self.storeVersion = storeVersion
        self.repoVersion = repoVersion
        self.accent = accent
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _selected = State(initialValue: Set(candidates.map(\.id)))
    }

    private var selectedInjections: [SigningInjection] {
        candidates.filter { selected.contains($0.id) }
    }

    private var dylibs: [SigningInjection] { candidates.filter { !$0.isFramework } }
    private var frameworks: [SigningInjection] { candidates.filter(\.isFramework) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Store v\(storeVersion) · repo v\(repoVersion)")
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text("Repo payloads missing from the Store IPA. Dylibs are listed first.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        if excludedCount > 0 {
                            Text("Skipped \(excludedCount) already present in Store.")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        Text("\(dylibs.count) dylib · \(frameworks.count) framework")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color(white: 0.11))
                }

                Section {
                    HStack {
                        Button(selected.count == candidates.count ? "Deselect all" : "Select all") {
                            if selected.count == candidates.count {
                                selected.removeAll()
                            } else {
                                selected = Set(candidates.map(\.id))
                            }
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                        Spacer()
                        Text("\(selected.count)/\(candidates.count)")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color(white: 0.11))
                } header: {
                    Text("Inject into decrypted IPA")
                }

                if !dylibs.isEmpty {
                    Section("Dylibs") {
                        ForEach(dylibs) { item in injectableRow(item) }
                    }
                }
                if !frameworks.isEmpty {
                    Section("Frameworks") {
                        ForEach(frameworks) { item in injectableRow(item) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(FlatChrome.canvas.ignoresSafeArea())
            .navigationTitle("Choose injectables")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign") {
                        onConfirm(selectedInjections)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func injectableRow(_ item: SigningInjection) -> some View {
        Button {
            if selected.contains(item.id) {
                selected.remove(item.id)
            } else {
                selected.insert(item.id)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected.contains(item.id) ? accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(item.isFramework ? "Framework" : "Dylib")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color(white: 0.11))
    }
}
