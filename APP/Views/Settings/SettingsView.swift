import SwiftUI
import UIKit
import Foundation

struct SettingsView: View {
    @State private var currentIcon = AppIconManager.shared.currentAlternateIconName
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appStore: AppStore
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    @ObservedObject private var updateChecker = UpdateChecker.shared
    @ObservedObject private var installFingerprint = InstallFingerprintStore.shared
    @State private var showAccountSheet = false
    @State private var showUpdateSheet = false
    @State private var showAppearance = false
    @State private var showUnLLog = false
    @State private var showingIconSuccess = false
    @State private var showingIconError = false
    @State private var iconErrorMessage = ""

    private var floatingTop: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }

    var body: some View {
        NavigationStack {
            ZStack {
                FlatChrome.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    if floatingTop {
                        // AirShare Settings header: palette · Settings · brand · SIGN IN chip
                        ChromeTopBar(
                            title: "tab_settings".localized,
                            leadingSystemImage: "paintpalette.fill",
                            leadingAction: {
                                UISelectionFeedbackGenerator().selectionChanged()
                                ThemePaletteController.shared.panelShown.toggle()
                            },
                            showsAccountRow: true,
                            trailing: {
                                Text("UNLICENSE \(UpdateChecker.shared.currentVersion)")
                                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            },
                            accountAccessory: {
                                SettingsAccountChip {
                                    showUnLLog = true
                                }
                                .environmentObject(themeManager)
                            }
                        )
                        .environmentObject(themeManager)
                    }

                    ScrollView {
                        VStack(spacing: 22) {
                            accountHeaderSection

                            settingsSection(header: "settings_section_general".localized, trailing: floatingTop ? nil : "UNlicense \(UpdateChecker.shared.currentVersion)") {
                                settingsLink(
                                    title: "settings_appearance_color".localized,
                                    subtitle: "settings_appearance_hint".localized,
                                    systemImage: "paintbrush.fill",
                                    destination: AppearanceView()
                                        .environmentObject(themeManager)
                                )
                                divider
                                settingsLink(
                                    title: "language".localized,
                                    subtitle: LanguageManager.shared.currentLanguage.nativeName,
                                    systemImage: "globe",
                                    destination: LanguageSettingsView()
                                        .environmentObject(themeManager)
                                )
                                divider
                                settingsLink(
                                    title: "settings_tab_bar".localized,
                                    subtitle: "settings_tab_bar_hint".localized,
                                    systemImage: "rectangle.bottomthird.inset.filled",
                                    destination: SettingsTabBarView()
                                        .environmentObject(themeManager)
                                        .environmentObject(tabBarStyleManager)
                                )
                                divider
                                settingsLink(
                                    title: "settings_sound".localized,
                                    subtitle: "settings_sound_hint".localized,
                                    systemImage: "speaker.wave.2.fill",
                                    destination: SettingsSoundView()
                                        .environmentObject(themeManager)
                                )
                                divider
                                settingsLink(
                                    title: "settings_island".localized,
                                    subtitle: "settings_island_hint".localized,
                                    systemImage: "dot.radiowaves.left.and.right",
                                    destination: SettingsIslandView()
                                        .environmentObject(themeManager)
                                )
                                divider
                                settingsLink(
                                    title: "settings_app_icon".localized,
                                    subtitle: "settings_app_icon_hint".localized,
                                    systemImage: "app.fill",
                                    destination: AppIconView(currentIcon: $currentIcon)
                                        .environmentObject(themeManager)
                                )
                            }

                            settingsSection(header: "settings_section_install".localized) {
                                installMethodRow
                                divider
                                telegramWorkerRow
                                divider
                                updateRow
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                    }
                    .background(Color.clear)

                    // Floating center footer — UnL only, no row chrome / chevron.
                    unlFloatingFooter
                        .padding(.bottom, tabBarStyleManager.currentStyle.usesFloatingTabBar ? 8 : 12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(floatingTop ? "" : "tab_settings".localized)
            .navigationBarTitleDisplayMode(floatingTop ? .inline : .large)
            .toolbar(floatingTop ? .hidden : .automatic, for: .navigationBar)
            .toolbarBackground(floatingTop ? .hidden : .visible, for: .navigationBar)
            .onAppear {
                currentIcon = AppIconManager.shared.currentAlternateIconName
                Task {
                    await updateChecker.check()
                    await installFingerprint.refreshPrivilegeFromServer()
                }
            }
            .navigationDestination(isPresented: $showAppearance) {
                AppearanceView()
                    .environmentObject(themeManager)
            }
            .navigationDestination(isPresented: $showUnLLog) {
                InstallLogView()
                    .environmentObject(themeManager)
            }
            .fullScreenCover(isPresented: $showAccountSheet) {
                AccountSheetView()
                    .environmentObject(appStore)
                    .environmentObject(themeManager)
            }
            .sheet(isPresented: $showUpdateSheet) {
                UpdateSheet(checker: updateChecker)
                    .environmentObject(themeManager)
            }
            .alert("icon_set_success".localized, isPresented: $showingIconSuccess) {
                Button("ok".localized, role: .cancel) { }
            }
            .alert("icon_set_failed".localized, isPresented: $showingIconError) {
                Button("ok".localized, role: .cancel) { }
            } message: {
                Text(iconErrorMessage)
            }
        }
    }

    private var divider: some View {
        Divider().padding(.leading, 60)
    }

    private func settingsSection<Content: View>(
        header: String,
        trailing: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(header.uppercased())
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(FlatChrome.row)
            )
        }
    }

    private func settingsGlyph(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 30, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(FlatChrome.elevated)
            )
    }

    private func settingsLink<Destination: View>(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        destination: Destination
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(alignment: .center, spacing: 12) {
                settingsGlyph(systemImage)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.primary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.55))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle(), sound: .tick)
    }

    private var accountHeaderSection: some View {
        Button(action: {
            showAccountSheet = true
        }) {
            if let account = appStore.selectedAccount {
                HStack(spacing: 16) {
                    ZStack {
                        AccountAvatarButton(size: 64)

                        Circle()
                            .stroke(themeManager.accentColor.opacity(0.3), lineWidth: 2)
                            .frame(width: 72, height: 72)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(account.fullName.isEmpty ? account.email : account.fullName)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)

                        if !account.fullName.isEmpty {
                            Text(account.email)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            Text(flag(country: account.countryCode))
                                .font(.caption)
                            Text(countryName(account.countryCode))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.top, 2)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.secondary.opacity(0.6))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            } else {
                HStack(spacing: 16) {
                    Text("👤")
                        .font(.system(size: 64))
                        .frame(width: 64, height: 64)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("sign_in_apple_id".localized)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.primary)

                        Text("sign_in_apple_id_desc".localized)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.secondary.opacity(0.6))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(ScaleButtonStyle())
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(FlatChrome.row)
        )
    }

    private func flag(country: String) -> String {
        let base: UInt32 = 127397
        var s = ""
        for v in country.uppercased().unicodeScalars {
            if let scalar = UnicodeScalar(base + v.value) {
                s.unicodeScalars.append(scalar)
            }
        }
        return s
    }

    private func countryName(_ code: String) -> String {
        LanguageManager.shared.locale.localizedString(forRegionCode: code) ?? code.uppercased()
    }

    /// Centered floating UnL footer — no card background, no chevron.
    private var unlFloatingFooter: some View {
        NavigationLink(
            destination: InstallLogView()
                .environmentObject(themeManager)
        ) {
            HStack(spacing: 8) {
                Text(installFingerprint.code)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if installFingerprint.privilege != .standard {
                    Text(installFingerprint.privilege.title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(installFingerprint.privilege.titleColor)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .contextMenu {
                Button {
                    installFingerprint.copyCode()
                } label: {
                    Label("unl_copy_code".localized, systemImage: "doc.on.doc")
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(installFingerprint.code)
    }

    private var installMethodRow: some View {
        NavigationLink(
            destination: InstallMethodSettingsView()
                .environmentObject(themeManager)
        ) {
            HStack(alignment: .center, spacing: 12) {
                settingsGlyph("iphone.and.arrow.forward")

                VStack(alignment: .leading, spacing: 2) {
                    Text("install_method_title".localized)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.primary)
                    Text(InstallMethod.current.subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.55))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }

    private var telegramWorkerRow: some View {
        NavigationLink(
            destination: TelegramWorkerSettingsView()
                .environmentObject(themeManager)
        ) {
            HStack(alignment: .center, spacing: 12) {
                settingsGlyph("paperplane.fill")

                VStack(alignment: .leading, spacing: 2) {
                    Text("telegram_worker_title".localized)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.primary)
                    Text(
                        TelegramWorkerConfig.isEnabled
                            ? "telegram_worker_running".localized
                            : "telegram_worker_stopped".localized
                    )
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.55))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }

    private var updateRow: some View {
        Button {
            switch updateChecker.state {
            case .available:
                showUpdateSheet = true
            default:
                Task {
                    await updateChecker.check()
                    if case .available = updateChecker.state {
                        showUpdateSheet = true
                    }
                }
            }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                settingsGlyph("arrow.triangle.2.circlepath")

                VStack(alignment: .leading, spacing: 2) {
                    Text("check_updates".localized)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.primary)
                    Text(updateSubtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                Spacer(minLength: 8)

                updateStatusView
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain, sound: .tap)
        .disabled(updateChecker.state == .checking)
    }

    private var updateSubtitle: String {
        switch updateChecker.state {
        case .failed(let message):
            return message
        case .available(let version, _):
            return "unlicense.cc/updates · v\(version)"
        case .upToDate(let version):
            return "unlicense.cc/updates · v\(version)"
        default:
            return "unlicense.cc/updates"
        }
    }

    @ViewBuilder
    private var updateStatusView: some View {
        switch updateChecker.state {
        case .idle:
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
        case .checking:
            ProgressView()
                .scaleEffect(0.75)
        case .upToDate:
            Text("update_latest".localized)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        case .available(let version, _):
            HStack(spacing: 4) {
                Text("v\(version)")
                    .font(.system(size: 13, weight: .semibold))
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(themeManager.accentColor)
        case .failed:
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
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
