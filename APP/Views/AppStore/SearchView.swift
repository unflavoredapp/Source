import SwiftUI
import UIKit

struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct UIKitTextField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var onEditingChanged: ((Bool) -> Void)?
    var onCommit: (() -> Void)?
    var onTextChange: ((String) -> Void)?

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 34))
        textField.placeholder = placeholder
        textField.font = .systemFont(ofSize: 17)
        textField.textColor = .label
        textField.clearButtonMode = .never
        textField.autocorrectionType = .no
        textField.autocapitalizationType = .none
        textField.spellCheckingType = .no
        textField.returnKeyType = .search
        textField.enablesReturnKeyAutomatically = true
        textField.delegate = context.coordinator
        textField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textField.setContentCompressionResistancePriority(.required, for: .vertical)
        textField.setContentHuggingPriority(.required, for: .vertical)
        textField.addTarget(
            context.coordinator,
            action: #selector(Coordinator.textDidChange(_:)),
            for: .editingChanged
        )
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
        if uiView.placeholder != placeholder {
            uiView.placeholder = placeholder
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UITextFieldDelegate {
        var parent: UIKitTextField

        init(_ parent: UIKitTextField) {
            self.parent = parent
        }

        @objc func textDidChange(_ textField: UITextField) {
            let newText = textField.text ?? ""
            if parent.text != newText {
                parent.text = newText
                parent.onTextChange?(newText)
            }
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.onEditingChanged?(true)
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            parent.onEditingChanged?(false)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onCommit?()
            textField.resignFirstResponder()
            return true
        }
    }
}

struct SearchTimeoutError: Error {}

final class SearchResultCache: @unchecked Sendable {
    static let shared = SearchResultCache()
    private let lock = NSLock()
    private var memory: [String: [iTunesSearchResult]] = [:]
    private var order: [String] = []
    private let maxEntries = 40
    private let maxAge: TimeInterval = 2 * 60 * 60

    func get(_ key: String) -> [iTunesSearchResult]? {
        lock.lock()
        if let hit = memory[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        guard let persisted = DiskCache.shared.read([iTunesSearchResult].self, key: "search_\(key)", maxAge: maxAge),
              !persisted.isEmpty else { return nil }
        lock.lock(); memory[key] = persisted; lock.unlock()
        return persisted
    }

    func set(_ results: [iTunesSearchResult], for key: String) {
        guard !results.isEmpty else { return }

        lock.lock()
        memory[key] = results
        order.removeAll { $0 == key }
        order.append(key)
        var evicted: [String] = []
        while order.count > maxEntries {
            let old = order.removeFirst()
            memory.removeValue(forKey: old)
            evicted.append(old)
        }
        lock.unlock()

        DiskCache.shared.write(results, key: "search_\(key)")
        for old in evicted { DiskCache.shared.remove(key: "search_\(old)") }
    }

}

final class VersionListCache: @unchecked Sendable {
    static let shared = VersionListCache()
    private let lock = NSLock()
    /// Keyed by `"\(trackId):\(deviceFamily.persistenceToken)"` so phone history
    /// never leaks into TV/Mac/Watch/Vision version sheets.
    private var storage: [String: [StoreAppVersion]] = [:]
    /// Soft cache for UI refresh; owned-history union still reads older disk entries.
    private let maxAge: TimeInterval = 6 * 60 * 60
    /// Keep pre-delist history around so re-listed owned apps don't lose older evids.
    private let ownedHistoryMaxAge: TimeInterval = 180 * 24 * 60 * 60

    private func memoryKey(_ trackId: Int, _ family: DeviceFamily) -> String {
        "\(trackId):\(family.persistenceToken)"
    }

    private func diskKey(_ trackId: Int, _ family: DeviceFamily) -> String {
        "versions_\(trackId)_\(family.persistenceToken)"
    }

    static func isUsable(_ versions: [StoreAppVersion]) -> Bool {
        versions.count > 1 || versions.contains { !$0.versionId.isEmpty }
    }

    func get(_ trackId: Int, deviceFamily: DeviceFamily = .phone) -> [StoreAppVersion]? {
        let key = memoryKey(trackId, deviceFamily)
        lock.lock()
        if let hit = storage[key] {
            lock.unlock()
            return Self.isUsable(hit) ? hit : nil
        }
        lock.unlock()

        guard let persisted = DiskCache.shared.read(
            [StoreAppVersion].self,
            key: diskKey(trackId, deviceFamily),
            maxAge: ownedHistoryMaxAge
        ), Self.isUsable(persisted) else { return nil }
        lock.lock(); storage[key] = persisted; lock.unlock()
        return persisted
    }

    /// Union incoming versions with any previously cached history so re-listed
    /// owned apps keep pre-delisting evids Apple no longer returns.
    func set(
        _ versions: [StoreAppVersion],
        for trackId: Int,
        deviceFamily: DeviceFamily = .phone,
        preserveHistory: Bool = false
    ) {
        guard Self.isUsable(versions) || preserveHistory else { return }
        let previous = get(trackId, deviceFamily: deviceFamily) ?? []
        var merged = preserveHistory
            ? Self.union(previous: previous, incoming: versions)
            : versions
        Self.applyPins(&merged, trackId: trackId)
        guard Self.isUsable(merged) else { return }
        let key = memoryKey(trackId, deviceFamily)
        lock.lock(); storage[key] = merged; lock.unlock()
        DiskCache.shared.write(merged, key: diskKey(trackId, deviceFamily))
    }

    static func union(previous: [StoreAppVersion], incoming: [StoreAppVersion]) -> [StoreAppVersion] {
        var byKey: [String: StoreAppVersion] = [:]
        func key(for v: StoreAppVersion) -> String {
            if !v.versionId.isEmpty { return "id:\(v.versionId)" }
            return "ver:\(v.versionString.lowercased())"
        }
        let incomingKeys = Set(incoming.map(key(for:)))
        for v in previous {
            var copy = v
            // Survived only via cache — mark for UI unless already pinned.
            if !incomingKeys.contains(key(for: v)) {
                copy.keptFromBeforeDelist = true
            }
            byKey[key(for: copy)] = copy
        }
        for v in incoming {
            let k = key(for: v)
            if let old = byKey[k] {
                byKey[k] = StoreAppVersion(
                    versionString: v.versionString.isEmpty ? old.versionString : v.versionString,
                    versionId: v.versionId.isEmpty ? old.versionId : v.versionId,
                    isCurrent: v.isCurrent || old.isCurrent,
                    releaseDate: v.releaseDate ?? old.releaseDate,
                    releaseNotes: {
                        let n = v.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        return n.isEmpty ? old.releaseNotes : v.releaseNotes
                    }(),
                    keptFromBeforeDelist: false,
                    isPinned: old.isPinned || v.isPinned
                )
            } else {
                byKey[k] = v
            }
        }
        var merged = Array(byKey.values)
        merged.normalizeVersionOrder()
        return merged
    }

    static func applyPins(_ versions: inout [StoreAppVersion], trackId: Int) {
        for i in versions.indices {
            let pinned = VersionPinStore.isPinned(trackId: trackId, version: versions[i])
            versions[i].isPinned = pinned
        }
        versions.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return false
        }
        versions.normalizeVersionOrder()
    }

}

/// Durable pin set so re-listed owned apps keep selected pre-delist evids visible.
enum VersionPinStore {
    private static let key = "APP.pinnedVersionEvids"

    private static func token(trackId: Int, version: StoreAppVersion) -> String {
        if !version.versionId.isEmpty { return "\(trackId)|id:\(version.versionId)" }
        return "\(trackId)|ver:\(version.versionString.lowercased())"
    }

    static func isPinned(trackId: Int, version: StoreAppVersion) -> Bool {
        let set = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        return set.contains(token(trackId: trackId, version: version))
    }

    static func setPinned(_ pinned: Bool, trackId: Int, version: StoreAppVersion) {
        var set = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let t = token(trackId: trackId, version: version)
        if pinned { set.insert(t) } else { set.remove(t) }
        UserDefaults.standard.set(Array(set), forKey: key)
    }
}

func withTimeout<T>(seconds: Double, operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in

        group.addTask {
            try await operation()
        }

        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw SearchTimeoutError()
        }

        defer { group.cancelAll() }

        guard let result = try await group.next() else { throw SearchTimeoutError() }
        return result
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        y += rowHeight
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

final class ScrollVelocityTracker: ObservableObject {
    private var lastOffset: CGFloat = 0
    private var lastTime = Date()
    @Published var isFast = false

    func update(offset: CGFloat, threshold: CGFloat = 800) {
        let now = Date()
        let timeDiff = now.timeIntervalSince(lastTime)
        if timeDiff > 0 {
            let velocity = abs(offset - lastOffset) / timeDiff
            let fast = velocity > threshold
            if fast != isFast { isFast = fast }
        }
        lastOffset = offset
        lastTime = now
    }
}

struct SearchView: SwiftUI.View {
    /// When presented as a sheet/cover (e.g. from Browse), show a Done control.
    var showsDismissButton: Bool = false

    @AppStorage("searchKey") var searchKey = ""
    @AppStorage("searchHistory") var searchHistoryData = Data()
    @FocusState var searchKeyFocused
    @State var searchType = DeviceFamily.phone
    @EnvironmentObject var themeManager: ThemeManager
    @EnvironmentObject var tabBarStyleManager: TabBarStyleManager
    @Environment(\.dismiss) private var dismiss

    private var searchBarBackgroundColor: Color {
        FlatChrome.row
    }
    @EnvironmentObject var appStore: AppStore
    @StateObject private var sessionManager = SessionManager.shared
    @State var searching = false

    @State var showLoginSheet = false
    @State var showAccountSheet = false
    @State private var showPurchasedSheet = false
    @State var showDirectSheet = false
    @State var directInput = ""
    @State private var delistedHistory: [DirectoryEntry] = []
    @State private var delistedLiveResults: [iTunesSearchResult] = []
    @State private var delistedSearching = false
    @State private var delistedSearchTask: Task<Void, Never>?
    /// trackId / bundleId → artwork URL for Pinned + History rows missing icons.
    @State private var delistedIconURLs: [String: String] = [:]
    @State private var delistedIconEnrichTask: Task<Void, Never>?
    @State private var showTestFlightSheet = false
    @State private var showAppearance = false
    /// Opens DecryptConsoleView directly (skips the Import IPA inbox list).
    @State private var decryptConsoleJob: DecryptJob?
    @State private var showDecryptImporter = false
    @State private var decryptShareItem: ShareFile?
    /// Sign after decrypt/CTL cover dismisses (avoid stacking fullScreenCovers).
    @State private var pendingDecryptSignURL: URL?
    /// Jailbreak AppStoreCTL install → decrypted IPA session.
    @State private var appStoreCtlSession: AppStoreCtlSession?
    /// App waiting to start CTL after the version sheet dismisses (fullScreenCover can't stack on sheet).
    @State private var pendingAppStoreCtlApp: iTunesSearchResult?
    @ObservedObject private var appStoreCtl = AppStoreCtl.shared
    @AppStorage(AppStoreCtl.preferredKey) private var preferAppStoreCtl = false

    @State var isDownloading = false

    @State var purchasingTrackId: Int?
    @State private var purchasedTrackIds: Set<Int> = []

    @State var searchResult: [iTunesSearchResult] = []
    @State var legacyResults: [iTunesSearchResult] = []
    private let pageSize = 50
    @State var searchHistory: [String] = []
    @State var searchError: String? = nil
    /// After a finished search with no hits: empty catalog vs unsupported device family.
    @State private var catalogEmptyState: CatalogEmptyState? = nil
    @State var searchSuggestions: [String] = []

    private enum CatalogEmptyState: Equatable {
        case emptyCatalog(family: DeviceFamily, query: String)
        case familyUnsupported(family: DeviceFamily)
    }
    @State var isFetchingSuggestions: Bool = false
    @State var showSearchSuggestions = false
    @StateObject private var suggestionsDebounce = Debounce(delay: 0.1)
    private let searchSuggestionsCache = LRUCache<String, [String]>(capacity: 50)
    @StateObject var vm = AppStore.this
    @State private var animateLogo = false
    @StateObject private var scrollTracker = ScrollVelocityTracker()

    @State var showVersionPicker = false
    @State var selectedApp: iTunesSearchResult?
    @State var availableVersions: [StoreAppVersion] = []
    @State var versionHistory: [iTunesClient.AppVersionInfo] = []
    @State private var selectedVersionId: String = ""
    /// Latest Store offer per device family for the open app detail.
    @State private var devicePackageOffers: [StorePlatformVersionLookup.DeviceOffer] = []
    @State private var isLoadingDevicePackages = false
    /// Active in-sheet download — versions hide and the K-line graph shows while this is set.
    @State private var detailDownloadRequest: DownloadRequest?
    /// First N version rows stay in the initial viewport; extras scroll inside a capped list.
    private static let versionsPreviewCap = 5
    /// Tall enough for version + date + scrollable changelog + size.
    private static let versionRowHeight: CGFloat = 118
    private static let versionChangelogHeight: CGFloat = 52
    private static let descriptionScrollHeight: CGFloat = 90

    @State private var showPurchaseAlert: Bool = false
    @State private var purchaseAlertText: String = ""
    @State var isLoadingVersions = false
    @State var versionError: String?
    /// Mag expands into App Store search field under the chrome bar.
    @State private var storeTopSearchExpanded = false

    private var floatingTop: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }

    var body: some SwiftUI.View {
        NavigationStack {
            ZStack {
                ContentCanvasBackground()
                    .environmentObject(themeManager)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        searchResultsSection
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(
                        GeometryReader { geometry in
                            Color.clear
                                .preference(key: ScrollOffsetPreferenceKey.self, value: geometry.frame(in: .named("scroll")).origin.y)
                        }
                    )
                    .onPreferenceChange(ScrollOffsetPreferenceKey.self) { value in
                        scrollTracker.update(offset: value)
                    }
                }
                .scrollDismissesKeyboard(.immediately)
                .coordinateSpace(name: "scroll")
                .refreshable {
                    if !searchKey.isEmpty {
                        await performSearch()
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if floatingTop {
                        // The account chip now has a third line for live Premium time,
                        // so reserve a little more room to keep the floating chrome
                        // from crowding or overlapping the first content row.
                        Color.clear.frame(height: storeTopSearchExpanded ? 180 : 124)
                    }
                }
                .overlay(alignment: .top) {
                    if floatingTop {
                        ChromeTopBar(
                            title: "tab_decrypt".localized,
                            leadingSystemImage: FlatChrome.symbol(.theme),
                            leadingAction: {
                                UISelectionFeedbackGenerator().selectionChanged()
                                AccountChromeController.shared.panelShown = false
                                ThemePaletteController.shared.panelShown.toggle()
                            },
                            showsAccountRow: true,
                            centersTitleInZStack: true,
                            trailing: {
                                searchChromeTrailing
                            },
                            accountAccessory: {
                                decryptChromeAccountStrip
                            },
                            titleLeading: {
                                Image("AppLogo")
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 26, height: 26)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            },
                            underTitle: {
                                Button {
                                    showDirectSheet = true
                                } label: {
                                    Text("delisted_apps_short".localized)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(themeManager.accentColor)
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("legacy_apps_delisted".localized)
                            },
                            leadingAccessory: {
                                searchChromeLeadingCluster
                            },
                            attachedFooter: {
                                if storeTopSearchExpanded {
                                    decryptSearchField
                                        .padding(.horizontal, 12)
                                        .padding(.top, 2)
                                        .padding(.bottom, 8)
                                        .transition(.move(edge: .top).combined(with: .opacity))
                                }
                            },
                            appliesFloatingChrome: true
                        )
                        .environmentObject(themeManager)
                    }
                }
            }
            .navigationTitle(floatingTop ? "" : "AirShare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(floatingTop && !showsDismissButton ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if showsDismissButton {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("done".localized) { dismiss() }
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                if !floatingTop {
                    ToolbarItem(placement: .topBarLeading) {
                        searchChromeLeadingCluster
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        searchChromeTrailing
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("BrowseOpenAppStoreSearch"))) { note in
                if let term = note.userInfo?["term"] as? String, !term.isEmpty {
                    searchKey = term
                    storeTopSearchExpanded = true
                    Task { await performSearch() }
                }
            }
            .sheet(isPresented: $showVersionPicker, onDismiss: {
                // Present CTL cover only after the version sheet is gone — iOS won't
                // show a parent fullScreenCover while that sheet is still up.
                if let app = pendingAppStoreCtlApp {
                    pendingAppStoreCtlApp = nil
                    presentAppStoreCtl(app)
                }
            }) {
                versionPickerSheet
                    .environmentObject(appStore)
                    .environmentObject(themeManager)
            }
            .fullScreenCover(isPresented: $showPurchasedSheet) {
                NavigationView {
                    PurchasedView(onClose: { showPurchasedSheet = false })
                        .environmentObject(appStore)
                        .environmentObject(themeManager)
                        .navigationTitle("tab_purchased".localized)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("done".localized) { showPurchasedSheet = false }
                            }
                        }
                }
                .navigationViewStyle(.stack)
            }
            .fullScreenCover(isPresented: $showAccountSheet) {
                AccountSheetView()
                    .environmentObject(appStore)
                    .environmentObject(themeManager)
            }
            .fullScreenCover(isPresented: $showDirectSheet) {
                directEntrySheet
                    .environmentObject(appStore)
                    .environmentObject(themeManager)
            }
            .fullScreenCover(isPresented: $showTestFlightSheet) {
                // Initial TestFlight surface is Telegram / My Apps sheet (not the old catalog-first UI).
                TFAppsWebSheet()
                    .environmentObject(themeManager)
            }
            .onReceive(NotificationCenter.default.publisher(for: .closeTestFlightSheets)) { _ in
                showTestFlightSheet = false
            }
            .fullScreenCover(isPresented: $showLoginSheet) {
                AddAccountView()
                    .environmentObject(appStore)
                    .environmentObject(themeManager)
            }
            .sheet(isPresented: $showDecryptImporter) {
                DocumentPicker(types: [.item], allowsMultipleSelection: false) { urls in
                    showDecryptImporter = false
                    guard let url = urls.first else { return }
                    Task { await importAndPresentDecryptConsole(url: url) }
                }
            }
            .fullScreenCover(item: $decryptConsoleJob, onDismiss: {
                guard let url = pendingDecryptSignURL else { return }
                pendingDecryptSignURL = nil
                SigningHandoff.shared.send(url, presentSheet: true)
            }) { job in
                SearchDecryptConsoleCover(
                    job: job,
                    accent: themeManager.accentColor,
                    onCancel: { DecryptInboxStore.shared.cancel(job) },
                    onShare: { url in decryptShareItem = ShareFile(url: url) },
                    onClose: {
                        pendingDecryptSignURL = nil
                        decryptConsoleJob = nil
                    },
                    onSign: { url in
                        pendingDecryptSignURL = url
                        decryptConsoleJob = nil
                    }
                )
                .environmentObject(themeManager)
            }
            .fullScreenCover(item: $appStoreCtlSession, onDismiss: {
                guard let url = pendingDecryptSignURL else { return }
                pendingDecryptSignURL = nil
                SigningHandoff.shared.send(url, presentSheet: true)
            }) { session in
                AppStoreCtlConsoleCover(
                    session: session,
                    accent: themeManager.accentColor,
                    onShare: { url in decryptShareItem = ShareFile(url: url) },
                    onClose: {
                        pendingDecryptSignURL = nil
                        appStoreCtlSession = nil
                    },
                    onSign: { url in
                        pendingDecryptSignURL = url
                        appStoreCtlSession = nil
                    }
                )
                .environmentObject(themeManager)
            }
            .sheet(item: $decryptShareItem) { item in
                ActivityView(items: [item.url])
            }
            .navigationDestinationCompat(isPresented: $showAppearance) {
                AppearanceView()
                    .environmentObject(themeManager)
                    .environmentObject(tabBarStyleManager)
            }
        }
        .navigationViewStyle(.stack)
        .onAppear {
            AppStoreCtl.shared.refresh()
            loadSearchHistory()
            sessionManager.startSessionMonitoring()
            animateLogo = true
            if let autoTerm = UserDefaults.standard.string(forKey: "autoSearch"), !autoTerm.isEmpty {
                UserDefaults.standard.removeObject(forKey: "autoSearch")
                searchKey = autoTerm
                storeTopSearchExpanded = true
                Task { await performSearch() }
            }
        }
        .onDisappear {

            sessionManager.stopSessionMonitoring()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("ForceRefreshUI"))) { _ in
            animateLogo = true
        }
        .alert("tips".localized, isPresented: $showPurchaseAlert) {
            Button("got_it".localized, role: .cancel) {}
        } message: {
            Text(purchaseAlertText)
        }
    }

    /// Phone device filter + TestFlight catalog beside the palette on the left.
    private var searchChromeLeadingCluster: some SwiftUI.View {
        HStack(spacing: 8) {
            searchChromeDeviceMenu
            searchChromeTestFlightButton
        }
    }

    private var searchChromeDeviceMenu: some SwiftUI.View {
        Menu {
            ForEach(DeviceFamily.selectableCases, id: \.self) { type in
                Button {
                    selectSearchDeviceFamily(type)
                } label: {
                    HStack {
                        Image(systemName: type.systemImage)
                        Text(type.displayName)
                        if searchType == type {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Image(systemName: searchType.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(themeManager.accentColor)
                .frame(width: 28, height: 28)
        }
        .accessibilityLabel(searchType.displayName)
    }

    private var searchChromeTestFlightButton: some SwiftUI.View {
        Button {
            SoundEffects.play(.tap)
            showTestFlightSheet = true
        } label: {
            Image("TestFlightIcon")
                .resizable()
                .scaledToFit()
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("TestFlight")
    }

    private var searchChromeTrailing: some SwiftUI.View {
        HStack(spacing: 12) {
            Button {
                showPurchasedSheet = true
            } label: {
                Image(systemName: "bag.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(themeManager.accentColor)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("tab_purchased".localized)

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    storeTopSearchExpanded.toggle()
                }
                if storeTopSearchExpanded {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        searchKeyFocused = true
                    }
                } else {
                    searchKeyFocused = false
                }
            } label: {
                Image(systemName: storeTopSearchExpanded ? "xmark" : "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(themeManager.accentColor)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("tab_search".localized)

            Button {
                presentDecryptConsoleOrImporter()
            } label: {
                Image(systemName: "lock.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(themeManager.accentColor)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("decrypt_ipa_inbox".localized)
        }
    }

    private var decryptSearchField: some SwiftUI.View {
        ChromeConnectedSearchField(
            text: $searchKey,
            placeholder: "search_placeholder".localized,
            onSubmit: {
                Task { await performSearch() }
            }
        )
        .focused($searchKeyFocused)
    }

    private var decryptPromoCard: some SwiftUI.View {
        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                storeTopSearchExpanded = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                searchKeyFocused = true
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.open.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(themeManager.accentColor)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 4) {
                    Text("decrypt_store_title".localized)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text("decrypt_store_hint".localized)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(FlatChrome.elevated)
            )
        }
        .buttonStyle(.plain)
    }

    /// Filter chips only — the text field expands from the chrome search button.
    var modernSearchBarFiltersOnly: some SwiftUI.View {
        HStack(spacing: 8) {
            Menu {
                ForEach(DeviceFamily.selectableCases, id: \.self) { type in
                    Button {
                        selectSearchDeviceFamily(type)
                    } label: {
                        HStack {
                            Image(systemName: type.systemImage)
                            Text(type.displayName)
                            if searchType == type {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: searchType.systemImage)
                        .font(.system(size: 14, weight: .medium))
                    Text(searchType.displayName)
                        .font(.caption)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(themeManager.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(themeManager.accentColor.opacity(0.1))
                )
            }

            Spacer()

            Button(action: {
                showDirectSheet = true
            }) {
                Text("delisted_apps_short".localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(themeManager.accentColor)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(themeManager.accentColor.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("legacy_apps_delisted".localized)

            Spacer()

            Button(action: {
                showPurchasedSheet = true
            }) {
                HStack(spacing: 5) {
                    Image(systemName: "bag.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("tab_purchased".localized)
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundColor(themeManager.accentColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .background(Capsule().fill(themeManager.accentColor.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("tab_purchased".localized)
        }
        .padding(.bottom, 4)
    }

    var modernSearchBar: some SwiftUI.View {
        VStack(spacing: 12) {
            modernSearchBarFiltersOnly
        }
        .padding(.top, 4)
    }

    var searchResultsSection: some SwiftUI.View {
        VStack(spacing: 20) {
            if !searchResult.isEmpty {
                Text(String(format: "x_results_found".localized, String(searchResult.count)))
                    .font(.title2)
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
            }

            if let error = searchError {
                searchErrorView(error: error)
            } else if searching {
                searchingIndicator
            } else if searchResult.isEmpty {
                if let catalogEmptyState {
                    catalogEmptyStateView(catalogEmptyState)
                    if !legacyResults.isEmpty { legacyResultsSection }
                } else if legacyResults.isEmpty {
                    emptyStateView
                } else {
                    legacyResultsSection
                }
            } else {
                searchResultsGrid
                if !legacyResults.isEmpty { legacyResultsSection }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }

    var legacyResultsSection: some SwiftUI.View {
        VStack(spacing: 18) {
            Text("legacy_apps_delisted".localized)
                .font(.title3.bold())
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .overlay(alignment: .trailing) {
                    Text("\(legacyResults.count)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.trailing, 4)
                }

            LazyVStack(spacing: 22) {
                ForEach(legacyResults.indices, id: \.self) { index in
                    AnyView(resultCardView(item: legacyResults[index], index: index))
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    struct ProIDHistoryVersion {
        let version: String
        let versionId: String
        let releaseDate: Date?
        init(version: String, versionId: String, releaseDate: Date? = nil) {
            self.version = version
            self.versionId = versionId
            self.releaseDate = releaseDate
        }
    }

    nonisolated func fetchProIDHistory(trackId: Int) async -> [ProIDHistoryVersion] {
        let list = await IPadnVersionSources.fetch(appID: String(trackId))
        return list.map { ProIDHistoryVersion(version: $0.version, versionId: $0.versionId, releaseDate: $0.releaseDate) }
    }
    func fetchLegacyApps(term: String, exclude: Set<String>) async -> [iTunesSearchResult] {
        var results: [iTunesSearchResult] = []
        var seen = Set<Int>()
        // Legacy catalog lookup stays on the signed-in session storefront.
        let region = appStore.sessionStorefrontCountry

        let searchRegions = [region.lowercased()]
        if let termEnc = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            for searchRegion in searchRegions {
                guard let url = URL(string: "https://app.agzy.cn/searchApp?country=\(searchRegion)&name=\(termEnc)&limit=15") else { continue }
                var req = URLRequest(url: url)
                req.timeoutInterval = 12
                req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
                guard let (data, _) = try? await URLSession.shared.data(for: req),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (obj["code"] as? Int) == 200,
                      let arr = obj["data"] as? [[String: Any]] else { continue }

                var candidates: [AgzyCandidate] = []
                for item in arr.prefix(15) {
                    if let candidate = Self.agzyCandidate(from: item) {
                        candidates.append(candidate)
                    }
                }

                let family = searchType
                let hits = await withTaskGroup(of: iTunesSearchResult?.self) { group -> [iTunesSearchResult] in
                    for candidate in candidates {
                        group.addTask {
                            let available = await Self.isAppAvailable(
                                id: candidate.appId,
                                region: region,
                                deviceFamily: family
                            )
                            return available ? nil : candidate.toSearchResult()
                        }
                    }
                    var acc: [iTunesSearchResult] = []
                    for await value in group {
                        if let value { acc.append(value) }
                    }
                    return acc
                }

                for hit in hits where !seen.contains(hit.trackId) {
                    seen.insert(hit.trackId)
                    results.append(hit)
                }
            }
        }

        for entry in NameDirectory.matches(term) {
            guard let candidateId = Int(entry.id), candidateId > 0, !seen.contains(candidateId) else { continue }
            if let decoded = try? await iTunesClient.shared.lookup(
                trackId: candidateId,
                countryCode: region,
                deviceFamily: searchType
            ) {
                if seen.insert(decoded.trackId).inserted { results.append(decoded) }
            } else {
                results.append(Self.delistedResult(fromDirectory: entry))
            }
        }
        // Legacy / directory dumps are phone-oriented — hide incompatible rows for Mac/TV/Watch/Vision.
        return searchType.filterSearchHits(results, source: .curatedOrLegacy)
    }

    private struct AgzyCandidate: Sendable {
        let appId: Int
        let name: String
        let artistName: String
        let icon: String?
        let version: String
        let price: String?
        let summary: String?

        func toSearchResult() -> iTunesSearchResult {
            iTunesSearchResult(
                trackId: appId,
                trackName: name,
                artistName: artistName,
                bundleId: "",
                version: version,
                formattedPrice: price,
                price: 0.0,
                currency: nil,
                trackViewUrl: "https://apps.apple.com/app/id\(appId)",
                artworkUrl60: icon, artworkUrl100: icon, artworkUrl512: icon,
                screenshotUrls: nil, ipadScreenshotUrls: nil,
                description: summary, releaseNotes: nil,
                sellerName: artistName, genres: nil, primaryGenreName: nil, contentAdvisoryRating: nil,
                averageUserRating: nil, userRatingCount: nil, fileSizeBytes: nil, minimumOsVersion: nil,
                currentVersionReleaseDate: nil, releaseDate: nil, isGameCenterEnabled: nil,
                supportedDevices: nil, languageCodesISO2A: nil, advisories: nil, features: nil)
        }
    }

    private static func agzyCandidate(from item: [String: Any]) -> AgzyCandidate? {
        guard let appId = intValue(item["appId"]), appId > 0 else { return nil }
        let name = (item["name"] as? String) ?? ""
        guard !name.isEmpty else { return nil }
        return AgzyCandidate(
            appId: appId,
            name: name,
            artistName: (item["artistName"] as? String) ?? "",
            icon: item["pic"] as? String,
            version: (item["version"] as? String) ?? "",
            price: item["price"] as? String,
            summary: (item["description"] as? String)?.replacingOccurrences(of: "<br>", with: "\n")
        )
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private static func isAppAvailable(
        id: Int,
        region: String,
        deviceFamily: DeviceFamily = .phone
    ) async -> Bool {
        // Treat lookup failures as "available" so we don't falsely mark live apps delisted.
        do {
            return try await iTunesClient.shared.lookup(
                trackId: id,
                countryCode: region,
                deviceFamily: deviceFamily
            ) != nil
        } catch {
            return true
        }
    }

    private static func delistedResult(fromDirectory entry: NameDirectoryEntry) -> iTunesSearchResult {
        let trackId = Int(entry.id) ?? 0
        return iTunesSearchResult(
            trackId: trackId,
            trackName: entry.name,
            artistName: nil,
            bundleId: "",
            version: "",
            formattedPrice: nil, price: 0.0, currency: nil,
            trackViewUrl: "https://apps.apple.com/app/id\(trackId)",
            artworkUrl60: nil, artworkUrl100: nil, artworkUrl512: nil,
            screenshotUrls: nil, ipadScreenshotUrls: nil, description: nil, releaseNotes: nil,
            sellerName: nil, genres: nil, primaryGenreName: nil, contentAdvisoryRating: nil,
            averageUserRating: nil, userRatingCount: nil, fileSizeBytes: nil, minimumOsVersion: nil,
            currentVersionReleaseDate: nil, releaseDate: nil, isGameCenterEnabled: nil,
            supportedDevices: nil, languageCodesISO2A: nil, advisories: nil, features: nil)
    }

    private static func directoryEntry(fromAppdbMetadata metadata: [String: Any]?, bundleId: String) -> DirectoryEntry? {
        guard let metadata else { return nil }
        let name = (metadata["name"] as? String)
            ?? (metadata["trackName"] as? String)
            ?? (metadata["itemName"] as? String) ?? ""
        guard !name.isEmpty else { return nil }
        let version = (metadata["version"] as? String) ?? (metadata["trackVersion"] as? String)
        let icon = (metadata["icon"] as? String)
            ?? (metadata["icon512"] as? String)
            ?? (metadata["artwork"] as? String)
            ?? (metadata["artworkUrl512"] as? String)
        var trackId: Int?
        for key in ["trackId", "itemId", "id"] {
            if let v = metadata[key] as? Int { trackId = v; break }
            if let s = metadata[key] as? String, let v = Int(s), v > 0 { trackId = v; break }
        }
        return DirectoryEntry(bundleId: bundleId, name: name, trackId: trackId,
                              version: version, iconURL: icon, updatedAt: Date())
    }

    private static func legacyResult(from entry: DirectoryEntry) -> iTunesSearchResult? {
        guard !entry.name.isEmpty else { return nil }
        return iTunesSearchResult(
            trackId: entry.trackId ?? 0,
            trackName: entry.name,
            artistName: nil,
            bundleId: entry.bundleId,
            version: entry.version ?? "",
            formattedPrice: nil, price: 0.0, currency: nil,
            trackViewUrl: "https://apps.apple.com/app/id\(entry.trackId ?? 0)",
            artworkUrl60: entry.iconURL, artworkUrl100: entry.iconURL, artworkUrl512: entry.iconURL,
            screenshotUrls: nil, ipadScreenshotUrls: nil, description: nil, releaseNotes: nil,
            sellerName: nil, genres: nil, primaryGenreName: nil, contentAdvisoryRating: nil,
            averageUserRating: nil, userRatingCount: nil, fileSizeBytes: nil, minimumOsVersion: nil,
            currentVersionReleaseDate: nil, releaseDate: nil, isGameCenterEnabled: nil,
            supportedDevices: nil, languageCodesISO2A: nil, advisories: nil, features: nil)
    }

    static func resolveDelistedApp(_ app: iTunesSearchResult) async -> iTunesSearchResult {
        guard app.bundleId.isEmpty, app.trackId > 0,
              let url = URL(string: "https://app.agzy.cn/searchVersion?appid=\(app.trackId)") else { return app }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return app }

        let bundleId = (obj["bundleId"] as? String) ?? ""
        guard !bundleId.isEmpty else { return app }
        let latestVersion = (obj["version"] as? String) ?? ""
        let resolvedName = (obj["name"] as? String) ?? ""
        let icon = app.artworkUrl512 ?? app.artworkUrl100 ?? app.artworkUrl60

        return iTunesSearchResult(
            trackId: app.trackId,
            trackName: app.trackName.isEmpty ? resolvedName : app.trackName,
            artistName: app.artistName,
            bundleId: bundleId,
            version: app.version.isEmpty ? latestVersion : app.version,
            formattedPrice: app.formattedPrice,
            price: app.price,
            currency: app.currency,
            trackViewUrl: app.trackViewUrl,
            artworkUrl60: app.artworkUrl60 ?? icon,
            artworkUrl100: app.artworkUrl100 ?? icon,
            artworkUrl512: icon,
            screenshotUrls: app.screenshotUrls,
            ipadScreenshotUrls: app.ipadScreenshotUrls,
            description: app.description,
            releaseNotes: app.releaseNotes,
            sellerName: app.sellerName,
            genres: app.genres,
            primaryGenreName: app.primaryGenreName,
            contentAdvisoryRating: app.contentAdvisoryRating,
            averageUserRating: app.averageUserRating,
            userRatingCount: app.userRatingCount,
            fileSizeBytes: app.fileSizeBytes,
            minimumOsVersion: app.minimumOsVersion,
            currentVersionReleaseDate: app.currentVersionReleaseDate,
            releaseDate: app.releaseDate,
            isGameCenterEnabled: app.isGameCenterEnabled,
            supportedDevices: app.supportedDevices,
            languageCodesISO2A: app.languageCodesISO2A,
            advisories: app.advisories,
            features: app.features
        )
    }

    static func placeholderResult(trackId: Int) -> iTunesSearchResult {
        iTunesSearchResult(
            trackId: trackId, trackName: "", artistName: nil, bundleId: "", version: "",
            formattedPrice: nil, price: 0.0, currency: nil,
            trackViewUrl: "https://apps.apple.com/app/id\(trackId)",
            artworkUrl60: nil, artworkUrl100: nil, artworkUrl512: nil,
            screenshotUrls: nil, ipadScreenshotUrls: nil, description: nil, releaseNotes: nil,
            sellerName: nil, genres: nil, primaryGenreName: nil, contentAdvisoryRating: nil,
            averageUserRating: nil, userRatingCount: nil, fileSizeBytes: nil, minimumOsVersion: nil,
            currentVersionReleaseDate: nil, releaseDate: nil, isGameCenterEnabled: nil,
            supportedDevices: nil, languageCodesISO2A: nil, advisories: nil, features: nil)
    }

    /// Session storefront first; optional silent fallbacks for delisted metadata only (does not switch accounts).
    private static func storeRegions(_ accountRegion: String, allowFallbacks: Bool) -> [String] {
        var seen = Set<String>()
        let primary = [accountRegion]
        let extras = allowFallbacks ? ["US", "CN", "HK", "TW", "JP", "GB"] : []
        return (primary + extras)
            .map { $0.uppercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func lookupAcrossRegions(
        bundleId: String,
        accountRegion: String,
        deviceFamily: DeviceFamily = .phone
    ) async -> iTunesSearchResult? {
        let regions = storeRegions(accountRegion, allowFallbacks: true)
        // Prefer the signed-in session storefront; never switch accounts based on where metadata was found.
        if let hit = try? await iTunesClient.shared.lookup(
            bundleIdentifier: bundleId,
            countryCode: accountRegion,
            deviceFamily: deviceFamily
        ) {
            return hit
        }
        for region in regions where region.uppercased() != accountRegion.uppercased() {
            if let hit = try? await iTunesClient.shared.lookup(
                bundleIdentifier: bundleId,
                countryCode: region,
                deviceFamily: deviceFamily
            ) {
                return hit
            }
        }
        return nil
    }

    static func lookupAcrossRegions(
        trackId: Int,
        accountRegion: String,
        deviceFamily: DeviceFamily = .phone
    ) async -> iTunesSearchResult? {
        let regions = storeRegions(accountRegion, allowFallbacks: true)
        if let hit = try? await iTunesClient.shared.lookup(
            trackId: trackId,
            countryCode: accountRegion,
            deviceFamily: deviceFamily
        ) {
            return hit
        }
        for region in regions where region.uppercased() != accountRegion.uppercased() {
            if let hit = try? await iTunesClient.shared.lookup(
                trackId: trackId,
                countryCode: region,
                deviceFamily: deviceFamily
            ) {
                return hit
            }
        }
        return nil
    }

    /// Re-fetch iTunes metadata for the selected device storefront (entity + region).
    private func resolveStorefrontMetadata(
        for app: iTunesSearchResult,
        accountCountry: String,
        deviceFamily: DeviceFamily
    ) async -> iTunesSearchResult {
        if app.trackId > 0,
           let hit = await Self.lookupAcrossRegions(
            trackId: app.trackId,
            accountRegion: accountCountry,
            deviceFamily: deviceFamily
           ) {
            await MainActor.run {
                if self.selectedApp?.trackId == app.trackId || self.selectedApp?.bundleId == app.bundleId {
                    self.selectedApp = hit
                }
            }
            return hit
        }
        if !app.bundleId.isEmpty,
           let hit = await Self.lookupAcrossRegions(
            bundleId: app.bundleId,
            accountRegion: accountCountry,
            deviceFamily: deviceFamily
           ) {
            await MainActor.run {
                if self.selectedApp?.bundleId == app.bundleId || self.selectedApp?.trackId == app.trackId {
                    self.selectedApp = hit
                }
            }
            return hit
        }
        return app
    }

    private func refreshSelectedAppMetadata(for app: iTunesSearchResult, deviceFamily: DeviceFamily) async {
        let country = await MainActor.run { self.appStore.sessionStorefrontCountry }
        _ = await resolveStorefrontMetadata(
            for: app,
            accountCountry: country,
            deviceFamily: deviceFamily
        )
    }

    var searchingIndicator: some SwiftUI.View {
        VStack(spacing: 24) {

            ZStack {
                Circle()
                    .stroke(themeManager.accentColor.opacity(0.2), lineWidth: 4)
                    .frame(width: 60, height: 60)
                Circle()
                    .trim(from: 0, to: 0.7)
                    .stroke(
                        LinearGradient(
                            colors: [themeManager.accentColor, Color(.systemGray4)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round)
                    )
                    .frame(width: 60, height: 60)
                    .rotationEffect(.degrees(searching ? 360 : 0))
                    .animation(
                        .linear(duration: 1.5).repeatForever(autoreverses: false),
                        value: searching
                    )
            }
            VStack(spacing: 8) {
                Text("searching".localized)
                    .font(.title2)
                    .foregroundColor(.primary)
                Text("finding_best_results".localized)
                    .font(.body)
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    var emptyStateView: some SwiftUI.View {
        VStack(spacing: 20) {
            if !searchHistory.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("search_history".localized)
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        Text("\(searchHistory.count)")
                            .font(.caption2.bold())
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color(.systemGray5)))

                        Spacer()

                        Button {
                            withAnimation(.easeInOut) {
                                clearSearchHistory()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                Text("clear_all".localized)
                                    .font(.caption)
                            }
                            .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)

                    FlowLayout(spacing: 10) {
                        ForEach(searchHistory, id: \.self) { history in
                            HStack(spacing: 6) {
                                Button {
                                    searchKey = history
                                    storeTopSearchExpanded = true
                                    Task { await performSearch() }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                        Text(history)
                                            .font(.caption)
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                    }
                                    .padding(.leading, 12)
                                    .padding(.trailing, 4)
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    withAnimation(.easeInOut) {
                                        removeFromHistory(history)
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(.secondary.opacity(0.7))
                                        .padding(6)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .background(Capsule().fill(Color(.systemGray6)))
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .padding(.top, 12)
            } else {
                Color.clear.frame(height: 8)
            }

            if showSearchSuggestions && !searchSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("search_suggestions".localized)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button {
                            showSearchSuggestions = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    FlowLayout(spacing: 8) {
                        ForEach(searchSuggestions, id: \.self) { suggestion in
                            Button {
                                searchKey = suggestion
                                showSearchSuggestions = false
                                Task { await performSearch() }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                    Text(suggestion)
                                        .font(.caption)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                }
                                .padding(.leading, 12)
                                .padding(.trailing, 12)
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                            .background(Capsule().fill(Color(.systemGray6)))
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 24)
    }

    @MainActor
    private func selectSearchDeviceFamily(_ type: DeviceFamily) {
        let type = type.coalescedForSelection()
        guard searchType != type else { return }
        searchType = type
        catalogEmptyState = nil
        searchError = nil
        // Rebind open detail to the new device storefront metadata + version pin.
        if showVersionPicker, let app = selectedApp {
            loadVersionsForApp(app)
        }
        let term = searchKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            searchResult = []
            legacyResults = []
            return
        }
        Task { await performSearch() }
    }

    private func catalogEmptyStateView(_ state: CatalogEmptyState) -> some SwiftUI.View {
        let accent = themeManager.accentColor
        return VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Color(.systemGray6))
                    .frame(width: 96, height: 96)
                Image(systemName: {
                    switch state {
                    case .emptyCatalog: return "magnifyingglass"
                    case .familyUnsupported: return "slash.circle"
                    }
                }())
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                switch state {
                case .emptyCatalog(let family, let query):
                    Text(String(format: "search_empty_catalog_title".localized, family.displayName))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                    Text(String(format: "search_empty_catalog_body".localized, family.displayName, query))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                case .familyUnsupported(let family):
                    Text(String(format: "search_family_unsupported_title".localized, family.displayName))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                    Text(String(format: "search_family_unsupported_body".localized, family.displayName))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
            }
            .padding(.horizontal, 12)

            Button {
                catalogEmptyState = nil
                Task { await performSearch() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise")
                    Text("retry".localized)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(Capsule().fill(accent))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
    }

    func searchErrorView(error: String) -> some SwiftUI.View {
        VStack(spacing: 24) {

            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.red.opacity(0.1), .red.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 120, height: 120)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 48, weight: .light))
                    .foregroundColor(.red.opacity(0.8))
            }
            VStack(spacing: 8) {
                Text("search_error".localized)
                    .font(.title)
                    .foregroundColor(.primary)
                Text(error)
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }

            Button {
                searchError = nil
                Task {
                    await performSearch()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .medium))
                    Text("retry".localized)
                        .font(.subheadline)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [.blue, .blue.opacity(0.8)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .shadow(color: .blue.opacity(0.3), radius: 8, x: 0, y: 4)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 24)
    }

    var searchResultsGrid: some SwiftUI.View {
        LazyVStack(spacing: 22) {
            ForEach(searchResult.indices, id: \.self) { index in
                let item = searchResult[index]
                AnyView(resultCardView(item: item, index: index))
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    func resultCardView(item: iTunesSearchResult, index: Int) -> any SwiftUI.View {
        return AppSearchResultCardView(app: item, onTap: {
            handleDownloadApp(item)
        }, onGetAction: {

            handleDownloadApp(item)
        }, isDownloading: purchasingTrackId == item.trackId,
           isPreview: scrollTracker.isFast,
           isOwned: purchasedTrackIds.contains(item.trackId) ? true : nil)
        .environmentObject(themeManager)
        .id(item.trackId)
        .animation(nil, value: scrollTracker.isFast)
    }

    func flag(country: String) -> String {
        let base: UInt32 = 127397
        var s = ""
        for v in country.unicodeScalars {
            if let scalar = UnicodeScalar(base + v.value) {
                s.unicodeScalars.append(scalar)
            }
        }
        return String(s)
    }
    @MainActor
    static let curatedApps: [(keywords: [String], bundleId: String)] = [
        (["forward", "fwrd"], "com.forward.iphone")
    ]

    func fetchCuratedApps(term: String, country: String) async -> [iTunesSearchResult] {
        let normalized = term.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }
        var bids: [String] = []
        for entry in Self.curatedApps where entry.keywords.contains(where: { normalized.contains($0) || normalized.count >= 3 && $0.hasPrefix(normalized) }) {
            bids.append(entry.bundleId)
        }
        guard !bids.isEmpty else { return [] }
        // Curated lookups use the signed-in session storefront only.
        let regions = [country.lowercased()]
        var out: [iTunesSearchResult] = []
        var seen = Set<Int>()
        for bid in bids {
            for region in regions {
                // Curated entries are phone-oriented — look up with the active family and
                // still filter so Mac/TV/Watch/Vision don't surface iPhone-only curated hits.
                if case .some(let hit) = try? await iTunesClient.shared.lookup(
                    bundleIdentifier: bid,
                    countryCode: region,
                    deviceFamily: searchType
                ),
                   searchType.allowsSearchHit(hit, source: .curatedOrLegacy),
                   !seen.contains(hit.trackId) {
                    seen.insert(hit.trackId)
                    out.append(hit)
                    break
                }
            }
        }
        return out
    }

    @MainActor
    func performSearch() async {
        let term = searchKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }

        AnalyticsManager.shared.track("search", properties: ["keyword": term])

        // Prefer a pasted App Store URL country when that storefront has a signed-in Apple ID.
        _ = appStore.activateStorefrontMatchingInput(term)
        let regionToUse = appStore.sessionStorefrontCountry
        let storefronts = appStore.searchStorefrontCountries

        let family = searchType
        withAnimation(.easeInOut) {
            searching = true
            searchResult = []
            legacyResults = []
            searchError = nil
            catalogEmptyState = nil
        }
        addToSearchHistory(term)

        // App Store link / adam id → lookup on matching logged-in storefronts.
        if let trackId = AppStoreLink.extractAdamID(from: term),
           AppStoreLink.looksLikeStoreURL(term) || Int(term) != nil {
            if let resolved = await lookupTrackAcrossLoggedInStorefronts(
                trackId: trackId,
                preferred: regionToUse,
                storefronts: storefronts,
                family: family
            ) {
                await MainActor.run {
                    guard term == searchKey.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                    withAnimation(.spring()) {
                        searchResult = [resolved.hit]
                        searching = false
                        catalogEmptyState = nil
                        SearchResultCache.shared.set(
                            [resolved.hit],
                            for: "\(term)_\(family.rawValue)_\(resolved.country)"
                        )
                        updateSearchSuggestions(from: [resolved.hit])
                        AppDirectory.shared.record(apps: [resolved.hit])
                    }
                }
                return
            }
        }

        let curatedHits = await fetchCuratedApps(term: term, country: regionToUse)

        let cacheKey = "\(term)_\(family.rawValue)_\(storefronts.joined(separator: "-"))"
        if let cachedResult = SearchResultCache.shared.get(cacheKey) {
            let curatedIds = Set(curatedHits.map(\.trackId))
            let merged = curatedHits + cachedResult.filter { !curatedIds.contains($0.trackId) }
            await MainActor.run {
                guard term == searchKey.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                withAnimation(.spring()) {
                    searchResult = merged
                    searching = false
                    catalogEmptyState = merged.isEmpty
                        ? .emptyCatalog(family: family, query: term)
                        : nil
                }
            }
            let excludeIds = Set(cachedResult.map(\.bundleId))
            Task { @MainActor in
                let hits = await fetchLegacyApps(term: term, exclude: excludeIds)
                if term == searchKey.trimmingCharacters(in: .whitespacesAndNewlines) {
                    withAnimation(.spring()) {
                        legacyResults = hits
                    }
                }
            }
            return
        }

        do {
            let catalogHits = try await searchNameAcrossLoggedInStorefronts(
                term: term,
                preferred: regionToUse,
                storefronts: storefronts,
                family: family,
                limit: pageSize
            )

            var finalResults = catalogHits
            if finalResults.isEmpty, term.contains("."), !term.contains(" "),
               let resolved = await lookupBundleAcrossLoggedInStorefronts(
                bundleId: term,
                preferred: regionToUse,
                storefronts: storefronts,
                family: family
               ) {
                finalResults = [resolved.hit]
            }
            let curatedIds = Set(curatedHits.map(\.trackId))
            let merged = curatedHits + finalResults.filter { !curatedIds.contains($0.trackId) }
            await MainActor.run {
                withAnimation(.spring()) {
                    searchResult = merged
                    searching = false
                    catalogEmptyState = merged.isEmpty
                        ? .emptyCatalog(family: family, query: term)
                        : nil
                    if !merged.isEmpty {
                        SearchResultCache.shared.set(merged, for: cacheKey)
                        updateSearchSuggestions(from: merged)
                        AppDirectory.shared.record(apps: merged)
                    }
                }
            }
            let excludeIds = Set(finalResults.map(\.bundleId))
            Task { @MainActor in
                let hits = await fetchLegacyApps(term: term, exclude: excludeIds)
                if term == searchKey.trimmingCharacters(in: .whitespacesAndNewlines) {
                    withAnimation(.spring()) {
                        legacyResults = hits
                    }
                }
            }
        } catch {
            if let searchError = error as? SearchError,
               case .deviceFamilyUnavailable(let unavailableFamily) = searchError {
                let hits = await fetchLegacyApps(term: term, exclude: [])
                await MainActor.run {
                    withAnimation(.easeInOut) {
                        searching = false
                        searchResult = []
                        legacyResults = hits
                        catalogEmptyState = .familyUnsupported(family: unavailableFamily)
                        self.searchError = nil
                    }
                }
                return
            }
            let hits = await fetchLegacyApps(term: term, exclude: [])
            await MainActor.run {
                withAnimation(.easeInOut) {
                    searching = false
                    catalogEmptyState = nil
                    if hits.isEmpty {
                        searchError = error.localizedDescription
                    } else {
                        searchError = nil
                        legacyResults = hits
                    }
                }
            }
        }
    }

    private struct StorefrontHit {
        let hit: iTunesSearchResult
        let country: String
    }

    /// Lookup by adam ID across signed-in storefronts; switches account when a non-active country wins.
    private func lookupTrackAcrossLoggedInStorefronts(
        trackId: Int,
        preferred: String,
        storefronts: [String],
        family: DeviceFamily
    ) async -> StorefrontHit? {
        var ordered = [preferred.uppercased()]
        for code in storefronts where code.uppercased() != preferred.uppercased() {
            ordered.append(code.uppercased())
        }
        for country in ordered {
            guard let hit = try? await iTunesClient.shared.lookup(
                trackId: trackId,
                countryCode: country,
                deviceFamily: family
            ) else { continue }
            if country != preferred.uppercased() {
                _ = appStore.selectAccountMatching(countryCode: country)
            }
            return StorefrontHit(hit: hit, country: country)
        }
        return nil
    }

    private func lookupBundleAcrossLoggedInStorefronts(
        bundleId: String,
        preferred: String,
        storefronts: [String],
        family: DeviceFamily
    ) async -> StorefrontHit? {
        var ordered = [preferred.uppercased()]
        for code in storefronts where code.uppercased() != preferred.uppercased() {
            ordered.append(code.uppercased())
        }
        for country in ordered {
            guard let hit = try? await iTunesClient.shared.lookup(
                bundleIdentifier: bundleId,
                countryCode: country,
                deviceFamily: family
            ) else { continue }
            if country != preferred.uppercased() {
                _ = appStore.selectAccountMatching(countryCode: country)
            }
            return StorefrontHit(hit: hit, country: country)
        }
        return nil
    }

    /// Name search across every signed-in Apple ID storefront; de-dupe by trackId (active first).
    private func searchNameAcrossLoggedInStorefronts(
        term: String,
        preferred: String,
        storefronts: [String],
        family: DeviceFamily,
        limit: Int
    ) async throws -> [iTunesSearchResult] {
        var ordered = [preferred.uppercased()]
        for code in storefronts where code.uppercased() != preferred.uppercased() {
            ordered.append(code.uppercased())
        }

        var collected: [(country: String, hits: [iTunesSearchResult])] = []
        var sawFamilyUnavailable = false
        var lastError: Error?

        for country in ordered {
            do {
                let catalog = try await iTunesClient.shared.searchCatalog(
                    term: term,
                    limit: limit,
                    countryCode: country,
                    deviceFamily: family
                )
                switch catalog {
                case .familyUnavailable:
                    sawFamilyUnavailable = true
                case .emptyCatalog:
                    continue
                case .results(let hits):
                    if !hits.isEmpty {
                        collected.append((country, hits))
                    }
                }
            } catch {
                lastError = error
            }
        }

        if collected.isEmpty {
            if sawFamilyUnavailable, ordered.count == 1 {
                throw SearchError.deviceFamilyUnavailable(family)
            }
            if let lastError { throw lastError }
            return []
        }

        var seen = Set<Int>()
        var merged: [iTunesSearchResult] = []
        for batch in collected {
            for hit in batch.hits where seen.insert(hit.trackId).inserted {
                merged.append(hit)
            }
        }
        return merged
    }
    func updateSearchSuggestions(from results: [iTunesSearchResult]) {
        let suggestions = results.compactMap { result -> String? in
            let name = result.trackName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : name
        }
        guard !suggestions.isEmpty else { return }
        let key = searchKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        let combined = Array(Set(suggestions))
        searchSuggestionsCache.setValue(combined, forKey: key)
        if searchKeyFocused {
            searchSuggestions = Array(Set((searchSuggestions + combined))).sorted()
        }
    }
    func loadSearchHistory() {
        if let data = try? JSONDecoder().decode([String].self, from: searchHistoryData) {
            searchHistory = data
        }
    }
    func saveSearchHistory() {
        if let data = try? JSONEncoder().encode(searchHistory) {
            searchHistoryData = data
        }
    }
    func addToSearchHistory(_ query: String) {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return }

        searchHistory.removeAll { $0 == trimmedQuery }

        searchHistory.insert(trimmedQuery, at: 0)

        if searchHistory.count > 50 {
            searchHistory = Array(searchHistory.prefix(50))
        }
        saveSearchHistory()
    }
    func removeFromHistory(_ query: String) {
        searchHistory.removeAll { $0 == query }
        saveSearchHistory()
    }
    func clearSearchHistory() {
        searchHistory.removeAll()
        saveSearchHistory()
    }
    func fetchRemoteSuggestions(for query: String) async {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if isFetchingSuggestions { return }
        isFetchingSuggestions = true
        defer { isFetchingSuggestions = false }

        if let cached = searchSuggestionsCache.value(forKey: query) {
            let combined = Array(Set((searchSuggestions + cached))).sorted()
            await MainActor.run { self.searchSuggestions = combined }
            return
        }

        let res = await SearchManager.shared.suggest(term: query)
        switch res {
        case .success(let terms):
            let remote = terms.map { $0.term }
            searchSuggestionsCache.setValue(remote, forKey: query)
            let combined = Array(Set((searchSuggestions + remote))).sorted()
            await MainActor.run { self.searchSuggestions = combined }
        case .failure:
            break
        }
    }
    func getSearchSuggestions(for query: String) -> [String] {
        guard !query.isEmpty else { return [] }
        let lowercaseQuery = query.lowercased()
        let historySuggestions = searchHistory.filter { $0.lowercased().contains(lowercaseQuery) }
        let dynamicSuggestions = searchSuggestions.filter { $0.lowercased().contains(lowercaseQuery) }
        return Array(Set(historySuggestions + dynamicSuggestions)).prefix(5).map { $0 }
    }

    private func openAppStorePage(for item: iTunesSearchResult) {
        let urlStr = item.trackViewUrl
        guard let url = URL(string: urlStr) else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #elseif os(iOS)
        UIApplication.shared.open(url)
        #endif
    }

    @MainActor
    func loadDevicePackageOffers(for app: iTunesSearchResult) {
        let adamId = app.trackId
        guard adamId > 0 else {
            devicePackageOffers = []
            return
        }
        isLoadingDevicePackages = true
        let country = appStore.selectedAccount?.countryCode
            ?? Locale.current.region?.identifier
            ?? "US"
        let bundleId = app.bundleId
        Task {
            let rows = await StorePlatformVersionLookup.lookupAllDeviceOffers(
                adamId: adamId,
                countryCode: country,
                bundleId: bundleId
            )
            await MainActor.run {
                guard selectedApp?.trackId == adamId else { return }
                devicePackageOffers = rows
                isLoadingDevicePackages = false
                // Keep the detail chrome on a fetchable family when the open
                // search filter has no Store package for this title.
                let available = rows.filter { $0.isAvailable && $0.family.isSelectable }
                if !available.isEmpty,
                   !available.contains(where: { $0.family == searchType }),
                   let first = available.first {
                    selectDevicePackageFamily(first.family, reloadOffers: false)
                }
            }
        }
    }

    /// Switch the open detail to another device family's package + metadata.
    @MainActor
    private func selectDevicePackageFamily(_ family: DeviceFamily, reloadOffers: Bool = false) {
        let family = family.coalescedForSelection()
        guard let app = selectedApp else {
            searchType = family
            return
        }
        if searchType == family, !reloadOffers {
            // Still refresh size / requires / screenshots for the active family.
            Task { await refreshSelectedAppMetadata(for: app, deviceFamily: family) }
            return
        }
        searchType = family
        loadVersionsForApp(app, reloadDevicePackages: reloadOffers)
    }

    @MainActor
    func downloadDevicePackage(app: iTunesSearchResult, row: StorePlatformVersionLookup.DeviceOffer) async {
        guard let offer = row.offer else { return }
        guard detailDownloadRequest == nil else { return }
        guard appStore.selectedAccount != nil else {
            purchaseAlertText = "session_err_no_account".localized
            showPurchaseAlert = true
            return
        }
        let family = row.family.coalescedForSelection()
        searchType = family
        // Refresh detail chrome for the package's storefront before queuing download.
        if let refreshed = await Self.lookupAcrossRegions(
            trackId: app.trackId,
            accountRegion: appStore.sessionStorefrontCountry,
            deviceFamily: family
        ) {
            selectedApp = refreshed
            await downloadVersion(app: refreshed, version: StoreAppVersion(
                versionString: offer.displayVersion ?? refreshed.version,
                versionId: offer.externalVersionId,
                isCurrent: true
            ))
        } else {
            let version = StoreAppVersion(
                versionString: offer.displayVersion ?? app.version,
                versionId: offer.externalVersionId,
                isCurrent: true
            )
            await downloadVersion(app: app, version: version)
        }

        // downloadVersion waits for completion and starts FairPlay decrypt when supported.
    }

    /// Poll the in-sheet download until it finishes (or fails/cancels).
    @MainActor
    private func waitForDetailDownload(_ request: DownloadRequest) async -> DownloadStatus {
        let deadline = Date().addingTimeInterval(60 * 45)
        while Date() < deadline {
            switch request.runtime.status {
            case .completed, .failed, .cancelled:
                return request.runtime.status
            case .waiting, .downloading, .paused:
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        return request.runtime.status
    }

    func loadVersionsForApp(
        _ app: iTunesSearchResult,
        allowRetry: Bool = true,
        reloadDevicePackages: Bool = true
    ) {

        let isRetry = !allowRetry
        if !isRetry {
            selectedApp = app
            versionError = nil
            availableVersions = []
            selectedVersionId = ""
            detailDownloadRequest = nil
            isLoadingVersions = true
            showVersionPicker = true
            if reloadDevicePackages {
                devicePackageOffers = []
                loadDevicePackageOffers(for: app)
            }
        }

        if !isRetry, app.trackId > 0,
           var cached = VersionListCache.shared.get(app.trackId, deviceFamily: searchType) {
            VersionListCache.applyPins(&cached, trackId: app.trackId)
            cached.normalizeVersionOrder()
            availableVersions = cached
            selectedVersionId = cached.first?.versionId ?? ""
            isLoadingVersions = false
            // Still refresh metadata for the active device storefront (icon/size/OS/screenshots).
            Task { await self.refreshSelectedAppMetadata(for: app, deviceFamily: self.searchType) }
            return
        }

        Task {
            let accountCountry = self.appStore.sessionStorefrontCountry
            let deviceFamily = self.searchType

            var targetApp = await self.resolveStorefrontMetadata(
                for: app,
                accountCountry: accountCountry,
                deviceFamily: deviceFamily
            )

            let trackId = targetApp.trackId
            do {
                guard trackId > 0 else {
                    throw NSError(domain: "SearchView", code: -2, userInfo: [NSLocalizedDescriptionKey: "api_err_app_not_found".localized])
                }
                let accountCopy = appStore.selectedAccount

                let proTask = Task { (try? await withTimeout(seconds: 20, operation: {
                    await fetchProIDHistory(trackId: trackId)
                })) ?? [] }
                let storeTask: Task<Result<[StoreAppVersion], StoreError>?, Never>? = {
                    guard let accountCopy else { return nil }
                    return Task { try? await withTimeout(seconds: 15, operation: {
                        await StoreClient.shared.getAppVersions(
                            trackId: String(trackId),
                            account: accountCopy,
                            countryCode: accountCountry,
                            deviceFamily: deviceFamily
                        )
                    }) }
                }()
                let primaryCountries = accountCountry.uppercased() == "US" ? ["US"] : [accountCountry, "US"]
                let histTask = Task { () -> [iTunesClient.AppVersionInfo] in
                    for cc in primaryCountries {
                        if let r = try? await withTimeout(seconds: 10, operation: {
                            try await iTunesClient.shared.versionHistory(
                                id: trackId,
                                country: cc,
                                deviceFamily: deviceFamily
                            )
                        }), !r.isEmpty { return r }
                    }
                    return []
                }

                // Seed TV/Watch/Mac/Vision with platform-matching offers (all evids when available).
                let platformSeedTask = Task { () -> Result<[StoreAppVersion], Error>? in
                    guard deviceFamily.requiresPlatformVersionPin else { return nil }
                    do {
                        let offers = try await StorePlatformVersionLookup.platformOffers(
                            adamId: trackId,
                            countryCode: accountCountry,
                            deviceFamily: deviceFamily,
                            bundleId: targetApp.bundleId
                        )
                        guard !offers.isEmpty else {
                            throw StorePlatformVersionLookup.LookupError.offersNotFound
                        }
                        let versions = offers.enumerated().map { index, offer in
                            let label = offer.displayVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
                            let fallback = targetApp.version.isEmpty ? "Current" : targetApp.version
                            let versionString: String = {
                                if let label, !label.isEmpty { return label }
                                if offers.count == 1 { return fallback }
                                return "\(fallback) · \(offer.externalVersionId)"
                            }()
                            return StoreAppVersion(
                                versionString: versionString,
                                versionId: offer.externalVersionId,
                                isCurrent: index == 0,
                                releaseDate: nil,
                                releaseNotes: nil
                            )
                        }
                        return .success(versions)
                    } catch {
                        return .failure(error)
                    }
                }

                let proVersions = await proTask.value
                // Skip iOS third-party history for TV/Watch/Mac/Vision — wrong evid / wrong empty state.
                if !deviceFamily.requiresPlatformVersionPin, !proVersions.isEmpty {
                    var quick = proVersions.map { pv in
                        StoreAppVersion(versionString: pv.version, versionId: pv.versionId,
                                        isCurrent: false, releaseDate: pv.releaseDate, releaseNotes: nil)
                    }
                    quick.normalizeVersionOrder()
                    await MainActor.run {
                        guard self.selectedApp?.trackId == trackId else { return }
                        if self.availableVersions.isEmpty {
                            self.availableVersions = quick
                            self.versionError = nil
                            self.isLoadingVersions = false
                        }
                    }
                }

                var storeVersionsResult: Result<[StoreAppVersion], StoreError>? = nil
                if let storeTask { storeVersionsResult = await storeTask.value }
                let hist = await histTask.value
                let platformSeed = await platformSeedTask.value

                // TV / Watch / Mac / Vision: never fall through to iOS history evid.
                if deviceFamily.requiresPlatformVersionPin {
                    switch platformSeed {
                    case .success(let seeds):
                        await MainActor.run {
                            guard self.selectedApp?.trackId == trackId else { return }
                            var merged = seeds
                            // Attach AMP changelog notes when version strings match.
                            let history = hist.sorted { $0.releaseDate > $1.releaseDate }
                            for i in merged.indices {
                                if let match = history.first(where: {
                                    $0.version == merged[i].versionString
                                        || merged[i].versionString.hasPrefix($0.version + ".")
                                }) {
                                    merged[i] = StoreAppVersion(
                                        versionString: merged[i].versionString,
                                        versionId: merged[i].versionId,
                                        isCurrent: merged[i].isCurrent,
                                        releaseDate: match.releaseDate ?? merged[i].releaseDate,
                                        releaseNotes: match.releaseNotes ?? merged[i].releaseNotes
                                    )
                                }
                            }
                            self.availableVersions = merged
                            self.selectedVersionId = merged.first?.versionId ?? ""
                            self.versionHistory = history
                            self.versionError = nil
                            self.isLoadingVersions = false
                        }
                    case .failure(let error):
                        let message: String = {
                            if let lookup = error as? StorePlatformVersionLookup.LookupError {
                                switch lookup {
                                case .appNotFound, .offersNotFound, .missingExternalVersionId,
                                        .productVersionNotFound, .ambiguousExternalVersionId:
                                    return String(
                                        format: "versions_empty_catalog".localized,
                                        deviceFamily.displayName
                                    )
                                case .invalidAdamId:
                                    return String(
                                        format: "versions_family_unsupported".localized,
                                        deviceFamily.displayName
                                    )
                                case .productPageFailed, .network:
                                    // Transient / HTTP failures — not "family unsupported".
                                    return lookup.errorDescription
                                        ?? String(
                                            format: "versions_family_unsupported".localized,
                                            deviceFamily.displayName
                                        )
                                }
                            }
                            return error.localizedDescription
                        }()
                        await MainActor.run {
                            guard self.selectedApp?.trackId == trackId else { return }
                            self.availableVersions = []
                            self.selectedVersionId = ""
                            self.versionHistory = hist.sorted { $0.releaseDate > $1.releaseDate }
                            self.versionError = message
                            self.isLoadingVersions = false
                        }
                    case .none:
                        await MainActor.run {
                            guard self.selectedApp?.trackId == trackId else { return }
                            self.availableVersions = []
                            self.selectedVersionId = ""
                            self.versionError = String(
                                format: "versions_family_unsupported".localized,
                                deviceFamily.displayName
                            )
                            self.isLoadingVersions = false
                        }
                    }
                    return
                }

                if let result = storeVersionsResult, case .success(let versions) = result, !versions.isEmpty {
                    await MainActor.run {
                        guard self.selectedApp?.trackId == trackId else { return }
                        var mergedVersions = versions

                        var versionInfoMap: [String: (releaseDate: Date?, releaseNotes: String?)] = [:]
                        for h in hist {
                            versionInfoMap[h.version] = (h.releaseDate, h.releaseNotes)
                        }

                        var histCursor = 0
                        for i in 0..<mergedVersions.count {
                            let v = mergedVersions[i]
                            let verStr = v.versionString

                            if v.versionString.isEmpty {
                                if histCursor < hist.count {
                                    mergedVersions[i].versionString = hist[histCursor].version
                                    if v.releaseDate == nil {
                                        mergedVersions[i].releaseDate = hist[histCursor].releaseDate
                                    }
                                    mergedVersions[i].releaseNotes = hist[histCursor].releaseNotes
                                    histCursor += 1
                                }
                            } else if let info = versionInfoMap[verStr] {
                                if v.releaseDate == nil {
                                    mergedVersions[i].releaseDate = info.releaseDate
                                }
                                if (v.releaseNotes == nil || v.releaseNotes!.isEmpty) && info.releaseNotes != nil && !info.releaseNotes!.isEmpty {
                                    mergedVersions[i].releaseNotes = info.releaseNotes
                                }
                            }
                        }

                        let incomingNames = Set(proVersions.map { $0.version })
                        var merged = mergedVersions.filter { !incomingNames.contains($0.versionString) }
                        for pv in proVersions {
                            merged.append(StoreAppVersion(
                                versionString: pv.version,
                                versionId: pv.versionId,
                                isCurrent: false,
                                releaseDate: pv.releaseDate,
                                releaseNotes: nil
                            ))
                        }

                        merged.normalizeVersionOrder()

                        if merged.count < hist.count {
                            let known = Set(merged.map { $0.versionString })
                            for info in hist where !known.contains(info.version) {
                                merged.append(StoreAppVersion(
                                    versionString: info.version,
                                    versionId: "",
                                    isCurrent: false,
                                    releaseDate: info.releaseDate,
                                    releaseNotes: info.releaseNotes
                                ))
                            }
                            merged.normalizeVersionOrder()
                        }

                        let owned = self.purchasedTrackIds.contains(trackId)
                        if owned {
                            merged = VersionListCache.union(
                                previous: VersionListCache.shared.get(trackId, deviceFamily: deviceFamily) ?? [],
                                incoming: merged
                            )
                        }
                        self.availableVersions = merged
                        self.versionHistory = hist.sorted { $0.releaseDate > $1.releaseDate }
                        self.versionError = nil
                        self.isLoadingVersions = false
                        VersionListCache.shared.set(
                            merged,
                            for: trackId,
                            deviceFamily: deviceFamily,
                            preserveHistory: owned
                        )
                    }
                } else if !hist.isEmpty {
                    var fallbackVersions = hist.map { info in
                        StoreAppVersion(
                            versionString: info.version,
                            versionId: "",
                            isCurrent: false,
                            releaseDate: info.releaseDate,
                            releaseNotes: info.releaseNotes
                        )
                    }
                    fallbackVersions.normalizeVersionOrder()
                    await MainActor.run {
                        guard self.selectedApp?.trackId == trackId else { return }
                        let owned = self.purchasedTrackIds.contains(trackId)
                        if owned {
                            fallbackVersions = VersionListCache.union(
                                previous: VersionListCache.shared.get(trackId, deviceFamily: deviceFamily) ?? [],
                                incoming: fallbackVersions
                            )
                        }
                        self.availableVersions = fallbackVersions
                        self.versionHistory = hist.sorted { $0.releaseDate > $1.releaseDate }
                        self.versionError = nil
                        self.isLoadingVersions = false
                        VersionListCache.shared.set(
                            fallbackVersions,
                            for: trackId,
                            deviceFamily: deviceFamily,
                            preserveHistory: owned
                        )
                    }
                } else {
                    var resolvedApp = targetApp
                    if resolvedApp.version.isEmpty, resolvedApp.bundleId.isEmpty {
                        resolvedApp = await Self.resolveDelistedApp(resolvedApp)
                    }

                    var fallbackVersions: [StoreAppVersion] = []
                    for pv in proVersions {
                        fallbackVersions.append(StoreAppVersion(
                            versionString: pv.version,
                            versionId: pv.versionId,
                            isCurrent: false,
                            releaseDate: pv.releaseDate,
                            releaseNotes: nil
                        ))
                    }

                    let fromPro = !fallbackVersions.isEmpty
                    if fallbackVersions.isEmpty, !resolvedApp.version.isEmpty {
                        fallbackVersions = [StoreAppVersion(
                            versionString: resolvedApp.version,
                            versionId: "",
                            isCurrent: true
                        )]
                    }

                    guard !fallbackVersions.isEmpty else {
                        throw NSError(domain: "SearchView", code: -1, userInfo: [NSLocalizedDescriptionKey: "versions_unavailable".localized])
                    }

                    fallbackVersions.normalizeVersionOrder()
                    let resolved = fallbackVersions
                    let keepLoading = resolved.count <= 1 && allowRetry
                    await MainActor.run {
                        guard self.selectedApp?.trackId == trackId else { return }
                        self.selectedApp = resolvedApp
                        self.availableVersions = resolved
                        self.versionError = nil
                        self.isLoadingVersions = keepLoading
                        if fromPro, resolved.count > 1 {
                            let owned = self.purchasedTrackIds.contains(trackId)
                            VersionListCache.shared.set(
                                resolved,
                                for: trackId,
                                deviceFamily: deviceFamily,
                                preserveHistory: owned
                            )
                        }
                    }

                    if allowRetry && !fromPro {
                        scheduleVersionRetry(for: app)
                    }
                }
            } catch {
                if allowRetry {
                    scheduleVersionRetry(for: app)
                }
                await MainActor.run {
                    guard self.selectedApp?.trackId == trackId else { return }
                    if !self.availableVersions.isEmpty {
                        self.isLoadingVersions = false
                    } else if !app.version.isEmpty {
                        self.availableVersions = [StoreAppVersion(
                            versionString: app.version,
                            versionId: "",
                            isCurrent: true
                        )]
                        self.versionError = nil
                        self.isLoadingVersions = allowRetry
                    } else if allowRetry {
                        self.isLoadingVersions = true
                    } else {
                        self.versionError = error.localizedDescription
                        self.isLoadingVersions = false
                    }
                }
            }
        }
    }

    @MainActor
    private func scheduleVersionRetry(for app: iTunesSearchResult) {
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard self.selectedApp?.trackId == app.trackId else { return }
            guard self.availableVersions.count <= 1 else { return }
            self.loadVersionsForApp(app, allowRetry: false)
        }
    }

    var versionPickerSheet: some SwiftUI.View {
        NavigationStack {
            ZStack {
                ContentCanvasBackground()
                    .environmentObject(themeManager)

                VStack(spacing: 0) {
                    versionPickerAccountIndicator
                    // Always show Apple detail immediately; versions load into the list below.
                    versionsListView
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChangeCompat(of: availableVersions.map(\.versionId)) { ids in
                if selectedVersionId.isEmpty || !ids.contains(selectedVersionId) {
                    selectedVersionId = ids.first ?? ""
                }
            }
        }
    }

    var loadingVersionsView: some SwiftUI.View {
        VStack(spacing: 24) {
            ProgressView()
                .scaleEffect(1.2)
            Text("loading_versions".localized)
                .font(.body)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    func errorView(error: String) -> some SwiftUI.View {
        VStack(spacing: 24) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundColor(.red)
            Text("load_failed".localized)
                .font(.system(size: 22, weight: .semibold))
            Text(error)
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button("retry".localized) {
                if let app = selectedApp {
                    loadVersionsForApp(app)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var selectedStoreVersion: StoreAppVersion? {
        availableVersions.first { $0.versionId == selectedVersionId } ?? availableVersions.first
    }

    private var versionsListView: some SwiftUI.View {
        let accent = themeManager.accentColor
        let app = selectedApp
        let screenshots = app?.screenshotURLs(for: searchType) ?? []
        let visibleCap = Self.versionsPreviewCap
        let versionsHeight = CGFloat(min(availableVersions.count, visibleCap)) * Self.versionRowHeight
            + CGFloat(max(0, min(availableVersions.count, visibleCap) - 1)) * 10

        return VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    appleInfoCard(app: app, accent: accent, deviceFamily: searchType)

                    Text("SCREENSHOTS")
                        .font(.system(size: 13, weight: .bold))
                        .kerning(1.5)
                        .foregroundStyle(.secondary)

                    if screenshots.isEmpty {
                        Text("No screenshots.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(Array(screenshots.prefix(8).enumerated()), id: \.offset) { _, urlString in
                                    if let url = URL(string: urlString) {
                                        AsyncImage(url: url) { phase in
                                            if let img = phase.image {
                                                img.resizable().scaledToFill()
                                            } else {
                                                Color.black.overlay(ProgressView().tint(accent))
                                            }
                                        }
                                        .frame(width: 150, height: 325)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(FlatChrome.hairline, lineWidth: 1)
                                        )
                                    }
                                }
                            }
                        }
                    }

                    if let request = detailDownloadRequest {
                        DecryptDetailInlineDownload(
                            request: request,
                            accent: accent
                        )
                    } else if isLoadingVersions {
                        Text("Versions Available")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.secondary)
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(accent)
                            Text("loading_versions".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: max(versionsHeight, 120))
                    } else if let error = versionError, availableVersions.isEmpty {
                        Text("Versions Available")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.secondary)
                        VStack(spacing: 12) {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                            Button("retry".localized) {
                                if let app = selectedApp { loadVersionsForApp(app) }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: max(versionsHeight, 120))
                    } else {
                        Text("\(availableVersions.count) Versions Available")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.secondary)

                        ScrollView(showsIndicators: availableVersions.count > visibleCap) {
                            LazyVStack(spacing: 10) {
                                ForEach(availableVersions, id: \.id) { version in
                                    createModernVersionRow(version: version, accent: accent)
                                }
                            }
                        }
                        .frame(height: versionsHeight)
                        .clipped()
                    }

                    Spacer(minLength: 12)
                }
                .padding(16)
            }

            if let request = detailDownloadRequest {
                DecryptDetailFooterBar(
                    request: request,
                    accent: accent,
                    canStartDownload: selectedStoreVersion != nil,
                    preferCTL: prefersAppStoreCtlPath,
                    onDownload: {
                        // Prefer CTL: never CDN-download an encrypted IPA just to FairPlay it.
                        if prefersAppStoreCtlPath, let app = selectedApp {
                            startAppStoreCtl(app: app)
                            return
                        }
                        Task {
                            guard let app = selectedApp, let version = selectedStoreVersion else { return }
                            await downloadVersion(app: app, version: version)
                        }
                    },
                    onDecrypt: {
                        if prefersAppStoreCtlPath, let app = selectedApp {
                            startAppStoreCtl(app: app)
                        } else {
                            openDecryptForDetailDownload(request)
                        }
                    }
                )
            } else {
                decryptDetailBottomBar(accent: accent)
            }
        }
    }

    private func appleInfoCard(
        app: iTunesSearchResult?,
        accent: Color,
        deviceFamily: DeviceFamily
    ) -> some View {
        let seller = (app?.sellerName ?? app?.artistName ?? "APPLE").uppercased()
        let storefrontLine = "\(seller) · \(deviceFamily.storefrontBadge)"
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    ResourceImage(
                        url: URL(string: app?.artworkUrl512 ?? app?.artworkUrl100 ?? ""),
                        pointSize: CGSize(width: 64, height: 64),
                        contentMode: .fill,
                        cornerRadius: 14,
                        showsBorder: true
                    )
                    .frame(width: 64, height: 64)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(app?.trackName ?? "APP")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        Text(app?.artistName ?? app?.sellerName ?? "")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                        Text(app?.bundleId ?? "")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(accent.opacity(0.8))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let genre = app?.primaryGenreName, !genre.isEmpty {
                            Text(genre)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(accent.opacity(0.14), in: Capsule())
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(storefrontLine)
                        .font(.system(size: 12, weight: .bold))
                        .kerning(1)
                        .foregroundStyle(accent)

                    if let rating = app?.averageUserRating, rating > 0,
                       let count = app?.userRatingCount, count > 0 {
                        HStack(spacing: 6) {
                            StarRatingView(rating: rating, size: 12)
                            Text(String(format: "%.1f", rating))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("(\(CompactNumber.string(count)))")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            if let age = app?.contentAdvisoryRating, !age.isEmpty {
                                Text("· \(age)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.system(size: 13))
                            .foregroundStyle(accent)
                        ScrollView(showsIndicators: true) {
                            Text(app?.description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                                 ? (app?.description ?? "")
                                 : "No description.")
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: Self.descriptionScrollHeight)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(spacing: 6) {
                appleStat("v\(app?.version ?? "—")", "VERSION", accent: accent)
                appleStat(app?.formattedFileSize.isEmpty == false ? (app?.formattedFileSize ?? "—") : "—", "SIZE", accent: accent)
                appleStat(app?.relativeReleaseLabel.isEmpty == false ? (app?.relativeReleaseLabel ?? "—") : "—", "UPDATED", accent: accent)
                appleStat(
                    deviceFamily.formattedMinimumOS(app?.minimumOsVersion) ?? "—",
                    "REQUIRES",
                    accent: accent
                )
                devicePackagesMetaSlot(accent: accent)
            }
            .frame(width: 74)
        }
        .padding(.vertical, 10)
    }

    /// Compact device picker in the meta column: icon + chevron, small title under.
    @ViewBuilder
    private func devicePackagesMetaSlot(accent: Color) -> some View {
        let available = devicePackageOffers.filter { $0.isAvailable && $0.family.isSelectable }
        let selected = available.first(where: { $0.family == searchType }) ?? available.first
        let hideSlot = !isLoadingDevicePackages && available.isEmpty && !devicePackageOffers.isEmpty

        if hideSlot {
            EmptyView()
        } else {
            VStack(spacing: 4) {
                if isLoadingDevicePackages && selected == nil {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(accent)
                        .frame(height: 18)
                } else if let selected {
                    Menu {
                        ForEach(available) { row in
                            Button {
                                selectDevicePackageFamily(row.family)
                            } label: {
                                HStack {
                                    Image(systemName: row.family.systemImage)
                                    Text(row.family.displayName)
                                    if let offer = row.offer {
                                        Text(offer.displayVersion.map { "v\($0)" }
                                               ?? offer.externalVersionId)
                                            .foregroundStyle(.secondary)
                                    }
                                    if row.family == searchType {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: selected.family.systemImage)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(accent)
                            if available.count > 1 {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(accent.opacity(0.85))
                            }
                        }
                        .frame(height: 18)
                    }
                    .disabled(available.count < 2)
                    .accessibilityLabel("\(selected.family.displayName)")
                    .accessibilityHint("device_packages_title".localized)
                } else {
                    Image(systemName: searchType.systemImage)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent.opacity(0.45))
                        .frame(height: 18)
                }

                Text("device_packages_title".localized)
                    .font(.system(size: 8, weight: .semibold))
                    .kerning(0.4)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private func appleStat(_ value: String, _ label: String, accent: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 8, weight: .semibold))
                .kerning(0.8)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func createModernVersionRow(version: StoreAppVersion, accent: Color) -> some View {
        let sel = version.versionId == selectedVersionId
            || (selectedVersionId.isEmpty && version.versionId == availableVersions.first?.versionId)
        let dateLabel = getVersionDate(version: version) ?? ""
        let sizeLabel = selectedApp?.formattedFileSize ?? ""
        let changelog = getVersionChangelog(version: version)
        let trackId = selectedApp?.trackId ?? 0

        return HStack(alignment: .top, spacing: 12) {
            Button {
                selectedVersionId = version.versionId
                Task {
                    if let app = selectedApp {
                        await downloadVersion(app: app, version: version)
                    }
                }
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 28))
                    .foregroundStyle(accent)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("v\(version.versionString)")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if version.keptFromBeforeDelist {
                        Text("Kept from before delist")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous).fill(accent.opacity(0.18))
                            )
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button {
                        toggleVersionPin(version, trackId: trackId)
                    } label: {
                        Image(systemName: version.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(version.isPinned ? accent : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(version.isPinned ? "Unpin version" : "Pin version")
                    if !dateLabel.isEmpty {
                        Text(dateLabel)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if sel {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(accent)
                    }
                }

                HStack(alignment: .bottom, spacing: 8) {
                    ScrollView(showsIndicators: !changelog.isEmpty) {
                        if changelog.isEmpty {
                            Text("version_no_release_notes".localized)
                                .font(.system(size: 12).italic())
                                .foregroundStyle(.secondary.opacity(0.7))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(changelog)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(height: Self.versionChangelogHeight)

                    if !sizeLabel.isEmpty {
                        Text(sizeLabel)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(accent.opacity(0.9))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                selectedVersionId = version.versionId
                // No menu popup — tap a version to run the active path immediately.
                performPrimaryFetchAction(version: version)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: Self.versionRowHeight - 10, alignment: .topLeading)
        .background(sel ? accent.opacity(0.12) : Color.black)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(sel ? accent.opacity(0.35) : FlatChrome.hairline, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// Prefer AppStoreCTL when toggled on for free apps.
    /// On Dopamine, spawn uses jbserver checkin + trust-cache (see `ExternalProcess`).
    /// Availability is checked when starting CTL (refresh + error), not used to gate routing.
    /// CTL only installs onto this phone/pad — TV / Watch / Mac must use CDN download.
    private var prefersAppStoreCtlPath: Bool {
        // AppStoreCTL is jailbreak / Dopamine / TrollStore only — never Prefer on plain sideload.
        let freeApp = (selectedApp?.price ?? 0) == 0
        return freeApp
            && AppStoreCtl.isSupportedHost
            && preferAppStoreCtl
            && searchType.supportsAppStoreCtl
    }

    private func decryptDetailBottomBar(accent: Color) -> some View {
        let preferCTL = prefersAppStoreCtlPath
        return HStack(spacing: 8) {
            Button {
                performPrimaryFetchAction(version: selectedStoreVersion)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: preferCTL ? "lock.open.fill" : "arrow.down.circle")
                        .font(.system(size: 26))
                        .frame(width: 28, height: 28)
                    Text(preferCTL ? "appstorectl_action".localized : "Download")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle(accent)
                .frame(width: 100)
            }
            .buttonStyle(.plain)
            .disabled(preferCTL ? selectedApp == nil : selectedStoreVersion == nil)

            UnLCreditFooter(accent: accent)
                .frame(maxWidth: .infinity)

            VStack(spacing: 4) {
                Image(systemName: "lock.open.fill")
                    .font(.system(size: 26))
                    .frame(width: 28, height: 28)
                Text("Decrypt")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .frame(width: 100)
            .accessibilityLabel("Decrypt")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Color.black)
        .overlay(Rectangle().fill(FlatChrome.hairline).frame(height: 1), alignment: .top)
    }

    @MainActor
    private func toggleVersionPin(_ version: StoreAppVersion, trackId: Int) {
        guard trackId > 0 else { return }
        let next = !VersionPinStore.isPinned(trackId: trackId, version: version)
        VersionPinStore.setPinned(next, trackId: trackId, version: version)
        if let idx = availableVersions.firstIndex(where: {
            (!$0.versionId.isEmpty && $0.versionId == version.versionId)
                || ($0.versionId.isEmpty && $0.versionString == version.versionString)
        }) {
            availableVersions[idx].isPinned = next
            if next { availableVersions[idx].keptFromBeforeDelist = true }
        }
        VersionListCache.applyPins(&availableVersions, trackId: trackId)
        VersionListCache.shared.set(
            availableVersions,
            for: trackId,
            deviceFamily: searchType,
            preserveHistory: purchasedTrackIds.contains(trackId)
        )
        SoundEffects.play(.tick)
    }

    private func performPrimaryFetchAction(version: StoreAppVersion?) {
        guard let app = selectedApp else { return }
        if prefersAppStoreCtlPath {
            startAppStoreCtl(app: app)
            return
        }
        guard let version else { return }
        Task { await downloadVersion(app: app, version: version) }
    }

    @MainActor
    private func startAppStoreCtl(app: iTunesSearchResult) {
        guard !app.bundleId.isEmpty else {
            purchaseAlertText = "api_err_app_not_found".localized
            showPurchaseAlert = true
            return
        }
        if (app.price ?? 0) > 0 {
            // (6) Clearer paid UX — CTL never purchases paid titles.
            purchaseAlertText = "appstorectl_err_paid_detail".localized
            showPurchaseAlert = true
            return
        }
        appStoreCtl.refresh()
        // Missing CLI → still open the session so spawn-blocked FairPlay fallback can run
        // after a clear console note (or surface missing when Prefer is off elsewhere).
        guard appStoreCtl.isAvailable else {
            purchaseAlertText = "appstorectl_err_missing".localized
            showPurchaseAlert = true
            return
        }
        // Version picker is a sheet — dismiss it first so the CTL fullScreenCover can present.
        if showVersionPicker {
            pendingAppStoreCtlApp = app
            showVersionPicker = false
            return
        }
        presentAppStoreCtl(app)
    }

    @MainActor
    private func presentAppStoreCtl(_ app: iTunesSearchResult) {
        let evid = selectedVersionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = AppStoreCtlSession(
            title: app.trackName,
            bundleID: app.bundleId,
            adamID: app.trackId > 0 ? app.trackId : nil,
            evid: evid.isEmpty ? nil : evid,
            iconURL: URL(string: app.artworkUrl512 ?? app.artworkUrl100 ?? "")
        )
        appStoreCtlSession = session
        session.start()
    }

    @MainActor
    private func presentDecryptConsoleOrImporter() {
        let store = DecryptInboxStore.shared
        if let running = store.jobs.first(where: { $0.state == .running }) {
            decryptConsoleJob = running
            return
        }
        if let ready = store.jobs.first(where: { $0.state == .ready }) {
            store.start(ready)
            decryptConsoleJob = ready
            return
        }
        if let finished = store.jobs.first(where: { $0.state == .completed || $0.state == .failed }) {
            decryptConsoleJob = finished
            return
        }
        showDecryptImporter = true
    }

    @MainActor
    private func importAndPresentDecryptConsole(url: URL) async {
        _ = await DecryptInboxStore.shared.importIPAs(from: [url])
        if let job = DecryptInboxStore.shared.jobs.first(where: {
            $0.url.lastPathComponent == url.lastPathComponent
        }) ?? DecryptInboxStore.shared.jobs.first {
            if job.state == .ready {
                DecryptInboxStore.shared.start(job)
            }
            decryptConsoleJob = job
        }
    }

    @MainActor
    private func openDecryptForDetailDownload(_ request: DownloadRequest) {
        guard let path = request.localFilePath else { return }
        let url = URL(fileURLWithPath: path)
        let family = request.package.deviceFamily

        // Mac packages use hand-rolled StoreAgent unwrap — same Library handoff as DownloadCardView.
        if family == .mac
            || url.pathExtension.lowercased() == "pkg"
            || MacPackageDecryptor.shouldUseStoreAgentUnwrap(url: url, deviceFamily: family) {
            showVersionPicker = false
            detailDownloadRequest = nil
            LibraryDecryptHandoff.shared.trigger(request.id)
            return
        }

        showVersionPicker = false
        detailDownloadRequest = nil
        Task {
            await importAndPresentDecryptConsole(url: url)
        }
    }

    private func getVersionNumber(version: StoreAppVersion) -> String {
        return String(format: "version_x".localized, version.versionString)
    }

    private func getVersionDate(version: StoreAppVersion) -> String? {
        let versionStr = version.versionString

        if let date = version.formattedReleaseDate {
            return date
        }

        if let h = versionHistory.first(where: { $0.version == versionStr }) {
            return h.formattedDate
        }

        // Exact prefix only when history entry is a full component match (avoid 17.1 → 17.17).
        if let h = versionHistory.first(where: {
            $0.version == versionStr
                || versionStr.hasPrefix($0.version + ".")
                || $0.version.hasPrefix(versionStr + ".")
        }) {
            return h.formattedDate
        }

        return nil
    }

    /// What's New text for a version row (Store merge, iTunes history, or current app notes).
    private func getVersionChangelog(version: StoreAppVersion) -> String {
        if let notes = version.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines),
           !notes.isEmpty {
            return notes
        }

        let versionStr = version.versionString
        if let h = versionHistory.first(where: { $0.version == versionStr }),
           let notes = h.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines),
           !notes.isEmpty {
            return notes
        }

        if let h = versionHistory.first(where: {
            $0.version == versionStr
                || versionStr.hasPrefix($0.version + ".")
                || $0.version.hasPrefix(versionStr + ".")
        }),
           let notes = h.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines),
           !notes.isEmpty {
            return notes
        }

        // Latest Store listing notes when this row is the current build.
        if version.isCurrent
            || versionStr == (selectedApp?.version ?? "") {
            if let notes = selectedApp?.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines),
               !notes.isEmpty {
                return notes
            }
        }

        return ""
    }

    @MainActor
    func downloadVersion(app: iTunesSearchResult, version: StoreAppVersion) async {
        guard detailDownloadRequest == nil else { return }
        guard appStore.selectedAccount != nil else {
            purchaseAlertText = "session_err_no_account".localized
            showPurchaseAlert = true
            return
        }

        var resolvedApp = app
        if resolvedApp.bundleId.isEmpty, resolvedApp.trackId > 0 {
            resolvedApp = await Self.resolveDelistedApp(resolvedApp)
            selectedApp = resolvedApp
        }
        let appId = resolvedApp.trackId
        guard appId > 0 else {
            purchaseAlertText = "api_err_app_not_found".localized
            showPurchaseAlert = true
            return
        }

        selectedVersionId = version.versionId

        let downloadId = UnifiedDownloadManager.shared.addDownload(
            bundleIdentifier: resolvedApp.bundleId,
            name: resolvedApp.trackName,
            version: version.versionString,
            identifier: appId,
            iconURL: resolvedApp.artworkUrl512,
            versionId: version.versionId,
            price: resolvedApp.price,
            currency: resolvedApp.currency,
            deviceFamily: searchType
        )

        if let request = UnifiedDownloadManager.shared.downloadRequests.first(where: { $0.id == downloadId }) {
            withAnimation(.easeInOut(duration: 0.25)) {
                detailDownloadRequest = request
            }
            UnifiedDownloadManager.shared.startDownload(for: request)

            // Fetch → decrypt for every acquisition path (ipatool download + FairPlay / Mac unwrap).
            let outcome = await waitForDetailDownload(request)
            guard outcome == .completed else { return }
            if searchType.supportsOnDeviceDecrypt {
                openDecryptForDetailDownload(request)
            }
        }
    }

    /// Compact Apple ID + AS License chip for the chrome strip under the title row.
    private var decryptChromeAccountStrip: some SwiftUI.View {
        HStack(spacing: 10) {
            Button {
                showAccountSheet = true
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    if let account = appStore.selectedAccount {
                        Text("current_account".localized)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 5) {
                            Text(account.email)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        Text(appStore.loggedInStorefrontsSummary.isEmpty
                             ? "\(flag(country: account.countryCode)) \(RegionNames.localizedName(for: account.countryCode))"
                             : appStore.loggedInStorefrontsSummary)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                    } else {
                        Text("current_account".localized)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("SIGN IN")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(themeManager.accentColor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            SettingsAccountChip()
                .environmentObject(themeManager)
        }
    }

    private var versionPickerAccountIndicator: some SwiftUI.View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let account = appStore.selectedAccount {
                    Text("use_account".localized)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Text(account.email)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }

                    Text(appStore.loggedInStorefrontsSummary.isEmpty
                         ? "\(flag(country: account.countryCode)) \(RegionNames.localizedName(for: account.countryCode))"
                         : appStore.loggedInStorefrontsSummary)
                        .font(.caption2.weight(.semibold).monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                } else {
                    Image(systemName: "person.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            Button {
                showVersionPicker = false
                detailDownloadRequest = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(themeManager.accentColor)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("close".localized)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black)
    }

    @MainActor
    private func handleDownloadApp(_ app: iTunesSearchResult) {
        loadVersionsForApp(app)

        guard let account = appStore.selectedAccount else { return }
        if purchasedTrackIds.contains(app.trackId) { return }
        guard purchasingTrackId == nil else { return }

        Task {
            await MainActor.run { purchasingTrackId = app.trackId }
            defer { Task { await MainActor.run { purchasingTrackId = nil } } }

            if (app.price ?? 0) == 0 {
                do {
                    _ = try await withTimeout(seconds: 50, operation: { @Sendable in
                        await PurchaseManager.shared.purchaseAppIfNeeded(
                            appIdentifier: String(app.trackId),
                            account: account,
                            countryCode: account.countryCode,
                            isFree: true,
                            deviceFamily: self.searchType
                        )
                    })
                    await MainActor.run {
                        _ = purchasedTrackIds.insert(app.trackId)
                    }
                } catch is SearchTimeoutError {
                    let owned = await quickOwnershipCheck(app, account: account)
                    if owned {
                        await MainActor.run { _ = purchasedTrackIds.insert(app.trackId) }
                    }
                } catch {
                }
                return
            }

            let check = await PurchaseManager.shared.checkAppOwnership(
                appIdentifier: String(app.trackId),
                account: account,
                countryCode: account.countryCode,
                deviceFamily: searchType
            )
            if case .success(true) = check {
                await MainActor.run { _ = purchasedTrackIds.insert(app.trackId) }
            }
        }
    }

    var directEntrySheet: some SwiftUI.View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("delisted_lookup_placeholder".localized, text: $directInput)
                        .font(.body)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { resolveDirect() }
                        .onChangeCompat(of: directInput) { _ in
                            scheduleDelistedLiveSearch()
                        }
                    if UIPasteboard.general.hasStrings {
                        Button {
                            if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !pasted.isEmpty {
                                directInput = pasted
                            }
                        } label: {
                            Text("sign_device_paste".localized)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(themeManager.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        resolveDirect()
                    } label: {
                        if delistedSearching {
                            ProgressView()
                                .frame(width: 18, height: 18)
                        } else {
                            Image(systemName: "arrow.forward.circle.fill")
                                .font(.system(size: 18))
                                .foregroundColor(themeManager.accentColor)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(directInput.trimmingCharacters(in: .whitespaces).isEmpty || delistedSearching)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(FlatChrome.row))
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Text("delisted_lookup_hint".localized)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                List {
                    if delistedSearching {
                        Section {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("delisted_searching".localized)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            .listRowBackground(Color.clear)
                        }
                    }

                    if !delistedLiveResults.isEmpty {
                        Section(header: Text("delisted_results".localized)) {
                            ForEach(delistedLiveResults, id: \.trackId) { app in
                                Button {
                                    openDelistedLiveResult(app)
                                } label: {
                                    delistedRow(
                                        title: app.trackName,
                                        subtitle: app.bundleId.isEmpty ? "ID \(app.trackId)" : app.bundleId,
                                        iconURL: app.artworkUrl100 ?? app.artworkUrl512,
                                        systemFallback: "archivebox"
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if !app.bundleId.isEmpty {
                                        Button {
                                            UIPasteboard.general.string = app.bundleId
                                        } label: {
                                            Label("delisted_copy_bundle".localized, systemImage: "doc.on.doc")
                                        }
                                    }
                                    Button {
                                        UIPasteboard.general.string = String(app.trackId)
                                    } label: {
                                        Label("delisted_copy_track".localized, systemImage: "number")
                                    }
                                }
                            }
                        }
                    }

                    let curated = filteredDelistedDirectory
                    if !curated.isEmpty {
                        Section(header: Text("delisted_pinned".localized)) {
                            ForEach(curated, id: \.id) { entry in
                                Button {
                                    openTrackId(Int(entry.id) ?? 0)
                                } label: {
                                    delistedRow(
                                        title: entry.name,
                                        subtitle: "ID \(entry.id)",
                                        iconURL: delistedIconURL(forPinned: entry),
                                        systemFallback: "archivebox"
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        UIPasteboard.general.string = entry.id
                                    } label: {
                                        Label("delisted_copy_track".localized, systemImage: "doc.on.doc")
                                    }
                                    if let url = entry.source, !url.isEmpty {
                                        Button {
                                            UIPasteboard.general.string = url
                                        } label: {
                                            Label("copy".localized, systemImage: "link")
                                        }
                                    }
                                }
                            }
                        }
                    }

                    let history = filteredDelistedHistory
                    if !history.isEmpty {
                        Section {
                            ForEach(history) { entry in
                                Button {
                                    if let trackId = entry.trackId, trackId > 0 {
                                        openTrackId(trackId)
                                    } else {
                                        directInput = entry.bundleId
                                        resolveDirect()
                                    }
                                } label: {
                                    delistedRow(
                                        title: entry.name,
                                        subtitle: entry.bundleId,
                                        iconURL: delistedIconURL(forHistory: entry),
                                        systemFallback: "app.fill"
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        UIPasteboard.general.string = entry.bundleId
                                    } label: {
                                        Label("delisted_copy_bundle".localized, systemImage: "doc.on.doc")
                                    }
                                    if let trackId = entry.trackId, trackId > 0 {
                                        Button {
                                            UIPasteboard.general.string = String(trackId)
                                        } label: {
                                            Label("delisted_copy_track".localized, systemImage: "number")
                                        }
                                    }
                                }
                            }
                            .onDelete { offsets in
                                let doomed = offsets.map { history[$0] }
                                for entry in doomed {
                                    AppDirectory.shared.remove(bundleId: entry.bundleId)
                                }
                                reloadDelistedHistory()
                            }
                        } header: {
                            HStack {
                                Text("search_history".localized)
                                Spacer()
                                if !delistedHistory.isEmpty {
                                    Button("clear_all".localized) {
                                        AppDirectory.shared.clearAll()
                                        reloadDelistedHistory()
                                        directInput = ""
                                        delistedLiveResults = []
                                    }
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .textCase(nil)
                                }
                            }
                        }
                    }

                    if !delistedSearching,
                       curated.isEmpty,
                       history.isEmpty,
                       delistedLiveResults.isEmpty {
                        Section {
                            Text(
                                directInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? "delisted_lookup_hint".localized
                                    : "delisted_no_matches".localized
                            )
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .listRowBackground(Color.clear)
                        }
                    }
                }
                .listStyle(.plain)
            }
            .navigationTitle("legacy_apps_delisted".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("close".localized) { showDirectSheet = false }
                        .foregroundColor(themeManager.accentColor)
                }
            }
            .onAppear {
                reloadDelistedHistory()
                scheduleDelistedIconEnrichment()
            }
            .onDisappear {
                delistedSearchTask?.cancel()
                delistedSearchTask = nil
                delistedIconEnrichTask?.cancel()
                delistedIconEnrichTask = nil
            }
        }
        .navigationViewStyle(.stack)
    }

    private var filteredDelistedDirectory: [NameDirectoryEntry] {
        let needle = directInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return NameDirectory.all }
        return NameDirectory.matches(needle)
    }

    private var filteredDelistedHistory: [DirectoryEntry] {
        let needle = directInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return delistedHistory }
        return AppDirectory.shared.search(matching: needle)
    }

    private func reloadDelistedHistory() {
        delistedHistory = AppDirectory.shared.allEntries()
        scheduleDelistedIconEnrichment()
    }

    private func delistedIconURL(forPinned entry: NameDirectoryEntry) -> String? {
        if let cached = delistedIconURLs[entry.id], !cached.isEmpty { return cached }
        if let trackId = Int(entry.id),
           let stored = AppDirectory.shared.entry(forTrackId: trackId)?.iconURL,
           !stored.isEmpty {
            return stored
        }
        return nil
    }

    private func delistedIconURL(forHistory entry: DirectoryEntry) -> String? {
        if let icon = entry.iconURL, !icon.isEmpty { return icon }
        if let trackId = entry.trackId, trackId > 0,
           let cached = delistedIconURLs[String(trackId)], !cached.isEmpty {
            return cached
        }
        if let cached = delistedIconURLs[entry.bundleId], !cached.isEmpty {
            return cached
        }
        return nil
    }

    private func scheduleDelistedIconEnrichment() {
        delistedIconEnrichTask?.cancel()
        delistedIconEnrichTask = Task { await enrichMissingDelistedIcons() }
    }

    @MainActor
    private func enrichMissingDelistedIcons() async {
        let region = appStore.sessionStorefrontCountry
        var neededTrackIds: [Int] = []
        var seen = Set<Int>()

        for entry in NameDirectory.all {
            guard let trackId = Int(entry.id), trackId > 0, seen.insert(trackId).inserted else { continue }
            if delistedIconURL(forPinned: entry) != nil { continue }
            neededTrackIds.append(trackId)
        }
        for entry in delistedHistory {
            if let icon = entry.iconURL, !icon.isEmpty { continue }
            if let trackId = entry.trackId, trackId > 0, seen.insert(trackId).inserted {
                neededTrackIds.append(trackId)
            }
        }

        guard !neededTrackIds.isEmpty else { return }

        let countries = [region.lowercased(), "us", "cn"].filter { !$0.isEmpty }
        var uniqueCountries: [String] = []
        var seenCountry = Set<String>()
        for country in countries where seenCountry.insert(country).inserted {
            uniqueCountries.append(country)
        }

        let entity = searchType.softwareType
        var entities = [entity]
        if let fallback = searchType.softwareTypeFallback {
            entities.append(fallback)
        }

        var found: [Int: String] = [:]
        for country in uniqueCountries {
            let missing = neededTrackIds.filter { found[$0] == nil }
            guard !missing.isEmpty else { break }
            let chunked = stride(from: 0, to: missing.count, by: 50).map {
                Array(missing[$0..<min($0 + 50, missing.count)])
            }
            for chunk in chunked {
                guard !Task.isCancelled else { return }
                let joined = chunk.map(String.init).joined(separator: ",")
                for entityName in entities {
                    guard let url = URL(string: "https://itunes.apple.com/lookup?id=\(joined)&country=\(country)&entity=\(entityName)"),
                          let (data, _) = try? await URLSession.shared.data(from: url),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let results = json["results"] as? [[String: Any]] else { continue }
                    for item in results {
                        guard let trackId = item["trackId"] as? Int else { continue }
                        let artwork = (item["artworkUrl512"] as? String)
                            ?? (item["artworkUrl100"] as? String)
                            ?? (item["artworkUrl60"] as? String)
                        guard let artwork, !artwork.isEmpty else { continue }
                        found[trackId] = artwork
                    }
                }
            }
        }

        // Still-missing track IDs (often fully delisted): try agzy artwork.
        let stillMissing = neededTrackIds.filter { found[$0] == nil }
        for trackId in stillMissing.prefix(30) {
            guard !Task.isCancelled else { return }
            if let artwork = await Self.agzyArtworkURL(trackId: trackId) {
                found[trackId] = artwork
            }
        }

        guard !Task.isCancelled else { return }

        for (trackId, artwork) in found {
            delistedIconURLs[String(trackId)] = artwork
            if let existing = AppDirectory.shared.entry(forTrackId: trackId) {
                var updated = existing
                if (updated.iconURL ?? "").isEmpty {
                    updated.iconURL = artwork
                    AppDirectory.shared.record(entry: updated)
                }
            }
        }

        // Bundle-id history without trackId: try one-by-one lookup.
        for entry in delistedHistory where (entry.iconURL ?? "").isEmpty && (entry.trackId ?? 0) <= 0 {
            guard !entry.bundleId.isEmpty, delistedIconURLs[entry.bundleId] == nil else { continue }
            guard !Task.isCancelled else { return }
            if let hit = await Self.lookupAcrossRegions(
                bundleId: entry.bundleId,
                accountRegion: region,
                deviceFamily: searchType
               ),
               let artwork = hit.artworkUrl512 ?? hit.artworkUrl100 ?? hit.artworkUrl60 {
                delistedIconURLs[entry.bundleId] = artwork
                var updated = entry
                updated.iconURL = artwork
                if hit.trackId > 0 { updated.trackId = hit.trackId }
                AppDirectory.shared.record(entry: updated)
            }
        }

        if !found.isEmpty {
            reloadDelistedHistoryWithoutEnrich()
        }
    }

    private static func agzyArtworkURL(trackId: Int) async -> String? {
        guard trackId > 0,
              let url = URL(string: "https://app.agzy.cn/searchVersion?appid=\(trackId)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["pic", "icon", "artworkUrl512", "artworkUrl100"] {
            if let value = obj[key] as? String, !value.isEmpty, value.contains("http") {
                return value
            }
        }
        return nil
    }

    private func reloadDelistedHistoryWithoutEnrich() {
        delistedHistory = AppDirectory.shared.allEntries()
    }

    /// Reverse-DNS style (e.g. com.foo.bar) — not a free-text app name.
    private func looksLikeBundleId(_ input: String) -> Bool {
        let parts = input.split(separator: ".")
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }

    private func scheduleDelistedLiveSearch() {
        delistedSearchTask?.cancel()
        let needle = directInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty {
            delistedLiveResults = []
            delistedSearching = false
            return
        }
        // IDs / bundle IDs resolve on submit; live search is for names.
        if AppStoreLink.extractAdamID(from: needle) != nil || looksLikeBundleId(needle) {
            delistedLiveResults = []
            delistedSearching = false
            return
        }
        guard needle.count >= 2 else {
            delistedLiveResults = []
            delistedSearching = false
            return
        }
        delistedSearchTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            await runDelistedNameSearch(needle)
        }
    }

    @MainActor
    private func runDelistedNameSearch(_ term: String) async {
        delistedSearching = true
        let rawHits = await fetchLegacyApps(term: term, exclude: [])
        guard !Task.isCancelled else { return }
        // Agzy hits often lack bundleId — resolve so icons persist into history.
        var resolved: [iTunesSearchResult] = []
        for hit in rawHits {
            if hit.bundleId.isEmpty {
                resolved.append(await Self.resolveDelistedApp(hit))
            } else {
                resolved.append(hit)
            }
        }
        delistedLiveResults = resolved
        if !resolved.isEmpty {
            AppDirectory.shared.record(apps: resolved)
            for hit in resolved {
                if let artwork = hit.artworkUrl512 ?? hit.artworkUrl100 ?? hit.artworkUrl60, !artwork.isEmpty {
                    if hit.trackId > 0 { delistedIconURLs[String(hit.trackId)] = artwork }
                    if !hit.bundleId.isEmpty { delistedIconURLs[hit.bundleId] = artwork }
                }
            }
            reloadDelistedHistory()
        }
        delistedSearching = false
    }

    private func openDelistedLiveResult(_ app: iTunesSearchResult) {
        Task {
            let resolved = app.bundleId.isEmpty ? await Self.resolveDelistedApp(app) : app
            await MainActor.run {
                AppDirectory.shared.record(apps: [resolved])
                if let artwork = resolved.artworkUrl512 ?? resolved.artworkUrl100 ?? resolved.artworkUrl60,
                   !artwork.isEmpty {
                    if resolved.trackId > 0 { delistedIconURLs[String(resolved.trackId)] = artwork }
                    if !resolved.bundleId.isEmpty { delistedIconURLs[resolved.bundleId] = artwork }
                }
                reloadDelistedHistory()
                searchResult.insert(resolved, at: 0)
                showDirectSheet = false
                directInput = ""
                delistedLiveResults = []
            }
        }
    }

    @ViewBuilder
    private func delistedRow(
        title: String,
        subtitle: String,
        iconURL: String?,
        systemFallback: String
    ) -> some View {
        HStack(spacing: 10) {
            if let iconURL, let url = URL(string: iconURL), !iconURL.isEmpty {
                ResourceImage(
                    url: url,
                    pointSize: CGSize(width: 36, height: 36),
                    contentMode: .fill,
                    cornerRadius: 8,
                    showsBorder: true,
                    placeholderColor: FlatChrome.row
                )
                .frame(width: 36, height: 36)
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(FlatChrome.row)
                    .frame(width: 36, height: 36)
                    .overlay(
                        Image(systemName: systemFallback)
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                    )
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(.primary).lineLimit(1)
                Text(subtitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
        }
    }

    private func resolveDirect() {
        let input = directInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        _ = appStore.activateStorefrontMatchingInput(input)
        let region = appStore.sessionStorefrontCountry
        let storefronts = appStore.searchStorefrontCountries

        if let trackId = AppStoreLink.extractAdamID(from: input) {
            openTrackId(trackId, preferred: region, storefronts: storefronts)
            return
        }

        // Free-text name → live delisted catalog search (stay on sheet).
        if !looksLikeBundleId(input) {
            delistedSearchTask?.cancel()
            Task { await runDelistedNameSearch(input) }
            return
        }

        let bundleId = input
        Task {
            let family = await MainActor.run { self.searchType }
            if let resolved = await lookupBundleAcrossLoggedInStorefronts(
                bundleId: bundleId,
                preferred: region,
                storefronts: storefronts,
                family: family
            ) {
                await MainActor.run {
                    AppDirectory.shared.record(apps: [resolved.hit])
                    reloadDelistedHistory()
                    searchResult.insert(resolved.hit, at: 0)
                    showDirectSheet = false
                    directInput = ""
                }
                return
            }
            // Metadata-only fallback outside signed-in storefronts.
            if let hit = await Self.lookupAcrossRegions(
                bundleId: bundleId,
                accountRegion: region,
                deviceFamily: family
            ) {
                await MainActor.run {
                    AppDirectory.shared.record(apps: [hit])
                    reloadDelistedHistory()
                    searchResult.insert(hit, at: 0)
                    showDirectSheet = false
                    directInput = ""
                }
            } else if let entry = AppDirectory.shared.entry(forBundleId: bundleId),
                      let result = Self.legacyResult(from: entry) {
                await MainActor.run {
                    legacyResults.insert(result, at: 0)
                    showDirectSheet = false
                    directInput = ""
                }
            } else {
                // Bundle unknown to iTunes — fall through to delisted catalog search.
                await runDelistedNameSearch(bundleId)
            }
        }
    }

    private func openTrackId(
        _ trackId: Int,
        preferred: String? = nil,
        storefronts: [String]? = nil
    ) {
        guard trackId > 0 else { return }
        let region = preferred ?? appStore.sessionStorefrontCountry
        let regions = storefronts ?? appStore.searchStorefrontCountries
        let family = searchType
        Task {
            var result: iTunesSearchResult?
            if let resolved = await lookupTrackAcrossLoggedInStorefronts(
                trackId: trackId,
                preferred: region,
                storefronts: regions,
                family: family
            ) {
                result = resolved.hit
            } else {
                result = await Self.lookupAcrossRegions(
                    trackId: trackId,
                    accountRegion: region,
                    deviceFamily: family
                )
            }
            if result == nil {
                let enriched = await Self.resolveDelistedApp(Self.placeholderResult(trackId: trackId))
                if !enriched.trackName.isEmpty { result = enriched }
            }
            await MainActor.run {
                if let result {
                    AppDirectory.shared.record(apps: [result])
                    reloadDelistedHistory()
                    searchResult.insert(result, at: 0)
                } else {
                    purchaseAlertText = "api_err_app_not_found".localized
                    showPurchaseAlert = true
                }
                showDirectSheet = false
                directInput = ""
                delistedLiveResults = []
            }
        }
    }

    private func quickOwnershipCheck(_ app: iTunesSearchResult, account: Account) async -> Bool {
        let family = await MainActor.run { self.searchType }
        let result = try? await withTimeout(seconds: 30, operation: { @Sendable in
            await PurchaseManager.shared.checkAppOwnership(
                appIdentifier: String(app.trackId),
                account: account,
                countryCode: account.countryCode,
                deviceFamily: family
            )
        })
        guard let result, case .success(let owned) = result else { return false }
        return owned
    }
}

/// In-sheet download graph that replaces Versions Available while a store download runs.
private struct DecryptDetailInlineDownload: View {
    @ObservedObject var request: DownloadRequest
    let accent: Color

    private var status: DownloadStatus { request.runtime.status }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(status == .completed ? "Download" : "Downloading")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.secondary)

            KLineDownloadProgressView(
                progress: request.runtime.progressValue,
                status: status,
                error: request.runtime.error,
                accentColor: accent,
                speed: request.runtime.speed.isEmpty ? nil : request.runtime.speed,
                completedBytes: request.runtime.completedBytes,
                totalBytes: request.runtime.totalBytes,
                remainingTime: request.runtime.remainingTime,
                samples: request.runtime.speedSamples
            )

            if status == .completed {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green)
                        Text("file_saved_to".localized)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Text(request.localFilePath ?? "unknown_path".localized)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.top, 4)
    }
}

/// Full-screen decrypt log for Search / Decrypt detail (skips the Import IPA inbox).
private struct SearchDecryptConsoleCover: View {
    @ObservedObject var job: DecryptJob
    let accent: Color
    let onCancel: () -> Void
    let onShare: (URL) -> Void
    let onClose: () -> Void
    let onSign: (URL) -> Void

    var body: some View {
        DecryptConsoleView(
            log: job.log,
            outcome: job.state.consoleOutcome,
            appName: job.displayName,
            bundleIdentifier: job.metadata.bundleIdentifier,
            message: job.message,
            decryptedURL: job.outputURL,
            accentColor: accent,
            onCancel: onCancel,
            onShare: {
                if let url = job.outputURL { onShare(url) }
            },
            onCollapse: onClose,
            onSign: {
                if let url = job.outputURL { onSign(url) }
            },
            iconPNG: job.metadata.iconPNG,
            fillsScreen: true
        )
    }
}

/// Footer: Download · AirShare credit · Decrypt (Decrypt only active after download finishes).
/// When `preferCTL` is on, both actions route to AppStoreCTL instead of CDN/FairPlay.
private struct DecryptDetailFooterBar: View {
    @ObservedObject var request: DownloadRequest
    let accent: Color
    let canStartDownload: Bool
    var preferCTL: Bool = false
    let onDownload: () -> Void
    let onDecrypt: () -> Void

    private var busy: Bool {
        switch request.runtime.status {
        case .waiting, .downloading: return true
        default: return false
        }
    }

    private var completed: Bool {
        request.runtime.status == .completed && request.localFilePath != nil
    }

    private var isMacPackage: Bool {
        request.package.deviceFamily == .mac
            || (request.localFilePath?.lowercased().hasSuffix(".pkg") == true)
    }

    /// Mac unwraps during download; other families use FairPlay (or CTL for phone/pad).
    private var decryptLabel: String {
        if preferCTL { return "appstorectl_action".localized }
        if isMacPackage, completed { return "Unwrapped" }
        return "Decrypt"
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onDownload) {
                VStack(spacing: 4) {
                    Image(systemName: preferCTL
                          ? "lock.open.fill"
                          : (busy ? "arrow.down.circle.fill" : "arrow.down.circle"))
                        .font(.system(size: 26))
                        .frame(width: 28, height: 28)
                    Text(preferCTL
                         ? "appstorectl_action".localized
                         : (busy ? "Downloading" : "Download"))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle(accent.opacity((!preferCTL && busy) ? 0.45 : 1))
                .frame(width: 100)
            }
            .disabled(preferCTL ? busy : (!canStartDownload || busy || completed))
            .buttonStyle(.plain)

            UnLCreditFooter(accent: accent)
                .frame(maxWidth: .infinity)

            Button(action: onDecrypt) {
                VStack(spacing: 4) {
                    Image(systemName: isMacPackage && completed ? "checkmark.seal.fill" : "lock.open.fill")
                        .font(.system(size: 26))
                        .frame(width: 28, height: 28)
                    Text(decryptLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle((preferCTL || completed) ? accent : .secondary)
                .frame(width: 100)
            }
            .disabled(preferCTL ? busy : !completed)
            .buttonStyle(.plain)
            .accessibilityLabel(decryptLabel)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Color.black)
        .overlay(Rectangle().fill(FlatChrome.hairline).frame(height: 1), alignment: .top)
    }
}

/// Full-screen console for jailbreak AppStoreCTL install → decrypted IPA.
private struct AppStoreCtlConsoleCover: View {
    @ObservedObject var session: AppStoreCtlSession
    let accent: Color
    let onShare: (URL) -> Void
    let onClose: () -> Void
    let onSign: (URL) -> Void

    var body: some View {
        DecryptConsoleView(
            log: session.log,
            outcome: session.outcome,
            appName: session.title,
            bundleIdentifier: session.bundleID,
            message: session.message,
            decryptedURL: session.outputURL,
            accentColor: accent,
            onCancel: { session.cancel() },
            onShare: {
                if let url = session.outputURL { onShare(url) }
            },
            onCollapse: onClose,
            onSign: {
                if let url = session.outputURL { onSign(url) }
            },
            fillsScreen: true,
            terminalCommand: session.terminalCommand
        )
    }
}
