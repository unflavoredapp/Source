import SwiftUI

/// Browse + search public TestFlight join links posted to Telegram channels (e.g. @TestFlight1110).
struct TelegramTestFlightFeedView: View {
    @StateObject private var feed = TelegramTestFlightFeed.shared
    @EnvironmentObject private var themeManager: ThemeManager

    @State private var query = ""
    @State private var channelInput = TelegramTestFlightFeed.defaultChannel

    private var filtered: [TelegramTestFlightInvite] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return feed.invites }
        return feed.invites.filter { $0.searchBlob.contains(needle) }
    }

    var body: some View {
        VStack(spacing: 0) {
            channelBar
            searchBar
            content
        }
        .background(themeManager.backgroundColor.ignoresSafeArea())
        .task {
            channelInput = feed.channel
            // Refresh when empty or still showing code placeholders from the old parser.
            if feed.invites.isEmpty || feed.invites.contains(where: { !$0.hasResolvedName }) {
                await feed.reload(channel: channelInput)
            }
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
                        Button {
                            SoundEffects.play(.tap)
                            UIApplication.shared.open(invite.joinURL)
                        } label: {
                            HStack(spacing: 12) {
                                inviteIcon(invite)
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
                                    HStack(spacing: 6) {
                                        if invite.isInstalled {
                                            statusChip(
                                                title: "testflight_telegram_installed".localized,
                                                color: .green
                                            )
                                        } else if invite.isInCatalog {
                                            statusChip(
                                                title: "testflight_telegram_in_catalog".localized,
                                                color: themeManager.accentColor
                                            )
                                        }
                                        if let postedAt = invite.postedAt {
                                            Text(postedAt, style: .relative)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(themeManager.accentColor)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = invite.joinURL.absoluteString
                            } label: {
                                Label("copy".localized, systemImage: "doc.on.doc")
                            }
                            Button {
                                UIApplication.shared.open(invite.joinURL)
                            } label: {
                                Label("testflight_telegram_open_join".localized, systemImage: "paperplane")
                            }
                        }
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

    private func statusChip(title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}
