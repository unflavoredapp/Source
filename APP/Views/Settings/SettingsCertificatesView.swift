import SwiftUI
import UniformTypeIdentifiers

/// Settings › Signing — import .p12 certificates (and .mobileprovision) without opening Signed.
struct SettingsCertificatesView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var store = SigningStore.shared

    @State private var pendingImport: PendingImport?
    @State private var pendingQueue: [URL] = []
    @State private var banner: String?
    @State private var errorText: String?

    private var p12Type: UTType { UTType(filenameExtension: "p12") ?? .data }
    private var profileType: UTType { UTType(filenameExtension: "mobileprovision") ?? .data }

    var body: some View {
        List {
            Section {
                Button {
                    presentImportPicker()
                } label: {
                    Label("sign_import_cert".localized, systemImage: "plus.rectangle.on.folder.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(themeManager.accentColor)
                }
            } footer: {
                Text("settings_signing_import_hint".localized)
            }

            Section {
                if store.certificates.isEmpty {
                    Text("settings_signing_empty".localized)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.certificates) { cert in
                        certificateRow(cert)
                    }
                    .onDelete(perform: deleteCertificates)
                }
            } header: {
                Text("sign_cert_section".localized)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("settings_section_signing".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    presentImportPicker()
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("sign_import_cert".localized)
            }
        }
        .sheet(item: $pendingImport, onDismiss: {
            advanceQueue()
        }) { pending in
            CertificateImportSheet(fileName: pending.fileName) { password, name in
                _ = try store.importCertificate(
                    data: pending.data,
                    originalFileName: pending.fileName,
                    password: password,
                    displayName: name
                )
                SoundEffects.play(.rise)
                banner = "settings_signing_imported".localized
            }
            .environmentObject(themeManager)
        }
        .alert("settings_section_signing".localized, isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("ok".localized, role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
        .overlay(alignment: .bottom) {
            if let banner {
                Text(banner)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(themeManager.accentColor))
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                            withAnimation { self.banner = nil }
                        }
                    }
            }
        }
    }

    private func certificateRow(_ cert: SigningCertificate) -> some View {
        let selected = store.selectedCertificateID == cert.id
        return Button {
            store.selectCertificate(cert.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selected ? themeManager.accentColor : .secondary)

                VStack(alignment: .leading, spacing: 3) {
                    Text(cert.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if !cert.teamID.isEmpty {
                            Text(cert.teamID)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                        }
                        if let expires = cert.expiresAt {
                            Text(expires, style: .date)
                                .font(.system(size: 11))
                        }
                    }
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(themeManager.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func deleteCertificates(at offsets: IndexSet) {
        for index in offsets {
            let cert = store.certificates[index]
            store.deleteCertificate(cert)
        }
    }

    private func presentImportPicker() {
        DocumentPickerPresenter.pickFiles(types: [p12Type, profileType, .data], multiple: true) { urls in
            handlePicked(urls)
        }
    }

    private func handlePicked(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let profiles = urls.filter { $0.pathExtension.lowercased() == "mobileprovision" }
        let certs = urls.filter { $0.pathExtension.lowercased() == "p12" }
        for url in profiles {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                _ = try store.importProfile(data: data, originalFileName: url.lastPathComponent)
            } catch {
                errorText = error.localizedDescription
            }
        }
        pendingQueue = certs
        advanceQueue()
        if certs.isEmpty, !profiles.isEmpty {
            banner = "settings_signing_profile_imported".localized
            SoundEffects.play(.rise)
        }
        if certs.isEmpty, profiles.isEmpty {
            errorText = "sign_import_wrong_cert".localized
        }
    }

    private func advanceQueue() {
        guard pendingImport == nil, !pendingQueue.isEmpty else { return }
        let url = pendingQueue.removeFirst()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            advanceQueue()
            return
        }
        pendingImport = PendingImport(data: data, fileName: url.lastPathComponent)
    }

    private struct PendingImport: Identifiable {
        let id = UUID()
        let data: Data
        let fileName: String
    }
}
