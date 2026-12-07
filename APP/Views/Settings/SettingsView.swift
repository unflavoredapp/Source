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
    @ObservedObject private var mail = AirMailStore.shared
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

    private var currentIconImage: UIImage {
        AppIconView.loadIcon(currentIcon)
    }

    private var currentIconLabel: String {
        if let key = currentIcon, !key.isEmpty {
            return AppIconView.displayName(for: key)
        }
        return "icon_default".localized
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
                        }

                        appIconSection

                        settingsSection(header: "settings_section_display".localized) {
                            settingsLink(
                                title: "live_island".localized,
                                subtitle: "live_island_desc".localized,
                                systemImage: "iphone.gen3",
                                destination: SettingsIslandView()
                                    .environmentObject(themeManager)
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
                            divider
                            settingsLink(
                                title: "storage".localized,
                                subtitle: "settings_storage_hint".localized,
                                systemImage: "internaldrive",
                                destination: SettingsStorageView()
                                    .environmentObject(themeManager)
                                    .environmentObject(tabBarStyleManager)
                            )
                        }

                        settingsSection(header: "settings_section_support".localized) {
                            settingsLink(
                                title: "mail_title".localized,
                                subtitle: mailSubtitle,
                                systemImage: "envelope.fill",
                                destination: SettingsMailView()
                                    .environmentObject(themeManager)
                                    .environmentObject(tabBarStyleManager)
                            )
                            divider
                            settingsLink(
                                title: "settings_help".localized,
                                subtitle: "settings_help_hint".localized,
                                systemImage: "questionmark.circle",
                                destination: SettingsHelpHubView()
                                    .environmentObject(themeManager)
                                    .environmentObject(tabBarStyleManager)
                            )
                            divider
                            supportExternalRow(
                                title: "settings_support_site_title".localized,
                                subtitle: "settings_support_site_subtitle".localized,
                                assetImage: "AppLogo",
                                url: AirShareBrand.siteURL
                            )
                            divider
                            supportExternalRow(
                                title: "settings_support_delvek_title".localized,
                                subtitle: "settings_support_delvek_subtitle".localized,
                                assetImage: "DelvekIcon",
                                url: AirShareBrand.delvekURL
                            )
                        }

                        supportAccountFooter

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
                    await mail.sync(force: false)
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

    /// Current Home Screen icon — separate from the General list, shows the live selection.
    private var appIconSection: some View {
        let look = contentLook.look
        let accent = themeManager.accentColor
        return VStack(alignment: .leading, spacing: 8 * look.effectiveRowPaddingScale) {
            Text("settings_section_app_icon".localized.uppercased())
                .font(look.bodyFont(size: 12, weight: .semibold))
                .foregroundStyle(look.metadataColor(accent: accent))
                .tracking(0.6)
                .padding(.horizontal, 4)

            NavigationLink {
                AppIconView(currentIcon: $currentIcon)
                    .environmentObject(themeManager)
            } label: {
                HStack(alignment: .center, spacing: 16) {
                    Image(uiImage: currentIconImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        Text("settings_app_icon_present".localized)
                            .font(look.bodyFont(size: 12, weight: .semibold))
                            .foregroundStyle(look.metadataColor(accent: accent))
                        Text(currentIconLabel)
                            .font(look.bodyFont(size: 17, weight: .semibold))
                            .foregroundStyle(look.titleColor(accent: accent, fallback: .primary))
                        Text("settings_app_icon_change".localized)
                            .font(look.bodyFont(size: 13))
                            .foregroundStyle(accent)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary.opacity(0.55))
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle(), sound: .tick)
        }
    }

    private var mailSubtitle: String {
        if mail.unreadCount > 0 {
            return "mail_unread_count".localized(arguments: ["count": "\(mail.unreadCount)"])
        }
        return "mail_settings_hint".localized
    }

    private var divider: some View {
        Divider().padding(.leading, 56)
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

            // No grey card fill — rows sit on the canvas like Sources.
            VStack(spacing: 0) {
                content()
            }
        }
    }

    private func settingsGlyph(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(contentLook.look.bodyFont(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 30, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(themeManager.accentColor.opacity(0.85))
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
            .padding(.horizontal, 4)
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
            .padding(.horizontal, 4)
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
            .padding(.horizontal, 4)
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

    /// Official site / Delvek rows — compass trailing matches the Support footer reference.
    private func supportExternalRow(
        title: String,
        subtitle: String,
        assetImage: String,
        url: URL
    ) -> some View {
        let look = contentLook.look
        let accent = themeManager.accentColor
        let showSubtitle = !look.layout.hideSecondaryCaptions
        return Link(destination: url) {
            HStack(alignment: .center, spacing: 12) {
                settingsAssetGlyph(assetImage)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(look.bodyFont(size: 16, weight: .medium))
                        .foregroundStyle(look.titleColor(accent: accent, fallback: .primary))
                    if showSubtitle {
                        Text(subtitle)
                            .font(look.bodyFont(size: 12))
                            .foregroundStyle(look.metadataColor(accent: accent))
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "safari")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 12 * look.effectiveRowPaddingScale)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle(), sound: .tick)
    }

    /// Support footer — Create AirShare account + ADID chip + role badge + refresh.
    private var supportAccountFooter: some View {
        let look = contentLook.look
        let accent = themeManager.accentColor
        let signedIn = appStore.selectedAccount != nil
        let role = installFingerprint.privilege
        let adidLabel = "\("settings_support_adid_prefix".localized) \(installFingerprint.code)"
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                ThemePaletteController.shared.panelShown = false
                AccountChromeController.shared.panelShown = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: signedIn ? "person.crop.circle" : "person.badge.plus")
                        .font(.system(size: 15, weight: .semibold))
                    Text(signedIn
                         ? (appStore.selectedAccount?.email
                            ?? "settings_support_manage_account".localized)
                         : "settings_support_create_account".localized)
                        .font(look.bodyFont(size: 15, weight: .semibold))
                        .underline(!signedIn, color: accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                signedIn
                    ? "settings_support_manage_account".localized
                    : "settings_support_create_account".localized
            )

            HStack(spacing: 8) {
                Text(adidLabel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.55, green: 0.78, blue: 1.0))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .onTapGesture {
                        installFingerprint.copyCode()
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                    .accessibilityLabel(adidLabel)

                Text(roleBadgeTitle(role))
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(roleBadgeColor(role)))

                Button {
                    Task {
                        await installFingerprint.syncWithServer(
                            appleIDEmail: appStore.selectedAccount?.email
                        )
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("settings_support_refresh_license".localized)

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    private func roleBadgeTitle(_ role: UnLPrivilege) -> String {
        switch role {
        case .standard:
            return "settings_support_role_member".localized
        case .vip, .licensed, .operatorRole:
            return role.title.uppercased()
        }
    }

    private func roleBadgeColor(_ role: UnLPrivilege) -> Color {
        switch role {
        case .operatorRole: return .red
        case .vip: return Color(red: 1.0, green: 0.72, blue: 0.12)
        case .licensed: return Color(red: 0.15, green: 0.55, blue: 0.95)
        case .standard: return Color(red: 0.18, green: 0.72, blue: 0.40)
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
