import SwiftUI
import UIKit

enum TabEnum: String, CaseIterable, Hashable {
    case browse
    case downloads
    case sign
    case settings
    /// App Store Search — reachable from Browse / deep links; not a tab-bar root.
    case search
    /// FairPlay decrypt inbox — center tab (AirShare layout).
    case decrypt

    var title: String {
        switch self {
        case .browse:    return "tab_browse".localized
        case .settings:  return "tab_settings".localized
        case .downloads: return "tab_library".localized
        case .decrypt:   return "tab_decrypt".localized
        case .sign:      return "tab_signed".localized
        case .search:    return "tab_search".localized
        }
    }

    /// Built-in SF Symbol before Content Look overrides.
    var defaultIcon: String {
        switch self {
        case .browse:    return "circle.grid.3x3.fill"
        case .downloads: return "square.grid.2x2.fill"
        case .search:    return "magnifyingglass"
        case .sign:      return "signature"
        case .settings:  return "gearshape.fill"
        case .decrypt:   return "lock.fill"
        }
    }

    /// Content Look icon map (curated SF Symbols only — never custom text).
    @MainActor
    var icon: String {
        ContentLookStore.shared.look.icons.symbol(for: self)
    }

    /// Browse · Library · Decrypt · Signed · Settings (AirShare tab order)
    static var barTabs: [TabEnum] { [.browse, .downloads, .decrypt, .sign, .settings] }

    @ViewBuilder
    static func view(for tab: TabEnum, themeManager: ThemeManager, tabBarStyleManager: TabBarStyleManager) -> some View {
        switch tab {
        case .browse:
            BrowseView()
                .environmentObject(themeManager)
                .environmentObject(tabBarStyleManager)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .settings:
            SettingsView()
                .environmentObject(themeManager)
                .environmentObject(tabBarStyleManager)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .downloads:
            NavigationStack {
                DownloadView()
                    .environmentObject(themeManager)
                    .environmentObject(tabBarStyleManager)
                    .toolbarBackground(.hidden, for: .navigationBar)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .decrypt:
            // App Store search + history (IPA import lives behind the lock in SearchView).
            SearchView()
                .environmentObject(themeManager)
                .environmentObject(tabBarStyleManager)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .sign:
            NavigationStack {
                SignedHomeView()
                    .environmentObject(themeManager)
                    .environmentObject(tabBarStyleManager)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .search:
            // App Store search — separate from DELvEK repo Browse.
            SearchView()
                .environmentObject(themeManager)
                .environmentObject(tabBarStyleManager)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct TabbarView: View {
    @State private var selectedTab: TabEnum = {
        if let raw = UserDefaults.standard.string(forKey: "initialTab"),
           let tab = TabEnum(rawValue: raw) {
            // Search was removed from the bar; land on Decrypt instead.
            let resolved = (tab == .search) ? TabEnum.decrypt : tab
            if TabEnum.barTabs.contains(resolved) {
                return resolved
            }
        }
        // Fresh installs (post-onboarding) land on Browse.
        return .browse
    }()
    @ObservedObject private var tabOrder = TabOrderStore.shared
    @ObservedObject private var router = TabRouter.shared
    @ObservedObject private var signingHandoff = SigningHandoff.shared
    @ObservedObject private var themePalette = ThemePaletteController.shared
    @ObservedObject private var accountChrome = AccountChromeController.shared
    @ObservedObject private var barGiphy = ChromeBarGiphyStore.shared
    @EnvironmentObject var themeManager: ThemeManager
    @EnvironmentObject var tabBarStyleManager: TabBarStyleManager

    private static let floatingTabMinWidth: CGFloat = 44

    // Split body so the type checker can finish (CI: "unable to type-check in reasonable time").
    var body: some View {
        withLifecycle(rootChrome)
    }

    private var rootChrome: some View {
        rootContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tint(themeManager.accentColor)
            .background { ContentCanvasBackground().environmentObject(themeManager) }
            .preferredColorScheme(.dark)
            .background { TouchProbe().frame(width: 0, height: 0) }
            .overlay { chromeDropdownLayer }
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: themePalette.panelShown)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: accountChrome.panelShown)
            .onAppear {
                themePalette.startCycleIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: .ipaloreOpenInstallMethod)) { _ in
                selectedTab = .settings
                accountChrome.presentInstallMethod = true
            }
            .sheet(isPresented: $accountChrome.presentInstallLog) {
                NavigationStack {
                    InstallLogView()
                        .environmentObject(themeManager)
                        .toolbarBackground(.hidden, for: .navigationBar)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("done".localized) { accountChrome.presentInstallLog = false }
                            }
                        }
                }
                .preferredColorScheme(.dark)
                .onAppear { ActivityLogStore.shared.markAllSeen() }
            }
            .sheet(isPresented: $accountChrome.presentMail) {
                NavigationStack {
                    SettingsMailView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("done".localized) { accountChrome.presentMail = false }
                            }
                        }
                }
                .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $accountChrome.presentAppearance) {
                NavigationStack {
                    AppearanceView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("done".localized) { accountChrome.presentAppearance = false }
                            }
                        }
                }
                .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $accountChrome.presentCertificates) {
                NavigationStack {
                    SettingsCertificatesView()
                        .environmentObject(themeManager)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("done".localized) { accountChrome.presentCertificates = false }
                            }
                        }
                }
                .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $accountChrome.presentInstallMethod) {
                NavigationStack {
                    InstallMethodSettingsView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("done".localized) { accountChrome.presentInstallMethod = false }
                            }
                        }
                }
                .preferredColorScheme(.dark)
            }
    }

    @ViewBuilder
    private var chromeDropdownLayer: some View {
        if themePalette.panelShown || accountChrome.panelShown {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.35).ignoresSafeArea()
                        .onTapGesture {
                            themePalette.panelShown = false
                            accountChrome.closeIfAllowed()
                        }
                    if themePalette.panelShown {
                        // ThemePanel owns Look chrome (radius / border / shadow / GIF).
                        ThemePanel()
                            .padding(.leading, 12)
                            .padding(.top, g.safeAreaInsets.top + 54)
                            .transition(.scale(scale: 0.94, anchor: .topLeading).combined(with: .opacity))
                    }
                    if accountChrome.panelShown {
                        // AccountDropdownPanel owns Look chrome — avoid a second clip/stroke.
                        // fixedSize keeps the panel hugging content (no empty purple gap).
                        HStack {
                            Spacer(minLength: 0)
                            AccountDropdownPanel()
                                .environmentObject(themeManager)
                                .environmentObject(AppStore.this)
                                .fixedSize(horizontal: true, vertical: true)
                        }
                        .padding(.trailing, 12)
                        .padding(.top, g.safeAreaInsets.top + 100)
                        .transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        // Both Default (docked) and Floating Card use the custom chrome shell.
        assassinStyleRoot
    }

    private func withLifecycle<Content: View>(_ content: Content) -> some View {
        content
            .onAppear {
                AnalyticsManager.shared.trackScreen(selectedTab.rawValue)
                updateTabBarAppearance()
            }
            .onReceive(router.$requested) { requested in
                if let requested {
                    selectedTab = requested
                    router.requested = nil
                }
            }
            .onChangeCompat(of: selectedTab) { newValue in
                AnalyticsManager.shared.trackScreen(newValue.rawValue)
                UserDefaults.standard.set(newValue.rawValue, forKey: "initialTab")
            }
            .onChangeCompat(of: router.requested) { newValue in
                if let newValue {
                    selectedTab = newValue
                    router.requested = nil
                }
            }
            .onChangeCompat(of: themeManager.accentColor) { _ in
                updateTabBarAppearance()
            }
            .onChangeCompat(of: tabBarStyleManager.currentStyle) { _ in
                updateTabBarAppearance()
            }
            .fullScreenCover(isPresented: $signingHandoff.presentSheet) {
                // Full SignView options (identity, entitlements, injections, devices…)
                // in an AirShare-style sheet chrome.
                NavigationStack {
                    SignView(
                        presentedAsSheet: true,
                        onSheetDismiss: { signingHandoff.clearSheet() }
                    )
                    .environmentObject(themeManager)
                    .environmentObject(tabBarStyleManager)
                }
                .preferredColorScheme(.dark)
            }
    }

    private var assassinStyleRoot: some View {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        // Always clear the home indicator — bottomOffset sits above that floor.
        let homeLift = max(ScreenSafeArea.bottom, 10)
        let bottomLift = max(0, config.bottomOffset) + homeLift
        let reserved = tabHeight + bottomLift + 8
        return ZStack(alignment: .bottom) {
            ContentCanvasBackground()
                .environmentObject(themeManager)

            // Theme wallpaper under translucent page canvases.
            if themePalette.background != .none {
                ThemeBackgroundLayer()
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
            }

            // Keep every tab page alive so style switches don't remount
            // NavigationStacks (and dismiss Settings → Tab Bar).
            ZStack {
                ForEach(tabOrder.order, id: \.self) { tab in
                    tabPage(for: tab)
                        .opacity(selectedTab == tab ? 1 : 0)
                        .allowsHitTesting(selectedTab == tab)
                        .accessibilityHidden(selectedTab != tab)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: reserved)
            }

            // Sparse Particles/Grid also sit above pages so dynamic backgrounds
            // stay visible over solid content canvases. Keep under the floating pill.
            if themePalette.background != .none {
                ThemeBackgroundLayer()
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
                    .zIndex(10)
            }

            floatingTabBarContent
                .padding(.bottom, bottomLift)
                .zIndex(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    @ViewBuilder
    private func tabPage(for tab: TabEnum) -> some View {
        TabEnum.view(for: tab, themeManager: themeManager, tabBarStyleManager: tabBarStyleManager)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var standardTabView: some View {
        if #available(iOS 18.0, *) {
            modernStandardTabView
        } else {
            legacyStandardTabView
        }
    }

    @available(iOS 18.0, *)
    private var modernStandardTabView: some View {
        TabView(selection: $selectedTab) {
            ForEach(tabOrder.order, id: \.self) { tab in
                Tab(value: tab) {
                    tabContent(for: tab)
                } label: {
                    Label(tab.title, systemImage: tab.icon)
                }
            }
        }
    }

    @ViewBuilder
    private var legacyStandardTabView: some View {
        TabView(selection: $selectedTab) {
            ForEach(tabOrder.order, id: \.self) { tab in
                tabContent(for: tab)
                    .tabItem {
                        Label {
                            Text(tab.title)
                        } icon: {
                            Image(systemName: tab.icon)
                        }
                    }
                    .tag(tab)
            }
        }
    }

    @ViewBuilder
    private func tabContent(for tab: TabEnum) -> some SwiftUI.View {
        TabEnum.view(for: tab, themeManager: themeManager, tabBarStyleManager: tabBarStyleManager)
            .toolbar(.visible, for: .tabBar)
            .toolbarBackground(.hidden, for: .tabBar)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var floatingTabBarContent: some View {
        let config = tabBarStyleManager.activeConfig
        let appearance = config.appearance
        let tabHeight = max(config.height, 60)
        let corner = min(config.cornerRadius, tabHeight / 2)

        let tabs = HStack(spacing: 0) {
            ForEach(tabOrder.order, id: \.self) { tab in
                tabButton(for: tab, height: tabHeight)
                    .frame(minWidth: Self.floatingTabMinWidth, maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .padding(.bottom, 2)
        .frame(height: tabHeight)
        .frame(maxWidth: .infinity)

        // Floating pill only — customizable glass / tint / GIF / corner.
        return tabs
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .floatingGlassChrome(
                cornerRadius: corner,
                appearance: appearance,
                capsule: false,
                gifMedia: barGiphy.bottom
            )
            .padding(.horizontal, max(config.horizontalPadding, FloatingTabBarConfig.minHorizontalPadding))
    }

    private func tabButton(for tab: TabEnum, height: CGFloat) -> some View {
        let active = selectedTab == tab
        let activeColor = themeManager.accentColor
        let inactiveColor = Color.white.opacity(0.55)
        let look = ContentLookStore.shared.look
        let iconOnly = look.layout.iconOnlyTabBar
        return Button(action: {
            withAnimation(.snappy(duration: 0.25)) {
                selectedTab = tab
            }
            UISelectionFeedbackGenerator().selectionChanged()
        }) {
            VStack(spacing: iconOnly ? 0 : 3) {
                if tab == .decrypt {
                    // FairDump brand mark on the decrypt dock.
                    Image("AppLogo")
                        .resizable()
                        .scaledToFill()
                        .frame(width: iconOnly ? 22 : 20, height: iconOnly ? 22 : 20)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .opacity(active ? 1 : 0.72)
                } else {
                    Image(systemName: tab.icon)
                        .font(look.bodyFont(size: iconOnly ? 20 : 18, weight: active ? .semibold : .regular))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(active ? activeColor : inactiveColor)
                }

                if !iconOnly {
                    Text(tab.title)
                        .font(look.bodyFont(size: 10, weight: .semibold))
                        .foregroundStyle(active ? activeColor : inactiveColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.clear)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(tab.title)
    }

    private func updateTabBarAppearance() {
        // Custom chrome always owns the dock — keep UIKit tab bars hidden.
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowImage = UIImage()
        appearance.backgroundImage = UIImage()
        UITabBar.appearance().isHidden = true
        UITabBar.appearance().standardAppearance = appearance
        if #available(iOS 15.0, *) {
            UITabBar.appearance().scrollEdgeAppearance = appearance
        }
        DispatchQueue.main.async {
            for bar in Self.liveTabBars() {
                bar.standardAppearance = appearance
                bar.scrollEdgeAppearance = appearance
                bar.isHidden = true
                bar.setNeedsLayout()
            }
        }
    }

    private static func liveTabBars() -> [UITabBar] {
        var bars: [UITabBar] = []
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if let bar = findTabBar(in: window.rootViewController), !bars.contains(where: { $0 === bar }) {
                    bars.append(bar)
                }
            }
        }
        return bars
    }

    private static func findTabBar(in controller: UIViewController?) -> UITabBar? {
        guard let controller else { return nil }
        if let tab = controller as? UITabBarController { return tab.tabBar }
        for child in controller.children {
            if let found = findTabBar(in: child) { return found }
        }
        return findTabBar(in: controller.presentedViewController)
    }
}
