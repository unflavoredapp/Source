import SwiftUI
import UIKit
import Foundation

struct SettingsView: View {
    @State private var currentIcon = AppIconManager.shared.currentAlternateIconName
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appStore: AppStore
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var contentLook = ContentLookStore.shared

    @ObservedObject private var updateChecker = UpdateChecker.shared
    @ObservedObject private var installFingerprint = InstallFingerprintStore.shared
    @State private var showUpdateSheet = false
    @State private var showAppearance = false
    @State private var showingIconSuccess = false
    @State private var showingIconError = false
    @State private var iconErrorMessage = ""

    private var floatingTop: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }

    /// Scroll clearance under the custom tab dock (floating pill clips without this).
    private var scrollBottomPadding: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 28
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ContentCanvasBackground()
                    .environmentObject(themeManager)

                ScrollView {
                    VStack(spacing: 22) {
                        settingsSection(
                            header: "settings_section_general".localized,
                            trailing: "AirShare \(UpdateChecker.shared.currentVersion)"
                        ) {
                            settingsLink(
                                title: "settings_appearance_color".localized,
                                subtitle: "settings_appearance_hint".localized,
                                systemImage: "paintbrush.fill",
                                destination: AppearanceView()
                                    .environmentObject(themeManager)
                                    .environmentObject(tabBarStyleManager)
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
                                title: "settings_sound".localized,
                                subtitle: "settings_sound_hint".localized,
                                systemImage: "speaker.wave.2.fill",
                                destination: SettingsSoundView()
                                    .environmentObject(themeManager)
                                    .environmentObject(tabBarStyleManager)
                            )
                            divider
                            settingsLink(
                                title: "settings_app_icon".localized,
                                subtitle: "settings_app_icon_hint".localized,
                                assetImage: "AppLogo",
                                destination: AppIconView(currentIcon: $currentIcon)
                                    .environmentObject(themeManager)
                            )
                            divider
                            settingsLink(
                                title: "settings_changelog".localized,
                                subtitle: "settings_changelog_hint".localized,
                                systemImage: "list.bullet.rectangle.portrait",
                                destination: SettingsChangelogView()
                                    .environmentObject(themeManager)
                                    .environmentObject(tabBarStyleManager)
                            )
                            divider
                            settingsLink(
                                title: "airguide_title".localized,
                                subtitle: "airguide_settings_hint".localized,
                                systemImage: "lightbulb.max.fill",
                                destination: SettingsAirGuideView()
                                    .environmentObject(themeManager)
                                    .environmentObject(tabBarStyleManager)
                            )
                        }

                        settingsSection(header: "settings_section_signing".localized) {
                            settingsLink(
                                title: "settings_signing_certificates".localized,
                                subtitle: "settings_signing_import_hint".localized,
                                assetImage: "CertSeal",
                                destination: SettingsCertificatesView()
                                    .environmentObject(themeManager)
                            )
                        }

                        settingsSection(header: "settings_section_install".localized) {
                            installMethodRow
                            divider
                            updateRow
                        }

                        if installFingerprint.privilege == .operatorRole {
                            settingsSection(header: "settings_section_administration".localized) {
                                settingsLink(
                                    title: "settings_unl_admin".localized,
                                    subtitle: "settings_unl_admin_row_hint".localized,
                                    systemImage: "shield.lefthalf.filled",
                                    destination: SettingsUnLAdminView()
                                        .environmentObject(themeManager)
                                        .environmentObject(tabBarStyleManager)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, scrollBottomPadding)
                }
                .background(Color.clear)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if floatingTop {
                        Color.clear.frame(height: 108)
                    }
                }

                if floatingTop {
                    ChromeTopBar(
                        title: "tab_settings".localized,
                        leadingSystemImage: FlatChrome.symbol(.theme),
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
                currentIcon = AppIconManager.shared.currentAlternateIconName
                Task {
                    await updateChecker.check()
                    await installFingerprint.syncWithServer(
                        appleIDEmail: appStore.selectedAccount?.email
                    )
                }
            }
            .navigationDestinationCompat(isPresented: $showAppearance) {
                AppearanceView()
                    .environmentObject(themeManager)
                    .environmentObject(tabBarStyleManager)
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
        let look = contentLook.look
        let accent = themeManager.accentColor
        return VStack(alignment: .leading, spacing: 8 * look.effectiveRowPaddingScale) {
            HStack {
                Text(header.uppercased())
                    .font(look.bodyFont(size: 12, weight: .semibold))
                    .foregroundStyle(look.metadataColor(accent: accent))
                    .tracking(0.6)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(look.bodyFont(size: 12, weight: .medium))
                        .foregroundStyle(look.metadataColor(accent: accent))
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: FlatChrome.cardCornerRadius, style: .continuous)
                    .fill(FlatChrome.row)
            )
        }
    }

    private func settingsGlyph(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(contentLook.look.bodyFont(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 30, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(FlatChrome.elevated)
            )
    }

    private func settingsAssetGlyph(_ name: String) -> some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .frame(width: 30, height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func settingsLink<Destination: View>(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        destination: Destination
    ) -> some View {
        settingsLinkBody(
            title: title,
            subtitle: subtitle,
            destination: destination
        ) {
            settingsGlyph(systemImage)
        }
    }

    private func settingsLink<Destination: View>(
        title: String,
        subtitle: String? = nil,
        assetImage: String,
        destination: Destination
    ) -> some View {
        settingsLinkBody(
            title: title,
            subtitle: subtitle,
            destination: destination
        ) {
            settingsAssetGlyph(assetImage)
        }
    }

    private func settingsLinkBody<Destination: View, Glyph: View>(
        title: String,
        subtitle: String?,
        destination: Destination,
        @ViewBuilder glyph: () -> Glyph
    ) -> some View {
        let look = contentLook.look
        let accent = themeManager.accentColor
        let showSubtitle = !look.layout.hideSecondaryCaptions
        return NavigationLink(destination: destination) {
            HStack(alignment: .center, spacing: 12) {
                glyph()

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(look.bodyFont(size: 16, weight: .medium))
                        .foregroundStyle(look.titleColor(accent: accent, fallback: .primary))
                    if showSubtitle, let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(look.bodyFont(size: 12))
                            .foregroundStyle(look.metadataColor(accent: accent))
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.55))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12 * look.effectiveRowPaddingScale)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle(), sound: .tick)
    }

    private var installMethodRow: some View {
        let look = contentLook.look
        let accent = themeManager.accentColor
        return NavigationLink(
            destination: InstallMethodSettingsView()
                .environmentObject(themeManager)
                .environmentObject(tabBarStyleManager)
        ) {
            HStack(alignment: .center, spacing: 12) {
                settingsGlyph("iphone.and.arrow.forward")

                VStack(alignment: .leading, spacing: 2) {
                    Text("install_method_title".localized)
                        .font(look.bodyFont(size: 16, weight: .medium))
                        .foregroundStyle(look.titleColor(accent: accent, fallback: .primary))
                    Text(InstallMethod.current.subtitle)
                        .font(look.bodyFont(size: 12))
                        .foregroundStyle(look.metadataColor(accent: accent))
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.55))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12 * look.effectiveRowPaddingScale)
        }
        .buttonStyle(.plain)
    }

    private var updateRow: some View {
        let look = contentLook.look
        let accent = themeManager.accentColor
        return Button {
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
                        .font(look.bodyFont(size: 16, weight: .medium))
                        .foregroundStyle(look.titleColor(accent: accent, fallback: .primary))
                    Text(updateSubtitle)
                        .font(look.bodyFont(size: 12))
                        .foregroundStyle(look.metadataColor(accent: accent))
                }

                Spacer(minLength: 8)

                updateStatusView
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12 * look.effectiveRowPaddingScale)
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
            return "airshare.lol/updates · v\(version)"
        case .upToDate(let version):
            return "airshare.lol/updates · v\(version)"
        default:
            return "airshare.lol/updates"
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
