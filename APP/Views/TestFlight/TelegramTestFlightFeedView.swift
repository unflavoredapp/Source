import SwiftUI

/// Browse + search public TestFlight join links posted to Telegram channels (e.g. @TestFlight1110).
struct TelegramTestFlightFeedView: View {
    @StateObject private var feed = TelegramTestFlightFeed.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var channelInput = TelegramTestFlightFeed.defaultChannel
    @State private var actionsTarget: TelegramTestFlightInvite?
    @State private var missingIPAAlert = false
    @State private var joiningCode: String?
    @State private var joinAlertTitle = ""
    @State private var joinAlertMessage = ""
    @State private var showJoinAlert = false

    private var filtered: [TelegramTestFlightInvite] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return feed.invites }
        return feed.invites.filter { $0.searchBlob.contains(needle) }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                channelBar
                searchBar
                content
            }
            .background(themeManager.backgroundColor.ignoresSafeArea())

            if let target = actionsTarget {
                LibraryAppActionsOverlay(
                    title: target.name,
                    onDecrypt: { handleDecrypt(target) },
                    onSign: { handleSign(target) },
                    onDismiss: {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                            actionsTarget = nil
                        }
                    }
                )
                .environmentObject(themeManager)
                .zIndex(10)
            }
        }
        .task {
            channelInput = feed.channel
            // Refresh when empty or still showing code placeholders from the old parser.
            if feed.invites.isEmpty || feed.invites.contains(where: { !$0.hasResolvedName }) {
                await feed.reload(channel: channelInput)
            }
        }
        .alert("testflight_telegram_need_ipa".localized, isPresented: $missingIPAAlert) {
            Button("ok".localized, role: .cancel) {}
        } message: {
            Text("testflight_telegram_need_ipa_hint".localized)
        }
        .alert(joinAlertTitle, isPresented: $showJoinAlert) {
            Button("ok".localized, role: .cancel) {}
        } message: {
            Text(joinAlertMessage)
        }
    }

    private var channelBar: some View {
        HStack(spacing: 8) {
            Text("@")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("TestFlight1110", text: $channelInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 14, weight: .medium))
                .onSubmit {
                    Task { await feed.reload(channel: channelInput) }
                }
            Button {
                Task { await feed.reload(channel: channelInput) }
            } label: {
                if feed.isLoading {
                    ProgressView()
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(themeManager.accentColor)
            .disabled(feed.isLoading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("testflight_telegram_search_placeholder".localized, text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            )

            Text("testflight_telegram_hint".localized)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var content: some View {
        if feed.isLoading && feed.invites.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("testflight_telegram_loading".localized)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = feed.error, feed.invites.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.secondary)
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("retry".localized) {
                    Task { await feed.reload(channel: channelInput) }
                }
                .buttonStyle(.borderedProminent)
                .tint(themeManager.accentColor)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filtered.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.secondary)
                Text("testflight_telegram_no_matches".localized)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                Section {
                    ForEach(filtered) { invite in
                        inviteRow(invite)
                            .listRowBackground(Color.clear)
                            .onAppear {
                                if invite.id == filtered.last?.id {
                                    Task { await feed.loadMoreIfNeeded() }
                                }
                            }
                    }
                } header: {
                    HStack {
                        Text(String(format: "testflight_telegram_count".localized, filtered.count, feed.invites.count))
                        Spacer()
                        Text("@\(feed.channel)")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .textCase(nil)
                } footer: {
                    if feed.isLoadingMore {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func inviteRow(_ invite: TelegramTestFlightInvite) -> some View {
        HStack(spacing: 12) {
            ownedIcon(invite)
            VStack(alignment: .leading, spacing: 4) {
                Text(invite.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let bundle = invite.bundleId, !bundle.isEmpty {
                    Text(bundle)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(invite.joinURL.absoluteString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let postedAt = invite.postedAt {
                    Text(postedAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if joiningCode == invite.code {
                ProgressView()
                    .frame(width: 16, height: 16)
            } else if invite.isInCatalog || invite.isInstalled {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(invite.isInstalled ? Color.green : themeManager.accentColor)
            } else {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(themeManager.accentColor)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await joinInvite(invite) }
        }
        .onLongPressGesture(minimumDuration: 0.4) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            SoundEffects.play(.tap)
            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                actionsTarget = invite
            }
        }
        .contextMenu {
            Button {
                Task { await joinInvite(invite) }
            } label: {
                Label("testflight_telegram_join".localized, systemImage: "person.badge.plus")
            }
            Button {
                UIPasteboard.general.string = invite.joinURL.absoluteString
            } label: {
                Label("copy".localized, systemImage: "doc.on.doc")
            }
            Button {
                UIApplication.shared.open(invite.joinURL)
            } label: {
                Label("testflight_telegram_open_join".localized, systemImage: "safari")
            }
        }
        .disabled(joiningCode != nil)
    }

    @MainActor
    private func joinInvite(_ invite: TelegramTestFlightInvite) async {
        guard joiningCode == nil else { return }
        SoundEffects.play(.tap)

        if invite.isInCatalog {
            joinAlertTitle = invite.name
            joinAlertMessage = "testflight_telegram_already_joined".localized
            showJoinAlert = true
            return
        }

        guard TestFlightDownloadManager.shared.imported else {
            joinAlertTitle = "testflight_telegram_join".localized
            joinAlertMessage = "testflight_telegram_login_required".localized
            showJoinAlert = true
            return
        }

        joiningCode = invite.code
        defer { joiningCode = nil }

        do {
            let result = try await TestFlightDownloadManager.shared.joinPublicInvite(code: invite.code)
            feed.markJoined(
                code: invite.code,
                name: result.appName,
                bundleID: result.bundleID,
                appID: result.appID
            )
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            SoundEffects.play(.success)
            joinAlertTitle = result.appName ?? invite.name
            joinAlertMessage = "testflight_telegram_join_success".localized
            showJoinAlert = true
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            SoundEffects.play(.error)
            joinAlertTitle = "testflight_telegram_join".localized
            joinAlertMessage = error.localizedDescription
            showJoinAlert = true
        }
    }

    @ViewBuilder
    private func ownedIcon(_ invite: TelegramTestFlightInvite) -> some View {
        ZStack(alignment: .bottomTrailing) {
            inviteIcon(invite)
            if invite.isInstalled || invite.isInCatalog {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(invite.isInstalled ? Color.green : themeManager.accentColor)
                    .background(
                        Circle()
                            .fill(Color(.systemBackground))
                            .frame(width: 12, height: 12)
                    )
                    .offset(x: 3, y: 3)
                    .accessibilityLabel(
                        invite.isInstalled
                            ? "testflight_telegram_installed".localized
                            : "testflight_telegram_in_catalog".localized
                    )
            }
        }
    }

    @ViewBuilder
    private func inviteIcon(_ invite: TelegramTestFlightInvite) -> some View {
        if let iconURL = invite.iconURL {
            ResourceImage(
                url: iconURL,
                pointSize: CGSize(width: 44, height: 44),
                contentMode: .fill,
                cornerRadius: 10,
                showsBorder: true
            )
            .frame(width: 44, height: 44)
        } else {
            Image("TestFlightIcon")
                .resizable()
                .scaledToFit()
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func handleDecrypt(_ invite: TelegramTestFlightInvite) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
            actionsTarget = nil
        }

        if let request = matchingCompletedDownload(for: invite) {
            dismissTestFlightCoversThen {
                LibraryDecryptHandoff.shared.trigger(request.id)
            }
            return
        }

        if let app = catalogApp(for: invite) {
            TestFlightDownloadManager.shared.startDownloadFromUI(app: app)
            dismissTestFlightCoversThen {
                TabRouter.shared.select(.downloads)
            }
            return
        }

        missingIPAAlert = true
    }

    private func handleSign(_ invite: TelegramTestFlightInvite) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
            actionsTarget = nil
        }

        if let url = matchingIPAURL(for: invite) {
            dismissTestFlightCoversThen {
                SigningHandoff.shared.send(url, presentSheet: true)
            }
            return
        }

        missingIPAAlert = true
    }

    private func dismissTestFlightCoversThen(_ work: @escaping () -> Void) {
        dismiss()
        NotificationCenter.default.post(name: .closeTestFlightSheets, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func matchingCompletedDownload(for invite: TelegramTestFlightInvite) -> DownloadRequest? {
        let completed = UnifiedDownloadManager.shared.downloadRequests.filter { request in
            request.runtime.status == .completed
                && request.localFilePath.map { FileManager.default.fileExists(atPath: $0) } == true
        }

        if let bundle = invite.bundleId, !bundle.isEmpty,
           let byBundle = completed.first(where: {
               $0.bundleIdentifier.caseInsensitiveCompare(bundle) == .orderedSame
           }) {
            return byBundle
        }

        let needle = normalizeName(invite.name)
        guard !needle.isEmpty, !needle.hasPrefix("testflight ") else { return nil }
        return completed.first { request in
            let candidate = normalizeName(request.name)
            return candidate == needle || candidate.contains(needle) || needle.contains(candidate)
        }
    }

    private func matchingIPAURL(for invite: TelegramTestFlightInvite) -> URL? {
        if let request = matchingCompletedDownload(for: invite),
           let path = request.localFilePath {
            return URL(fileURLWithPath: path)
        }

        if let decrypted = matchingDecryptedIPA(for: invite) {
            return decrypted
        }
        return nil
    }

    private func matchingDecryptedIPA(for invite: TelegramTestFlightInvite) -> URL? {
        let folder = DecryptedFilesView.folderURL
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil
        )) ?? []
        let ipas = urls.filter { $0.pathExtension.lowercased() == "ipa" }
        if let bundle = invite.bundleId, !bundle.isEmpty,
           let byBundle = ipas.first(where: {
               $0.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveContains(bundle)
           }) {
            return byBundle
        }
        let needle = normalizeName(invite.name)
        guard !needle.isEmpty else { return nil }
        return ipas.first { url in
            let stem = normalizeName(
                url.lastPathComponent
                    .replacingOccurrences(of: "-decrypted.ipa", with: "")
                    .replacingOccurrences(of: "-PARTIAL.ipa", with: "")
                    .replacingOccurrences(of: ".ipa", with: "")
            )
            return stem == needle || stem.contains(needle) || needle.contains(stem)
        }
    }

    private func catalogApp(for invite: TelegramTestFlightInvite) -> TestFlightApp? {
        let catalog = TestFlightDownloadManager.shared.apps
        if let bundle = invite.bundleId, !bundle.isEmpty,
           let byBundle = catalog.first(where: {
               $0.bundle.caseInsensitiveCompare(bundle) == .orderedSame
           }) {
            return byBundle
        }
        let needle = normalizeName(invite.name)
        guard !needle.isEmpty, !needle.hasPrefix("testflight ") else { return nil }
        return catalog.first { app in
            let candidate = normalizeName(app.name)
            return candidate == needle || candidate.contains(needle) || needle.contains(candidate)
        }
    }

    private func normalizeName(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
