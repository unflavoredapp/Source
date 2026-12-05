import SwiftUI

/// Settings › AirGuide — fast on-device help with Wi‑Fi-preferred pack sync.
struct SettingsAirGuideView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var guide = AirGuideStore.shared
    @State private var expandedID: String?

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private var tagline: String {
        guide.pack.persona?.tagline?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? AirGuidePersona.tagline
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                headerCard
                searchField
                syncRow
                results
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, tabBottomClearance)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("airguide_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    guide.syncNow()
                } label: {
                    if guide.isSyncing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .accessibilityLabel("airguide_sync_now".localized)
                .disabled(guide.isSyncing)
            }
        }
        .onAppear {
            guide.refreshNetwork()
            guide.syncIfAppropriate()
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "lightbulb.max.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(AirGuidePersona.name)
                        .font(.system(size: 18, weight: .semibold))
                    Text(networkCaption)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            Text(tagline)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(accent)

            Text(AirGuidePersona.greeting(network: guide.networkKind, packVersion: guide.pack.version))
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.88))

            Text(guide.statusMessage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private var networkCaption: String {
        switch guide.networkKind {
        case .wifi: return "airguide_network_wifi".localized
        case .cellular: return "airguide_network_cellular".localized
        case .other: return "airguide_network_other".localized
        case .offline: return "airguide_network_offline".localized
        }
    }

    private var searchField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("airguide_search_placeholder".localized, text: $guide.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !guide.query.isEmpty {
                    Button {
                        guide.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            Text(AirGuidePersona.searchingBlurb(query: guide.query))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var syncRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { guide.wifiOnly },
                set: { guide.wifiOnly = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("airguide_wifi_only".localized)
                        .font(.system(size: 15, weight: .medium))
                    Text("airguide_wifi_only_hint".localized)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            Button {
                guide.syncNow()
            } label: {
                HStack {
                    Image(systemName: "arrow.down.circle")
                    Text(guide.isSyncing ? "airguide_syncing".localized : "airguide_sync_now".localized)
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(accent)
                .padding(.vertical, 4)
            }
            .disabled(guide.isSyncing)
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private var results: some View {
        let hits = guide.hits
        return VStack(alignment: .leading, spacing: 10) {
            Text(
                guide.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "airguide_topics".localized
                    : "airguide_matches".localized
            )
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.secondary)

            if hits.isEmpty {
                Text(AirGuidePersona.noMatchLine(query: guide.query))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(hits) { hit in
                    entryCard(hit.entry)
                }
            }
        }
    }

    private func entryCard(_ entry: AirGuideStore.Entry) -> some View {
        let open = expandedID == entry.id
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    expandedID = open ? nil : entry.id
                }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        Text(entry.summary)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            if open {
                Text(AirGuidePersona.replyLead(for: entry.title))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)

                Text(entry.body)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                if let voice = entry.voice?.trimmingCharacters(in: .whitespacesAndNewlines), !voice.isEmpty {
                    Text("— \(AirGuidePersona.name)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                    Text(voice)
                        .font(.system(size: 13, weight: .medium))
                        .italic()
                        .foregroundStyle(.primary.opacity(0.85))
                }

                if !entry.tags.isEmpty {
                    Text(entry.tags.joined(separator: " · "))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accent.opacity(0.9))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

private extension String {
    var nilIfEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
