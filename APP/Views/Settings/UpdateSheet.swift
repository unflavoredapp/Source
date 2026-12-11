import SwiftUI
import UIKit

struct UpdateSheet: View {
    @ObservedObject var checker: UpdateChecker
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var downloader = UpdateDownloader()
    @ObservedObject private var signingStore = SigningStore.shared
    @State private var shareItem: ShareFile?
    @State private var pipeline: PipelinePhase = .idle
    @State private var pipelineMessage = ""

    private enum PipelinePhase: Equatable {
        case idle
        case signing
        case installing
        case finished
        case failed(String)
    }

    private var accent: Color { themeManager.accentColor }

    private var manifest: UpdateManifest? { checker.manifest }
    private var latest: AppRelease? { checker.latestRelease }
    private var asset: AppReleaseAsset? { checker.ipaAsset }

    private var displayName: String {
        manifest?.name ?? latest?.name ?? "AirShare"
    }

    private var displayBundleID: String {
        manifest?.bundleID ?? checker.currentBundleID
    }

    private var displayVersion: String {
        manifest?.version ?? latest?.version ?? "-"
    }

    private var displayChangelog: String? {
        if let text = manifest?.changelog, !text.isEmpty { return text }
        return latest?.body
    }

    private var iconURL: URL? { manifest?.iconURL }

    private var certificate: SigningCertificate? { signingStore.selectedCertificate }
    private var profile: SigningProfile? { signingStore.selectedProfile }
    private var certificatePassword: String? {
        guard let certificate else { return nil }
        return signingStore.password(for: certificate)
    }

    private var canInstallWithCertificate: Bool {
        certificate != nil && profile != nil && certificatePassword != nil && (asset != nil || manifest?.ipaURL != nil)
    }

    private var isBusy: Bool {
        downloader.isDownloading
            || pipeline == .signing
            || pipeline == .installing
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 16) {
                        headerCard
                        metaCard
                        changelogCard
                        identityCard
                    }
                    .padding(16)
                }
                actionBar
            }
            .background {
                ContentCanvasBackground()
                    .environmentObject(themeManager)
            }
            .navigationTitle("update_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("done".localized) { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .disabled(isBusy)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onDisappear { downloader.cancel() }
        .onChangeCompat(of: downloader.phase) { phase in
            guard case .finished(let url) = phase else { return }
            Task { await signAndInstall(downloadedIPA: url) }
        }
        .sheet(item: $shareItem) { file in
            ActivityView(items: [file.url])
        }
    }

    // MARK: - Cards

    private var headerCard: some View {
        HStack(alignment: .center, spacing: 14) {
            appIconView
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(displayName)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Text("v\(displayVersion)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(accent)

                Text("update_current_version".localized(checker.currentVersion))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(FlatChrome.row)
        )
    }

    @ViewBuilder
    private var appIconView: some View {
        if let iconURL {
            AsyncImage(url: iconURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    Image("AppLogo").resizable().scaledToFill()
                case .empty:
                    ProgressView()
                @unknown default:
                    Image("AppLogo").resizable().scaledToFill()
                }
            }
        } else {
            Image("AppLogo")
                .resizable()
                .scaledToFill()
        }
    }

    private var metaCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            metaRow(label: "update_meta_name".localized, value: displayName)
            Divider().opacity(0.35)
            metaRow(label: "update_meta_bundle".localized, value: displayBundleID, mono: true)
            Divider().opacity(0.35)
            metaRow(label: "update_meta_version".localized, value: "v\(displayVersion)")
            if let build = manifest?.build, !build.isEmpty {
                Divider().opacity(0.35)
                metaRow(label: "update_meta_build".localized, value: build, mono: true)
            }
            if let asset, asset.size > 0 {
                Divider().opacity(0.35)
                metaRow(
                    label: "update_meta_size".localized,
                    value: DownloadByteFormatter.file.string(fromByteCount: asset.size)
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(FlatChrome.row)
        )
    }

    private func metaRow(label: String, value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? .system(size: 13, weight: .medium, design: .monospaced) : .system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
    }

    private var changelogCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("update_changelog".localized)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            if let text = changelogText(displayChangelog) {
                Text(text)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("update_no_notes".localized)
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(FlatChrome.row)
        )
    }

    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("update_sign_with".localized)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            if let certificate, let profile {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(certificate.commonName)
                            .font(.system(size: 14, weight: .semibold))
                        Text(profile.displayName)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("update_sign_missing".localized)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(FlatChrome.row)
        )
    }

    // MARK: - Actions

    private var actionBar: some View {
        VStack(spacing: 10) {
            if downloader.isDownloading || pipeline == .signing || pipeline == .installing {
                HStack {
                    Spacer()
                    if downloader.isDownloading {
                        UpdateProgressRing(progress: downloader.progressFraction, tint: accent)
                    } else {
                        ProgressView()
                            .tint(accent)
                    }
                    Spacer()
                }
                .padding(.bottom, 2)
            }

            Button(action: primaryAction) {
                HStack(spacing: 8) {
                    Image(systemName: primaryIcon)
                        .font(.system(size: 14, weight: .bold))
                    Text(primaryTitle)
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(primaryEnabled ? accent : Color.secondary.opacity(0.35))
                )
            }
            .buttonStyle(.plain)
            .disabled(!primaryEnabled)

            if case .failed(let message) = pipeline {
                Text("update_install_failed".localized(message))
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else if case .failed(let message) = downloader.phase {
                Text("update_install_failed".localized(message))
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(hintText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if pipeline == .finished, let shareURL = finishedShareURL {
                Button {
                    shareItem = ShareFile(url: shareURL)
                } label: {
                    Text("update_share".localized)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial)
    }

    private var finishedShareURL: URL? {
        if case .finished(let url) = downloader.phase { return url }
        return nil
    }

    private var primaryEnabled: Bool {
        if pipeline == .signing || pipeline == .installing { return false }
        switch downloader.phase {
        case .downloading, .preparing:
            return true
        case .finished:
            return true
        case .idle, .failed:
            return canInstallWithCertificate || asset != nil || manifest?.ipaURL != nil
        }
    }

    private var primaryTitle: String {
        if case .downloading = downloader.phase { return "update_cancel".localized }
        if case .preparing = downloader.phase { return "update_preparing".localized }
        switch pipeline {
        case .signing: return "update_signing".localized
        case .installing: return "update_installing".localized
        case .finished: return "update_installed".localized
        default: break
        }
        if canInstallWithCertificate {
            return "update_install_certificate".localized
        }
        return "update_download".localized
    }

    private var primaryIcon: String {
        if case .downloading = downloader.phase { return "xmark" }
        if case .preparing = downloader.phase { return "hourglass" }
        switch pipeline {
        case .signing: return "signature"
        case .installing: return "arrow.down.app"
        case .finished: return "checkmark"
        default: break
        }
        return canInstallWithCertificate ? "lock.shield.fill" : "square.and.arrow.down"
    }

    private var hintText: String {
        if case .finished = pipeline {
            return "update_installed_hint".localized
        }
        if case .signing = pipeline {
            return "update_signing_hint".localized
        }
        if case .installing = pipeline {
            return pipelineMessage.isEmpty ? "update_installing_hint".localized : pipelineMessage
        }
        if case .downloading = downloader.phase {
            return "update_downloading_hint".localized
        }
        if canInstallWithCertificate {
            return "update_install_certificate_hint".localized
        }
        if certificate == nil || profile == nil {
            return "update_sign_missing".localized
        }
        return "update_share_hint".localized
    }

    private func primaryAction() {
        switch downloader.phase {
        case .preparing:
            break
        case .downloading:
            downloader.cancel()
            pipeline = .idle
        case .finished(let url):
            if pipeline == .finished {
                shareItem = ShareFile(url: url)
            } else {
                Task { await signAndInstall(downloadedIPA: url) }
            }
        case .idle, .failed:
            pipeline = .idle
            guard let downloadURL = asset?.browserDownloadURL ?? manifest?.ipaURL else {
                checker.openReleasesPage()
                return
            }
            let version = displayVersion
            downloader.start(url: downloadURL, version: version)
        }
    }

    @MainActor
    private func signAndInstall(downloadedIPA: URL) async {
        guard let certificate,
              let profile,
              let password = certificatePassword else {
            pipeline = .failed("update_sign_missing".localized)
            shareItem = ShareFile(url: downloadedIPA)
            return
        }

        pipeline = .signing
        pipelineMessage = ""
        do {
            let info = try SigningIPAInfo.read(url: downloadedIPA)
            let task = SigningIPTask(
                ipa: info,
                certificate: certificate,
                certificateURL: signingStore.certificateURL(for: certificate),
                profile: profile,
                profileURL: signingStore.profileURL(for: profile),
                password: password,
                bundleIdentifier: info.bundleIdentifier,
                displayName: info.displayName,
                version: info.version,
                removeProvision: false,
                entitlementsPlist: nil,
                injections: [],
                removeWatchApp: false,
                removeTargetPaths: [],
                targetCredentials: [],
                outputDirectory: signingStore.signedOutputDirectory
            )
            let signed = try await SigningEngine.sign(task) { _ in }
            pipeline = .installing
            pipelineMessage = InstallMethod.current.title
            try await SigningInstaller.install(ipaURL: signed) { phase in
                Task { @MainActor in
                    switch phase {
                    case .preparing: pipelineMessage = "update_phase_preparing".localized
                    case .connecting: pipelineMessage = "update_phase_connecting".localized
                    case .transferring(let p):
                        pipelineMessage = "update_phase_transferring".localized("\(Int(p * 100))")
                    case .awaitingSystem: pipelineMessage = "update_phase_awaiting".localized
                    case .delivered: pipelineMessage = "update_phase_delivered".localized
                    case .failed(let reason): pipelineMessage = reason
                    case .idle: break
                    }
                }
            }
            pipeline = .finished
            SoundEffects.play(.success)
        } catch {
            pipeline = .failed(error.localizedDescription)
            shareItem = ShareFile(url: downloadedIPA)
        }
    }

    private func changelogText(_ raw: String?) -> AttributedString? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let lines = text
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        text = lines.joined(separator: "\n")
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return try? AttributedString(markdown: text)
    }
}
