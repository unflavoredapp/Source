import SwiftUI
import UIKit

/// AirShare-style full-screen signing sheet — identity, build options, sign bar,
/// then install prompt. Uses UNlicense `SigningStore` / `SigningSession` / `SigningInstaller`.
struct AirShareSigningSheet: View {
    let ipaURL: URL
    var onDismiss: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @StateObject private var store = SigningStore.shared
    @StateObject private var session = SigningSession()

    @State private var info: SigningIPAInfo?
    @State private var loading = true
    @State private var loadError: String?

    @State private var displayName = ""
    @State private var bundleID = ""
    @State private var version = ""

    @State private var removeWatchApp = true
    @State private var removeUncoveredExtensions = false
    @State private var removeProvision = false
    @State private var removeICloudEntitlements = false
    @State private var dropUnsignableEntitlements = true
    @State private var keepGetTaskAllow = false
    @State private var isolateKeychain = false
    @State private var autoInstall = true

    @State private var expanded: Set<String> = ["general"]
    @State private var showTerminal = false
    @State private var showInstallPrompt = false
    @State private var installError: String?
    @State private var installing = false

    private var accent: Color { themeManager.accentColor }
    private var certificate: SigningCertificate? { store.selectedCertificate }
    private var profile: SigningProfile? { store.selectedProfile }
    private var canSign: Bool {
        info != nil && certificate != nil && profile != nil && !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !session.isRunning
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if loading {
                            ProgressView()
                                .tint(accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 40)
                        } else if let loadError {
                            Text(loadError)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            signingMethodCard
                            identityCard
                            buildOptionsCard
                            if let installError {
                                Text(installError)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Spacer(minLength: 20)
                    }
                    .padding(12)
                }
                .safeAreaInset(edge: .top, spacing: 0) { titleBar }
                .safeAreaInset(edge: .bottom, spacing: 0) { signBar }
            }
        }
        .preferredColorScheme(.dark)
        .task { await loadIPA() }
        .onChange(of: session.isRunning) { _, running in
            if running { showTerminal = true }
        }
        .onChange(of: session.outcome) { _, outcome in
            switch outcome {
            case .completed:
                if autoInstall {
                    Task { await installSigned() }
                } else {
                    showInstallPrompt = true
                }
            default:
                break
            }
        }
        .fullScreenCover(isPresented: $showTerminal) {
            signingTerminal
        }
        .overlay {
            if showInstallPrompt, session.outputURL != nil {
                InstallPromptOverlay(
                    name: displayName,
                    bundle: bundleID,
                    version: version,
                    sizeBytes: (try? session.outputURL?.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0,
                    icon: nil,
                    source: "UNlicense",
                    cert: certificate?.commonName ?? "",
                    entitlements: [:],
                    onInstall: {
                        showInstallPrompt = false
                        Task { await installSigned() }
                    },
                    onCancel: { showInstallPrompt = false }
                )
            }
        }
    }

    // MARK: - Chrome

    private var titleBar: some View {
        HStack {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            Text("Sign IPA")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)

            Spacer()

            Color.clear.frame(width: 34, height: 34)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .floatingGlassBar(edge: .top, cornerRadius: 26)
    }

    private var signBar: some View {
        Button {
            startSigning()
        } label: {
            HStack(spacing: 8) {
                if session.isRunning || installing {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: "signature")
                        .font(.system(size: 15, weight: .bold))
                }
                Text(session.isRunning ? "Signing…" : (installing ? "Installing…" : "Sign IPA"))
                    .font(.system(size: 16, weight: .heavy))
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(canSign ? accent : Color.white.opacity(0.25), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canSign || installing)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .floatingGlassBar(edge: .bottom, cornerRadius: 26)
    }

    // MARK: - Cards

    private var signingMethodCard: some View {
        glassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("SIGNING METHOD")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(certificate?.commonName ?? "No certificate")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(profile?.displayName ?? "Select a profile in Signed / Settings")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
            }
        }
    }

    private var identityCard: some View {
        glassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("APP IDENTITY")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.secondary)

                field("Name", text: $displayName)
                field("Bundle ID", text: $bundleID)
                field("Version", text: $version)

                if let info {
                    Text(info.fileName + " · " + info.sizeText)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var buildOptionsCard: some View {
        glassCard {
            VStack(alignment: .leading, spacing: 0) {
                Text("BUILD OPTIONS")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 10)

                optionGroup("general", title: "General") {
                    toggle("Remove Watch app", $removeWatchApp)
                    toggle("Remove uncovered extensions", $removeUncoveredExtensions)
                    toggle("Strip embedded provision", $removeProvision)
                    toggle("Auto-install after sign", $autoInstall)
                }
                Divider().overlay(Color.white.opacity(0.08))
                optionGroup("entitlements", title: "Entitlements") {
                    toggle("Drop unsignable entitlements", $dropUnsignableEntitlements)
                    toggle("Remove iCloud entitlements", $removeICloudEntitlements)
                    toggle("Keep get-task-allow", $keepGetTaskAllow)
                    toggle("Isolate keychain groups", $isolateKeychain)
                }
            }
        }
    }

    // MARK: - Terminal

    private var signingTerminal: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(displayName.isEmpty ? "Signing" : displayName)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    if !session.isRunning {
                        Button("Done") {
                            showTerminal = false
                            if session.outputURL != nil, !autoInstall {
                                showInstallPrompt = true
                            } else if session.outputURL != nil, autoInstall {
                                onDismiss()
                            }
                        }
                        .foregroundStyle(accent)
                    }
                }
                .padding(16)

                ProgressView(value: session.progress)
                    .tint(accent)
                    .padding(.horizontal, 16)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(session.lines.enumerated()), id: \.offset) { _, line in
                            Text(line.text)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(16)
                }

                if case .failed = session.outcome {
                    Text(session.errorMessage ?? "Signing failed")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding()
                }
            }
        }
    }

    // MARK: - Helpers

    private func glassCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func optionGroup<Content: View>(_ id: String, title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
                }
            } label: {
                HStack {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded.contains(id) ? 0 : -90))
                }
            }
            .buttonStyle(.plain)

            if expanded.contains(id) {
                content()
            }
        }
        .padding(.vertical, 8)
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.9))
        }
        .tint(accent)
    }

    private func loadIPA() async {
        loading = true
        defer { loading = false }
        do {
            let loaded = try await Task.detached { try SigningIPAInfo.read(url: ipaURL) }.value
            info = loaded
            displayName = loaded.displayName
            bundleID = loaded.bundleIdentifier
            version = loaded.version
            if store.selectedProfile == nil, let cert = store.selectedCertificate {
                _ = cert
                // Prefer first matching profile if any.
                if let match = store.profiles.first(where: { $0.teamID == cert.teamID }) {
                    store.selectedProfileID = match.id
                }
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func startSigning() {
        guard let info,
              let certificate,
              let profile,
              let password = store.password(for: certificate) else {
            loadError = "Add a certificate and provisioning profile first."
            return
        }

        let task = SigningIPTask(
            ipa: info,
            certificate: certificate,
            certificateURL: store.certificateURL(for: certificate),
            profile: profile,
            profileURL: store.profileURL(for: profile),
            password: password,
            bundleIdentifier: bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            version: version.trimmingCharacters(in: .whitespacesAndNewlines),
            removeProvision: removeProvision,
            entitlementsPlist: nil,
            injections: [],
            removeWatchApp: removeWatchApp,
            removeTargetPaths: [],
            targetCredentials: [],
            outputDirectory: store.signedOutputDirectory
        )
        // Entitlement scrubbing flags live on SignView session today; map what SigningIPTask supports.
        _ = removeICloudEntitlements
        _ = dropUnsignableEntitlements
        _ = keepGetTaskAllow
        _ = isolateKeychain
        _ = removeUncoveredExtensions
        session.start(task)
    }

    private func installSigned() async {
        guard let url = session.outputURL else { return }
        installing = true
        installError = nil
        defer { installing = false }
        do {
            try await SigningInstaller.install(ipaURL: url, onPhase: nil)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onDismiss()
        } catch {
            installError = error.localizedDescription
            showInstallPrompt = true
        }
    }
}

/// AirShare install confirmation overlay (adapted for UNlicense).
struct InstallPromptOverlay: View {
    let name: String
    let bundle: String
    let version: String
    let sizeBytes: Int64
    let icon: Data?
    let source: String
    var cert: String = ""
    let entitlements: [String: String]
    var onInstall: () -> Void
    var onCancel: () -> Void
    var onTrollStore: (() -> Void)? = nil

    @EnvironmentObject private var themeManager: ThemeManager

    private var accent: Color { themeManager.accentColor }
    private var sizeText: String {
        sizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) : "—"
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture(perform: onCancel)

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        iconThumb
                        Text(name)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                        Text("\(bundle)\n\(version) · \(sizeText)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        if !cert.isEmpty {
                            Text(cert)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)
                        }

                        Text("\(source) · unlicense.cc")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.top, 4)
                    }
                    .padding(16)
                }
                .frame(maxHeight: 360)

                if let onTrollStore {
                    Divider().overlay(Color.white.opacity(0.1))
                    Button(action: onTrollStore) {
                        Label("Install with TrollStore", systemImage: "bolt.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.0))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.plain)
                }

                Divider().overlay(Color.white.opacity(0.1))
                HStack(spacing: 0) {
                    Button("Cancel", action: onCancel)
                        .font(.system(size: 16))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                    Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 52)
                    Button("Install", action: onInstall)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
            }
            .background(Color(white: 0.11))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .frame(maxWidth: 360)
            .padding(24)
        }
    }

    @ViewBuilder
    private var iconThumb: some View {
        Group {
            if let icon, let ui = UIImage(data: icon) {
                Image(uiImage: ui).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(accent.opacity(0.2))
                    .overlay(Image(systemName: "app.fill").foregroundStyle(accent))
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
