import SwiftUI
import UIKit
import Foundation

struct SettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appStore: AppStore
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    @ObservedObject private var updateChecker = UpdateChecker.shared
    @ObservedObject private var installFingerprint = InstallFingerprintStore.shared

    private var floatingTop: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }

    private var scrollBottomPadding: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 28
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                FlatChrome.canvas.ignoresSafeArea()

                // GENERAL and below moved to top-bar palette / Apple ID dropdown.
                VStack(spacing: 12) {
                    Spacer(minLength: 20)
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(themeManager.accentColor)
                    Text("settings_use_topbar_title".localized)
                        .font(.system(size: 17, weight: .semibold))
                        .multilineTextAlignment(.center)
                    Text("settings_use_topbar_body".localized)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Text("UNlicense \(UpdateChecker.shared.currentVersion)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 6)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, scrollBottomPadding)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if floatingTop {
                        Color.clear.frame(height: 108)
                    }
                }

                if floatingTop {
                    ChromeTopBar(
                        title: "tab_settings".localized,
                        leadingSystemImage: "paintpalette.fill",
                        leadingAction: {
                            UISelectionFeedbackGenerator().selectionChanged()
                            AccountChromeController.shared.panelShown = false
                            ThemePaletteController.shared.panelShown.toggle()
                        },
                        showsAccountRow: true,
                        centersTitleInZStack: true,
                        trailing: { EmptyView() },
                        accountAccessory: {
                            SettingsAccountChip()
                                .environmentObject(themeManager)
                                .environmentObject(appStore)
                        }
                    )
                    .environmentObject(themeManager)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(floatingTop ? "" : "tab_settings".localized)
            .navigationBarTitleDisplayMode(floatingTop ? .inline : .large)
            .toolbar(floatingTop ? .hidden : .automatic, for: .navigationBar)
            .toolbarBackground(floatingTop ? .hidden : .visible, for: .navigationBar)
            .onAppear {
                Task {
                    await updateChecker.check()
                    await installFingerprint.refreshPrivilegeFromServer()
                }
            }
        }
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
            .environmentObject(ThemeManager.shared)
            .environmentObject(AppStore.this)
            .environmentObject(TabBarStyleManager.shared)
    }
}
