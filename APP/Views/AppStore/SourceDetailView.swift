import SwiftUI
import UIKit

/// Per-source repo feed (Delvek-style header + app rows).
struct SourceDetailView: View {
    let source: RepoSource

    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = SourceStore.shared
    @ObservedObject private var storeOutdated = StoreOutdatedCache.shared

    @State private var parsed: RepoParser.ParsedRepo?
    @State private var loading: Bool
    @State private var error: String?
    @State private var search = ""
    @State private var showSearch = false
    @State private var downloading: String?
    @State private var progress: Double = 0
    @State private var sort: Sort = .updated
    @State private var openGroup: AppGroup?
    @State private var openNewsItem: SourceNews?
    @State private var visibleGroupCount = 6
    @AppStorage("browseTwoColumns") private var twoColumns = false
    @State private var groups: [AppGroup]
    @State private var filterTask: Task<Void, Never>?
    @State private var category: AppCategory = .all

    private enum Sort: String, CaseIterable {
        case updated = "Recently updated"
        case name = "Name"
        case size = "Size"
    }

    private var accent: Color { themeManager.accentColor }
    private var floatingTop: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }
    private var current: RepoSource { store.sources.first { $0.id == source.id } ?? source }
    private var appsCaption: String { "\(groups.count.formatted()) Apps" }

    init(source: RepoSource) {
        self.source = source
        let cached = SourceStore.shared.cachedParsedRepo(for: source)
        _parsed = State(initialValue: cached)
        _loading = State(initialValue: cached == nil)
        _groups = State(initialValue: cached?.sorted("Updated") ?? [])
    }

    private var visibleGroups: [AppGroup] { Array(groups.prefix(visibleGroupCount)) }
    private var news: [SourceNews] { parsed?.featuredNews ?? [] }
    private var pairs: [(AppGroup, AppGroup?)] {
        let v = visibleGroups
        return stride(from: 0, to: v.count, by: 2).map { (v[$0], $0 + 1 < v.count ? v[$0 + 1] : nil) }
    }
    private var staffShown: [AppGroup] {
        guard search.trimmingCharacters(in: .whitespaces).isEmpty, let p = parsed else { return [] }
        return category == .all ? p.staff : p.staff.filter { $0.latest.category == category }
    }

    private func recompute(debounce: Bool) {
        filterTask?.cancel()
        guard let p = parsed else { groups = []; return }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let base = p.sorted(
            sort.rawValue == "Name" ? "Name" : (sort.rawValue == "Size" ? "Size" : "Updated")
        )
        let cat = category
        if q.isEmpty && cat == .all {
            groups = base
            return
        }
        filterTask = Task {
            if debounce { try? await Task.sleep(nanoseconds: 120_000_000) }
            guard !Task.isCancelled else { return }
            let out = await Task.detached(priority: .userInitiated) {
                base.filter { g in
                    (cat == .all || g.latest.category == cat)
                        && (q.isEmpty || g.versions.contains { $0.searchKey.contains(q) })
                }
            }.value
            guard !Task.isCancelled else { return }
            groups = out
        }
    }

    /// Reserved height so list content can peek beside/under the floating glass pill.
    /// Leave extra headroom for the taller 3-line account chip (role + premium + code).
    private var topChromeReserve: CGFloat {
        var h: CGFloat = 120
        if showSearch { h += 52 }
        return h
    }

    var body: some View {
        ZStack(alignment: .top) {
            ContentCanvasBackground()
                .environmentObject(themeManager)

            List {
                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .listRowBackground(FlatChrome.canvas)
                        .listRowSeparator(.hidden)
                }
                if loading {
                    HStack {
                        Spacer()
                        ProgressView().tint(accent)
                        Spacer()
                    }
                    .listRowBackground(FlatChrome.canvas)
                    .listRowSeparator(.hidden)
                }
                if !news.isEmpty {
                    newsSection
                        .listRowBackground(FlatChrome.canvas)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 4, trailing: 0))
                }
                if parsed != nil {
                    categoryRow
                        .listRowBackground(FlatChrome.canvas)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 14, trailing: 0))
                }
                if !staffShown.isEmpty {
                    staffSection
                        .listRowBackground(FlatChrome.canvas)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
                }
                if twoColumns {
                    ForEach(pairs, id: \.0.id) { l, r in
                        HStack(alignment: .top, spacing: 12) {
                            gridCard(l)
                            if let r { gridCard(r) } else { Color.clear.frame(maxWidth: .infinity) }
                        }
                        .listRowBackground(FlatChrome.canvas)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .onAppear { loadMoreIfNeeded(current: r ?? l) }
                    }
                } else {
                    ForEach(visibleGroups) { g in
                        appRow(g)
                            .listRowBackground(FlatChrome.canvas)
                            .listRowSeparatorTint(FlatChrome.hairline)
                            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                            .onAppear { loadMoreIfNeeded(current: g) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable { await load() }
            .safeAreaInset(edge: .top, spacing: 0) {
                if floatingTop {
                    Color.clear.frame(height: topChromeReserve)
                }
            }

            // Float over content like the bottom tab pill (glass reads over list, not solid black).
            if floatingTop {
                VStack(spacing: 0) {
                    sourceChrome
                    if showSearch {
                        sourceSearchField
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 8)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(floatingTop ? .hidden : .visible, for: .navigationBar)
        .toolbarBackground(floatingTop ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !floatingTop {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        SourceIcon(
                            url: current.iconURL,
                            side: 24,
                            fallback: current.name,
                            locked: current.isLocked,
                            accent: accent
                        )
                        Text(current.name.uppercased())
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    sourceTrailingActions
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !floatingTop {
                VStack(spacing: 0) {
                    countBar
                    if showSearch {
                        sourceSearchField
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                    }
                }
                .background(FlatChrome.canvas.opacity(0.96))
            }
        }
        .task {
            var cached = store.cachedParsedRepo(for: current)
            if cached == nil { cached = await store.cachedOrDisk(for: current) }
            if let cached {
                parsed = cached
                loading = false
                recompute(debounce: false)
                if let t = current.lastFetched, Date().timeIntervalSince(t) < 600 { return }
            }
            await load(showSpinner: parsed == nil)
        }
        .onChangeCompat(of: search) { _ in visibleGroupCount = 6; recompute(debounce: true) }
        .onChangeCompat(of: sort) { _ in visibleGroupCount = 6; recompute(debounce: false) }
        .onChangeCompat(of: category) { _ in visibleGroupCount = 6; recompute(debounce: false) }
        .onChangeCompat(of: parsed?.apps.count) { _ in recompute(debounce: false) }
        .onChangeCompat(of: visibleGroupCount) { _ in storeOutdated.refresh(groups: visibleGroups) }
        .onChangeCompat(of: groups.count) { _ in storeOutdated.refresh(groups: visibleGroups) }
        .onAppear { storeOutdated.refresh(groups: visibleGroups) }
        .sheet(item: $openNewsItem) { n in newsDetail(n) }
        .sheet(item: $openGroup) { g in
            RepoAppDetailSheet(source: current, group: g)
                .environmentObject(themeManager)
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
    }

    /// Source chrome: ← · icon+name · search/filter · Apps + SIGN IN.
    private var sourceChrome: some View {
        ChromeTopBar(
            title: current.name.uppercased(),
            leadingSystemImage: "chevron.left",
            leadingAction: {
                UISelectionFeedbackGenerator().selectionChanged()
                dismiss()
            },
            accountRowCaption: appsCaption,
            showsAccountRow: true,
            centersTitleInZStack: true,
            trailing: {
                sourceTrailingActions
            },
            accountAccessory: {
                sourceAccountAccessory
            },
            titleLeading: {
                SourceIcon(
                    url: current.iconURL,
                    side: 26,
                    fallback: current.name,
                    locked: current.isLocked,
                    accent: accent
                )
            },
            underTitle: {
                EmptyView()
            }
        )
        .environmentObject(themeManager)
    }

    private var sourceTrailingActions: some View {
        HStack(spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { showSearch.toggle() }
            } label: {
                Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("tab_search".localized)

            Menu {
                ForEach(Sort.allCases, id: \.self) { s in
                    Button(s.rawValue) { sort = s }
                }
                Divider()
                Button {
                    twoColumns = false
                } label: {
                    Label("List", systemImage: twoColumns ? "list.bullet" : "checkmark")
                }
                Button {
                    twoColumns = true
                } label: {
                    Label("Two columns", systemImage: twoColumns ? "checkmark" : "square.grid.2x2")
                }
                Divider()
                Button {
                    Task { await load() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                Link(destination: current.url) {
                    Label("Open repo.json", systemImage: "safari")
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
    }

    private var sourceSearchField: some View {
        TextField("Search \(current.name)", text: $search)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(10)
            .background(FlatChrome.row)
            .foregroundStyle(.white)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(FlatChrome.hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var sourceAccountAccessory: some View {
        if downloading != nil {
            VStack(alignment: .trailing, spacing: 3) {
                Text(InstallFingerprintStore.shared.code)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(accent.opacity(0.18))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(4, geo.size.width * progress))
                    }
                }
                .frame(width: 88, height: 3)
            }
        } else {
            SettingsAccountChip()
                .environmentObject(themeManager)
        }
    }

    private var countBar: some View {
        HStack(spacing: 8) {
            Text(appsCaption)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 6)
            // Host chip + download meter only while an IPA download is applied/in flight.
            if downloading != nil {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(InstallFingerprintStore.shared.code)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(accent.opacity(0.18))
                            Capsule()
                                .fill(accent)
                                .frame(width: max(4, geo.size.width * progress))
                        }
                    }
                    .frame(width: 88, height: 3)
                }
            } else {
                SettingsAccountChip()
                    .environmentObject(themeManager)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.04))
    }

    private var categoryRow: some View {
        let cats = AppCategory.allCases
        let rows = [Array(cats.prefix(4)), Array(cats.dropFirst(4))]
        return VStack(spacing: 5) {
            ForEach(0..<rows.count, id: \.self) { r in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(rows[r], id: \.self) { c in categoryChip(c) }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func categoryChip(_ c: AppCategory) -> some View {
        let on = c == category
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeInOut(duration: 0.15)) { category = c }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: c.icon)
                    .font(.system(size: 9, weight: .bold))
                Text(c.title)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .kerning(0.2)
                if let n = parsed?.categoryCounts[c] {
                    Text("\u{00B7} \(n)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .opacity(on ? 0.8 : 0.55)
                }
            }
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(on ? accent : .white)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(on ? accent.opacity(0.18) : Color.white.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(on ? accent.opacity(0.7) : FlatChrome.hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private var staffSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "star.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(accent)
                Text("STAFF PICKS")
                    .font(.system(size: 14, weight: .bold))
                    .kerning(2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(staffShown) { g in
                        let a = g.latest
                        Button { openGroup = g } label: {
                            HStack(spacing: 14) {
                                SourceIcon(url: a.iconURL, side: 64, fallback: a.name, accent: accent)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(a.name)
                                        .font(.system(size: 18, weight: .bold))
                                        .foregroundStyle(accent)
                                        .lineLimit(1)
                                    Text(oneLine(a.description.isEmpty ? a.subtitle : a.description))
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .frame(width: 320, height: 96)
                            .background(accent.opacity(0.10))
                            .overlay(alignment: .topTrailing) {
                                if storeOutdated.isOutdated(g.bundle) {
                                    Text("STORE")
                                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(Color.orange.opacity(0.92))
                                        .foregroundStyle(.black)
                                        .clipShape(Capsule())
                                        .padding(8)
                                } else {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(accent)
                                        .padding(10)
                                }
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(accent.opacity(0.55), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func oneLine(_ t: String) -> String {
        t.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func gridCard(_ g: AppGroup) -> some View {
        let app = g.latest
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                SourceIcon(url: app.iconURL, side: 32, fallback: app.name, accent: accent)
                Spacer(minLength: 2)
                if storeOutdated.isOutdated(g.bundle) {
                    Text("STORE")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.22))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())
                        .lineLimit(1)
                        .fixedSize()
                } else if app.isBetaBuild {
                    Text("BETA")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.18))
                        .foregroundStyle(accent)
                        .clipShape(Capsule())
                        .lineLimit(1)
                        .fixedSize()
                }
                Button { openGroup = g } label: {
                    Image(systemName: "info")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(accent)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            Text(app.name)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(app.bundle)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .bottom, spacing: 6) {
                Text(oneLine(app.description.isEmpty ? app.subtitle : app.description))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(app.version)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 118, maxHeight: 118, alignment: .topLeading)
        .background(FlatChrome.canvas)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accent.opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { openGroup = g }
        .contextMenu {
            Button {
                Task { await download(app) }
            } label: {
                Label("Download", systemImage: "arrow.down")
            }
            .disabled(downloading != nil || app.downloadURL == nil)
        }
    }

    private var newsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(parsed?.news.isEmpty == false ? "NEWS" : "FEATURED")
                .font(.system(size: 12, weight: .bold))
                .kerning(1.5)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(news) { n in newsCard(n) }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func newsCard(_ n: SourceNews) -> some View {
        let tint = Color.fromTint(n.tintHex) ?? accent
        return Button { openNewsItem = n } label: {
            ZStack(alignment: .bottomLeading) {
                AsyncImage(url: n.imageURL) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFill()
                    } else {
                        tint.opacity(0.25)
                    }
                }
                .frame(width: 250, height: 118)
                .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 3) {
                    Text(n.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !n.caption.isEmpty {
                        Text(n.caption)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(2)
                    }
                }
                .padding(12)
            }
            .frame(width: 250, height: 118)
            .background(tint.opacity(0.2))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(tint.opacity(0.5), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func newsDetail(_ n: SourceNews) -> some View {
        let tint = Color.fromTint(n.tintHex) ?? accent
        let group = n.appID.flatMap { parsed?.group(bundle: $0) }
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    AsyncImage(url: n.imageURL) { phase in
                        if let img = phase.image {
                            img.resizable().scaledToFill()
                        } else {
                            tint.opacity(0.25)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .clipped()
                    VStack(alignment: .leading, spacing: 10) {
                        Text(n.title)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                        if !n.date.isEmpty {
                            Text(n.date)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        if !n.caption.isEmpty {
                            Text(n.caption)
                                .font(.system(size: 16))
                                .foregroundStyle(.white.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !n.description.isEmpty && n.description != n.caption {
                            Text(n.description)
                                .font(.system(size: 15))
                                .foregroundStyle(.white.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let g = group {
                            Button {
                                openNewsItem = nil
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                    openGroup = g
                                }
                            } label: {
                                Text("View \(g.latest.name)")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(accent)
                                    .clipShape(Capsule())
                            }
                            .padding(.top, 6)
                        }
                        if let u = n.url {
                            Button { UIApplication.shared.open(u) } label: {
                                Text("Open link")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .overlay(Capsule().stroke(accent, lineWidth: 1.5))
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
            }
            .background(FlatChrome.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { openNewsItem = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func appRow(_ g: AppGroup) -> some View {
        let app = g.latest
        let have = IPAInbox.has(app)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                SourceIcon(url: app.iconURL, side: 56, fallback: app.name, accent: accent)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(app.name)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if let storeVer = storeOutdated.storeVersionLabel(for: g.bundle) {
                            Text("Store \(storeVer)")
                                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .kerning(0.5)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.22))
                                .foregroundStyle(.orange)
                                .clipShape(Capsule())
                        } else if app.isBetaBuild {
                            Text("BETA")
                                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .kerning(0.5)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(accent.opacity(0.18))
                                .foregroundStyle(accent)
                                .clipShape(Capsule())
                        } else if g.versions.count > 1 {
                            Text("\(g.versions.count) versions")
                                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .kerning(0.5)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(accent.opacity(0.16))
                                .foregroundStyle(accent)
                                .clipShape(Capsule())
                        }
                    }
                    if !app.description.isEmpty {
                        ScrollView(.vertical, showsIndicators: false) {
                            Text(app.description)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 36)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { openGroup = g }

                VStack(alignment: .trailing, spacing: 6) {
                    Text(app.sizeMB)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Button {
                        Task { await download(app) }
                    } label: {
                        Group {
                            if downloading == app.id {
                                ZStack {
                                    Circle().stroke(accent.opacity(0.25), lineWidth: 3)
                                    Circle()
                                        .trim(from: 0, to: max(0.05, progress))
                                        .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }
                            } else if have {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 22, weight: .bold))
                            } else {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 20, weight: .bold))
                            }
                        }
                        .frame(width: 30, height: 30)
                        .foregroundStyle(accent)
                    }
                    .disabled(downloading != nil || app.downloadURL == nil)

                    Text(app.version)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { openGroup = g }

            if !app.screenshots.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(app.screenshots.prefix(8).enumerated()), id: \.offset) { _, u in
                            AsyncImage(url: u) { phase in
                                if let img = phase.image {
                                    img.resizable().scaledToFill()
                                } else {
                                    FlatChrome.row.overlay(ProgressView().tint(accent))
                                }
                            }
                            .frame(width: 126, height: 270)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(FlatChrome.hairline, lineWidth: 1)
                            )
                            .onTapGesture { openGroup = g }
                        }
                    }
                }
            }
        }
    }

    private func load(showSpinner: Bool = true) async {
        if showSpinner { loading = true }
        error = nil
        let hadData = parsed != nil
        do {
            parsed = try await store.fetch(current)
        } catch {
            self.error = error.localizedDescription
        }
        if showSpinner || !hadData { visibleGroupCount = 6 }
        loading = false
        recompute(debounce: false)
    }

    private func loadMoreIfNeeded(current group: AppGroup) {
        guard group.id == visibleGroups.last?.id, visibleGroupCount < groups.count else { return }
        visibleGroupCount = min(visibleGroupCount + 6, groups.count)
    }

    private func download(_ app: SourceApp) async {
        downloading = app.id
        progress = 0
        error = nil
        let sourceURL = app.downloadURL?.absoluteString
        ActivityLogStore.shared.downloadStarted(
            name: app.name,
            bundleID: app.bundle,
            version: app.version,
            source: sourceURL.map { "Repo · \($0)" } ?? "Repo · \(current.name)"
        )
        do {
            let dest = try await IPADownloader.shared.download(app) { p in
                Task { @MainActor in progress = p }
            }
            await IPAInbox.storeIcon(for: app)
            ActivityLogStore.shared.downloadFinished(
                name: app.name,
                bundleID: app.bundle,
                version: app.version,
                source: sourceURL.map { "Repo · \($0)" } ?? "Repo · \(current.name)",
                path: dest.path,
                bytes: (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64),
                success: true
            )
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            SigningHandoff.shared.send(dest)
            TabRouter.shared.select(.sign)
        } catch {
            ActivityLogStore.shared.downloadFinished(
                name: app.name,
                bundleID: app.bundle,
                version: app.version,
                source: sourceURL.map { "Repo · \($0)" } ?? "Repo · \(current.name)",
                path: nil,
                bytes: nil,
                success: false,
                error: error.localizedDescription
            )
            self.error = error.localizedDescription
        }
        downloading = nil
    }
}
