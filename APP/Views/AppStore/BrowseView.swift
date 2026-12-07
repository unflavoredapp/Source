import SwiftUI
import UIKit

/// Browse tab root — repo.json sources list (Delvek-style). Tap a source to open its feed.
struct BrowseView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var store = SourceStore.shared

    @State private var isEditing = false
    @State private var showAddSource = false
    @State private var newURL = ""
    @State private var addError: String?
    @State private var path = NavigationPath()
    @State private var showAppearance = false
    @State private var showSearch = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    private var floatingTop: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }
    private var accent: Color { themeManager.accentColor }

    private var visibleSources: [RepoSource] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.sources }
        return store.sources.filter {
            $0.name.lowercased().contains(q)
                || $0.description.lowercased().contains(q)
                || ($0.url.host?.lowercased().contains(q) ?? false)
        }
    }

    private var topChromeReserve: CGFloat {
        var h: CGFloat = 108
        if showSearch { h += 44 }
        return h
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .top) {
                ContentCanvasBackground()
                    .environmentObject(themeManager)

                Group {
                    if store.sources.isEmpty {
                        emptyState
                    } else if visibleSources.isEmpty {
                        filteredEmptyState
                    } else {
                        List {
                            ForEach(visibleSources) { source in
                                Button {
                                    path.append(source)
                                } label: {
                                    RepoSourceRowView(source: source, accent: accent)
                                }
                                .buttonStyle(.plain)
                                // Match SourceDetail / Browse app lists — let ContentCanvasBackground show through.
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(FlatChrome.hairline)
                                .swipeActions {
                                    if !source.isLocked {
                                        Button(role: .destructive) {
                                            store.remove(source)
                                        } label: {
                                            Label("Remove", systemImage: "trash")
                                        }
                                    }
                                }
                                .deleteDisabled(source.isLocked)
                                .moveDisabled(source.isLocked)
                            }
                            .onDelete { idx in
                                idx.map { visibleSources[$0] }
                                    .filter { !$0.isLocked }
                                    .forEach(store.remove)
                            }
                            .onMove { indices, destination in
                                // Reorder only against the unfiltered store list.
                                guard search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                                store.move(from: indices, to: destination)
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .environment(\.editMode, .constant(isEditing ? .active : .inactive))
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if floatingTop && path.isEmpty {
                        Color.clear.frame(height: topChromeReserve)
                    }
                }

                if floatingTop && path.isEmpty {
                    ChromeTopBar(
                        title: "sources_title".localized,
                        leadingSystemImage: FlatChrome.symbol(.theme),
                        leadingAction: {
                            UISelectionFeedbackGenerator().selectionChanged()
                            AccountChromeController.shared.panelShown = false
                            ThemePaletteController.shared.panelShown.toggle()
                        },
                        showsAccountRow: true,
                        centersTitleInZStack: true,
                        trailing: {
                            browseTrailingActions(accented: true)
                        },
                        accountAccessory: {
                            SettingsAccountChip()
                                .environmentObject(themeManager)
                        },
                        leadingAccessory: {
                            browseEllipsisButton(accented: true)
                        },
                        attachedFooter: {
                            if showSearch {
                                ChromeConnectedSearchField(
                                    text: $search,
                                    placeholder: "Search sources",
                                    onSubmit: {
                                        submitBrowseSearch()
                                    }
                                )
                                .focused($searchFocused)
                                .padding(.horizontal, 12)
                                .padding(.top, 2)
                                .padding(.bottom, 8)
                                .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                    )
                    .environmentObject(themeManager)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                }
            }
            .navigationTitle(floatingTop ? "" : "sources_title".localized)
            .navigationBarTitleDisplayMode(floatingTop ? .inline : .large)
            // Hide system bar for the whole stack when floating — source detail owns ChromeTopBar.
            .toolbar(floatingTop ? .hidden : .automatic, for: .navigationBar)
            .toolbarBackground(floatingTop ? .hidden : .visible, for: .navigationBar)
            .navigationDestination(for: RepoSource.self) { source in
                SourceDetailView(source: source)
                    .environmentObject(themeManager)
                    .environmentObject(tabBarStyleManager)
            }
            .toolbar {
                if !floatingTop, path.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        browseEllipsisButton(accented: false)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        browseTrailingActions(accented: false)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !floatingTop, path.isEmpty, showSearch {
                    ChromeConnectedSearchField(
                        text: $search,
                        placeholder: "Search sources",
                        onSubmit: { submitBrowseSearch() }
                    )
                    .focused($searchFocused)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(FlatChrome.canvas.opacity(0.96))
                }
            }
            .alert("Add source", isPresented: $showAddSource) {
                TextField("https://example.com/repo.json", text: $newURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Add") { addSource() }
                Button("Cancel", role: .cancel) {
                    newURL = ""
                    addError = nil
                }
            } message: {
                Text(addError ?? "Paste a repo.json URL (AltStore, Feather, DELvEK formats).")
            }
            .navigationDestinationCompat(isPresented: $showAppearance) {
                AppearanceView()
                    .environmentObject(themeManager)
                    .environmentObject(tabBarStyleManager)
            }
            .task { await store.prefetchSources() }
        }
    }

    /// Vertical ⋮ sits on the left with the theme icon.
    private func browseEllipsisButton(accented: Bool) -> some View {
        Button {
            withAnimation { isEditing.toggle() }
        } label: {
            if isEditing {
                Text("done".localized)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accented ? accent : .secondary)
            } else {
                ChromeEllipsisIcon(accented: accented)
                    .environmentObject(themeManager)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isEditing ? "done".localized : "edit".localized)
    }

    private func browseTrailingActions(accented: Bool) -> some View {
        HStack(spacing: 14) {
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    showSearch.toggle()
                    if !showSearch {
                        search = ""
                        searchFocused = false
                    }
                }
                if showSearch {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        searchFocused = true
                    }
                }
            } label: {
                Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accented ? accent : .secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("tab_search".localized)

            Button {
                showAddSource = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accented ? accent : .secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("sources_add".localized)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
            Text("sources_empty".localized)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("sources_add".localized) {
                showAddSource = true
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filteredEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
            Text("no_results".localized)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func submitBrowseSearch() {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        // No local source match → hand the query to App Store search (DELvEKBot).
        if visibleSources.isEmpty {
            NotificationCenter.default.post(
                name: Notification.Name("BrowseOpenAppStoreSearch"),
                object: nil,
                userInfo: ["term": q]
            )
            TabRouter.shared.select(.decrypt)
        }
    }

    private func addSource() {
        let s = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: s), u.scheme?.hasPrefix("http") == true else {
            addError = "That isn't a valid URL."
            showAddSource = true
            return
        }
        let src = RepoSource(
            id: "custom-" + UUID().uuidString,
            name: u.host ?? "Source",
            url: u,
            iconURL: nil,
            description: "",
            author: nil
        )
        store.add(src)
        newURL = ""
        addError = nil
        Task { _ = try? await store.fetch(src) }
    }
}

private struct RepoSourceRowView: View {
    let source: RepoSource
    let accent: Color

    var body: some View {
        HStack(spacing: 14) {
            SourceIcon(url: source.iconURL, side: 52, fallback: source.name, locked: source.isLocked, accent: accent)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if source.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(accent)
                    }
                }
                Text(source.description.isEmpty ? (source.url.host ?? source.url.absoluteString) : source.description)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let n = source.appCount {
                    Text("\(n) apps")
                        .font(.caption2.monospaced())
                        .foregroundStyle(accent)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "arrow.up.right.square")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.secondary.opacity(0.85))
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
