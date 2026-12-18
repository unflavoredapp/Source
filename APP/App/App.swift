import SwiftUI
import UIKit
import UserNotifications
import uNSwift

@main
struct App: SwiftUI.App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var themeManager = ThemeManager.shared
    @StateObject private var tabBarStyleManager = TabBarStyleManager.shared
    @StateObject private var languageManager = LanguageManager.shared
    @State private var languageToggle = false
    @State private var isAppInitialized = false
    @State private var showOnboarding = !OnboardingView.isCompleted
    @StateObject private var popupStore = InAppPopupStore.shared

    init() {
        CrashLogger.install()
        SoundEffects.prepare()
        // Must register before launch finishes — pairing keeps running via a
        // continued-processing task (same requirement as TetherLess / Random).
        DevicePairingService.registerBackgroundTask()
        #if DEBUG
        Self.runP12SelfTestIfNeeded()
        #endif
    }

    #if DEBUG
    private static func runP12SelfTestIfNeeded() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let probe = docs.appendingPathComponent("debug-cert.p12")
        guard let data = try? Data(contentsOf: probe) else { return }
        let result = uN.certificateDERWithError(p12Data: data, password: "1")
        CertImportLog.add("SELFTEST \(data.count) bytes -> " +
                          (result.data == nil ? "nil (\(result.error))" : "\(result.data!.count) bytes"))
    }
    #endif

    var body: some SwiftUI.Scene {
        WindowGroup {
            Group {
                if !isAppInitialized {
                    LaunchScreenView()
                        .environmentObject(themeManager)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if showOnboarding {
                    OnboardingView {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            showOnboarding = false
                        }
                    }
                    .environmentObject(themeManager)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TabbarView()
                        .environmentObject(themeManager)
                        .environmentObject(tabBarStyleManager)
                        .environmentObject(AppStore.this)
                        .environmentObject(languageManager)
                        .id(languageToggle)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("AppLanguageChanged"))) { _ in
                            languageToggle.toggle()
                        }
                        .appPresentationHost()
                        .sheet(item: $popupStore.pending) { popup in
                            InAppPopupSheet(popup: popup) { id in
                                handlePopupDismiss(id)
                            }
                            .environmentObject(themeManager)
                        }
                        .onAppear {
                            presentLaunchPopupsIfNeeded()
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .preferredColorScheme(colorScheme)
            .onOpenURL { url in
                // Files / Share → Open in AirShare (IPA/PKG/ZIP → Library)
                if IncomingIPAImporter.handleOpenURL(url) { return }
                IslandDeepLink.handle(url)
                AppDeepLink.handle(url)
            }
            .onAppear {
                performDelayedInitialization()
            }
        }
    }

    private func presentLaunchPopupsIfNeeded() {
        guard !showOnboarding else { return }
        // Slight delay so the tab chrome settles before the sheet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            Task { await popupStore.prepareLaunchPopups() }
        }
    }

    private func handlePopupDismiss(_ id: String) {
        if id.hasPrefix("local-changelog-") {
            WhatsNewStore.markSeen()
        }
        popupStore.markSeen(id)
    }

    private var colorScheme: ColorScheme? {
        switch themeManager.selectedTheme {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    private func performDelayedInitialization() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            isAppInitialized = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            Task { @MainActor in
                AppPrewarmer.warm()
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            Task { @MainActor in
                await SourceStore.shared.warmUpAtLaunch()
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            Task { @MainActor in
                _ = UnifiedDownloadManager.shared
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            Task { @MainActor in
                // Mint AS License once per sideload, then register the code with the API immediately
                // (before Apple ID login). Login later binds the email to this same license.
                _ = InstallFingerprintStore.shared
                _ = await InstallFingerprintStore.shared.registerWithServerIfNeeded()
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            Task { @MainActor in
                await UpdateChecker.shared.autoCheckIfNeeded()
                // Privilege / premium certs only — Apple ID sync waits for explicit login.
                await InstallFingerprintStore.shared.syncWithServer(appleIDEmail: nil)
                MDIDHistoryService.shared.syncIfNeeded()
                await CertRefresher.shared.refreshIfNeeded()
                await AirMailStore.shared.requestNotificationPermission()
                await AirMailStore.shared.sync(force: true)
                // Website decrypt queue — delay past first-frame / VPN settle.
                // Immediate arm + a queued job can hit FairPlay mremap on cold
                // launch; that path has caused device restarts on some builds.
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                RemoteDecryptWorker.shared.start()
                await DeviceActionService.shared.pollPending()
            }
        }

    }
}

struct LaunchScreenView: View {
    @EnvironmentObject var themeManager: ThemeManager

    var body: some View {
        ZStack {
            ContentCanvasBackground()
                .environmentObject(themeManager)

            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 100, height: 100)
                .cornerRadius(24)
        }
    }
}

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    var backgroundSessionCompletionHandler: (() -> Void)?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        AppCache.configure()
        UNUserNotificationCenter.current().delegate = self
        DispatchQueue.global(qos: .utility).async {
            Task { @MainActor in
                AnalyticsManager.shared.addProvider(ConsoleAnalyticsProvider())
            }
        }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {

        self.backgroundSessionCompletionHandler = completionHandler

        let _ = AppStoreDownloadManager.shared
    }

    // Show AirMail alerts while the app is foregrounded.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.content.userInfo["airMailId"] as? String
        await AirMailStore.shared.sync(force: true)
        if let id,
           let message = AirMailStore.shared.messages.first(where: { $0.id == id }) {
            await AirMailStore.shared.markRead(message)
        }
    }
}

struct App_Previews: SwiftUI.PreviewProvider {
    static var previews: some SwiftUI.View {
        let themeManager = ThemeManager.shared
        TabbarView()
            .environmentObject(themeManager)
            .environmentObject(AppStore.this)
    }
}
