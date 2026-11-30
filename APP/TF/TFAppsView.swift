import SwiftUI
import WebKit
import Foundation

@MainActor
class WebCacheManager: ObservableObject, @unchecked Sendable {
    static let shared = WebCacheManager()

    private let cacheDirectory: URL
    private let cacheExpirationTime: TimeInterval = 30 * 60

    private init() {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        cacheDirectory = documentsPath.appendingPathComponent("WebCache")
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    private func cacheFilePath(for url: URL) -> URL {
        let fileName = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? "default"
        return cacheDirectory.appendingPathComponent("\(fileName).html")
    }

    private func timestampFilePath(for url: URL) -> URL {
        let fileName = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? "default"
        return cacheDirectory.appendingPathComponent("\(fileName).timestamp")
    }

    func isCacheValid(for url: URL) -> Bool {
        let timestampFile = timestampFilePath(for: url)
        guard let timestampData = try? Data(contentsOf: timestampFile),
              let timestamp = try? JSONDecoder().decode(Date.self, from: timestampData) else {
            return false
        }
        return Date().timeIntervalSince(timestamp) < cacheExpirationTime
    }

    func getCachedContent(for url: URL) -> String? {
        let cacheFile = cacheFilePath(for: url)
        guard isCacheValid(for: url),
              let content = try? String(contentsOf: cacheFile, encoding: .utf8) else {
            return nil
        }
        return content
    }

    func saveCachedContent(_ content: String, for url: URL) {
        let cacheFile = cacheFilePath(for: url)
        let timestampFile = timestampFilePath(for: url)
        do {
            try content.write(to: cacheFile, atomically: true, encoding: .utf8)
            let timestampData = try JSONEncoder().encode(Date())
            try timestampData.write(to: timestampFile)
        } catch {
            print("WebCacheManager save failed: \(error)")
        }
    }
}

func isAdUrl(_ urlString: String) -> Bool {
    let adDomains = [
        "googleads.g.doubleclick.net",
        "googlesyndication.com",
        "doubleclick.net",
        "amazon-adsystem.com",
        "facebook.com/tr",
        "connect.facebook.net/tr",
        "twitter.com/i/adsct",
        "ads-twitter.com",
        "baidu.com/afp",
        "cpro.baidu.com",
        "sogou.com/ads",
        "ads.sogou.com",
        "googletagmanager.com/gtag/js",
        "googletagservices.com",
        "google-analytics.com/analytics.js",
        "analytics.google.com",
        "adnxs.com",
        "adsrvr.org"
    ]
    return adDomains.contains { urlString.lowercased().contains($0.lowercased()) }
}

@MainActor
struct TFAppsView: View {
    @Binding var webView: WKWebView?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var adBlockCount = 0
    @State private var hasCachedContent = false
    private let url = URL(string: "https://departures.to/apps")!
    private let cacheManager = WebCacheManager.shared

    var body: some View {
        ZStack {
            if let errorMessage = errorMessage {
                VStack(spacing: 20) {
                    Spacer()
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.orange)
                    Text("加载失败")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text(errorMessage)
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("重试") {
                        self.errorMessage = nil
                        self.isLoading = true
                        self.webView?.reload()
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
            } else {
                WebViewRepresentable(
                    url: url,
                    isLoading: $isLoading,
                    errorMessage: $errorMessage,
                    webView: $webView,
                    adBlockCount: $adBlockCount,
                    hasCachedContent: $hasCachedContent
                )
                .ignoresSafeArea(.all, edges: .all)
                .overlay(
                    Group {
                        if isLoading && !hasCachedContent {
                            VStack {
                                ProgressView()
                                    .scaleEffect(1.5)
                                Text("正在加载...")
                                    .font(.headline)
                                    .padding(.top, 16)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(.systemBackground).opacity(0.9))
                        }
                    }
                )
            }
        }
        .onAppear {
            hasCachedContent = cacheManager.isCacheValid(for: url)
        }
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    @Binding var errorMessage: String?
    @Binding var webView: WKWebView?
    @Binding var adBlockCount: Int
    @Binding var hasCachedContent: Bool

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let adBlockScript = WKUserScript(
            source: Self.adBlockScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        configuration.userContentController.addUserScript(adBlockScript)
        configuration.userContentController.add(context.coordinator, name: "adBlocker")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = UIColor.systemBackground

        DispatchQueue.main.async {
            self.webView = webView
        }
        return webView
    }

    private static let adBlockScript = """
    (function() {
        const adSelectors = [
            '.ads', '.advertisement', '.ad-banner', '.ad-container', '.ad-wrapper',
            '.advertisement-container', '.banner-ad', '.popup-ad', '.modal-ad',
            '.sidebar-ad', '.header-ad', '.footer-ad', '.google-ads', '.google-ad',
            '.doubleclick', '.amazon-ads', '.facebook-ad', '.twitter-ad',
            '[data-ad]', '[data-advertisement]', '[data-banner]',
            '.fb-ad', '.twitter-ad', '.instagram-ad',
            '.video-ad', '.pre-roll-ad', '.mid-roll-ad', '.post-roll-ad'
        ];

        function isImportantElement(element) {
            const importantSelectors = [
                'nav', 'header', 'footer', 'main', 'section', 'article',
                '.navigation', '.header', '.footer', '.main', '.content',
                '.menu', '.sidebar', '.toolbar', '.button', '.link',
                'button', 'a', 'input', 'select', 'textarea'
            ];
            return importantSelectors.some(selector => element.matches && element.matches(selector));
        }

        function removeAds() {
            adSelectors.forEach(selector => {
                try {
                    const elements = document.querySelectorAll(selector);
                    elements.forEach(element => {
                        const text = element.textContent || '';
                        const adKeywords = [
                            'advertisement', 'sponsored', 'promotion',
                            'click here', 'download now', 'install now',
                            'banner ad', 'popup ad', 'modal ad'
                        ];
                        const lowerText = text.toLowerCase();
                        const hasAdText = adKeywords.some(keyword => lowerText.includes(keyword));
                        if (hasAdText && !isImportantElement(element)) {
                            element.style.display = 'none';
                            element.remove();
                            window.webkit.messageHandlers.adBlocker.postMessage({ type: 'ad_blocked' });
                        }
                    });
                } catch (e) {}
            });
        }

        setTimeout(() => {
            removeAds();
            const observer = new MutationObserver(() => setTimeout(removeAds, 100));
            observer.observe(document.body, { childList: true, subtree: true });
        }, 1000);
    })();
    """

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard webView.url == nil else { return }
        if let cachedContent = WebCacheManager.shared.getCachedContent(for: url) {
            DispatchQueue.main.async {
                self.hasCachedContent = true
            }
            webView.loadHTMLString(cachedContent, baseURL: url)
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 30
            webView.load(request)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let parent: WebViewRepresentable

        init(_ parent: WebViewRepresentable) {
            self.parent = parent
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "adBlocker" {
                DispatchQueue.main.async {
                    self.parent.adBlockCount += 1
                }
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = true
                self.parent.errorMessage = nil
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
            }
            webView.evaluateJavaScript("document.documentElement.outerHTML") { result, _ in
                if let htmlContent = result as? String {
                    WebCacheManager.shared.saveCachedContent(htmlContent, for: self.parent.url)
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.errorMessage = "网页加载失败: \(error.localizedDescription)"
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoading = false
                self.parent.errorMessage = "无法连接到服务器: \(error.localizedDescription)"
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if isAdUrl(navigationAction.request.url?.absoluteString ?? "") {
                DispatchQueue.main.async {
                    self.parent.adBlockCount += 1
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

@MainActor
struct TFAppsWebSheet: View {
    enum Source: String, CaseIterable, Identifiable {
        case telegram
        case myApps

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @StateObject private var manager = TestFlightDownloadManager.shared
    @StateObject private var feed = TelegramTestFlightFeed.shared
    @State private var source: Source = .telegram
    @State private var isSearching = false
    @State private var searchText = ""
    @State private var showAccounts = false
    @State private var showRegions = false
    @FocusState private var searchFocused: Bool

    private func title(for source: Source) -> String {
        switch source {
        case .telegram:
            return String(format: "testflight_tab_telegram".localized, feed.invites.count)
        case .myApps:
            return String(format: "testflight_tab_my_apps".localized, manager.apps.count)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $source) {
                    ForEach(Source.allCases) { item in
                        Text(title(for: item)).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .onChangeCompat(of: source) { _ in
                    searchText = ""
                    isSearching = false
                    searchFocused = false
                }

                TestFlightSessionChrome(
                    manager: manager,
                    showsAppCount: false,
                    onAccounts: { showAccounts = true },
                    onRegions: { showRegions = true },
                    trailing: AnyView(refreshButton)
                )
                .background(Color(.secondarySystemBackground))

                if isSearching {
                    toolbarSearchField
                }

                Group {
                    switch source {
                    case .telegram:
                        TelegramTestFlightFeedView(
                            externalQuery: $searchText,
                            showsInlineSearch: false,
                            showsSessionChrome: false,
                            showsChannelChrome: false
                        )
                    case .myApps:
                        TestFlightDownloadView(
                            showsCloseButton: false,
                            showsNavigationStack: false,
                            showsFloatingTFButton: false,
                            hidesInlineSearch: true,
                            hidesSessionChrome: true,
                            externalSearch: $searchText
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("TestFlight Apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        SoundEffects.play(.tap)
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isSearching.toggle()
                        }
                        if isSearching {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                searchFocused = true
                            }
                        } else {
                            searchText = ""
                            searchFocused = false
                        }
                    } label: {
                        Image(systemName: isSearching ? "xmark.circle.fill" : "magnifyingglass")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Button("done".localized) {
                        SoundEffects.play(.tap)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showAccounts) {
                TestFlightAccountsSheet(manager: manager)
                    .environmentObject(themeManager)
            }
            .sheet(isPresented: $showRegions) {
                TestFlightRegionSheet(manager: manager)
                    .environmentObject(themeManager)
            }
            .task {
                if feed.invites.isEmpty || feed.invites.contains(where: { !$0.hasResolvedName }) {
                    await feed.reload()
                }
                if manager.imported {
                    await manager.refreshCatalog()
                } else {
                    await manager.autoLoginFromSettingsIfNeeded()
                }
            }
        }
        .tint(themeManager.accentColor)
    }

    @ViewBuilder
    private var refreshButton: some View {
        Button {
            SoundEffects.play(.tap)
            Task {
                if source == .telegram {
                    await feed.reload()
                } else if manager.imported {
                    await manager.refreshCatalog()
                }
            }
        } label: {
            if (source == .telegram && feed.isLoading) || (source == .myApps && manager.isLoading) {
                ProgressView()
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(themeManager.accentColor)
    }

    private var toolbarSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(
                source == .telegram
                    ? "testflight_telegram_search_placeholder".localized
                    : "testflight_search_placeholder".localized,
                text: $searchText
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($searchFocused)
            .submitLabel(.search)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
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
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}
