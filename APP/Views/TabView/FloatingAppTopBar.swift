import SwiftUI

/// AirShare floating chrome glass — material + soft fill + optional GIF + tint + stroke + shadow.
/// Named apart from `GlassSurface` (Views/Common) to avoid a type clash.
struct FloatingGlassChrome: ViewModifier {
    var cornerRadius: CGFloat = 26
    var appearance: FloatingChromeAppearance = .default
    /// When true, use a capsule (tab pill). Otherwise a continuous rounded rect (top bar).
    var capsule: Bool = false
    /// Optional per-bar GIF fill (independent top / bottom).
    var gifMedia: ChromeBarGiphyStore.Media? = nil
    @EnvironmentObject private var themeManager: ThemeManager

    func body(content: Content) -> some View {
        Group {
            if capsule {
                let shape = Capsule(style: .continuous)
                // Clip content + material fill to the pill so grey overlays can't square off the corners.
                content
                    .background { fillStack(shape) }
                    .clipShape(shape)
                    .overlay { borderStack(shape) }
            } else {
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                content
                    .background { fillStack(shape) }
                    .clipShape(shape)
                    .overlay { borderStack(shape) }
            }
        }
        .shadow(
            color: Color.black.opacity(appearance.shadowOpacity),
            radius: appearance.shadowRadius,
            y: 6
        )
    }

    @ViewBuilder
    private func fillStack<S: Shape>(_ shape: S) -> some View {
        let tint = appearance.resolvedTintColor(accent: themeManager.accentColor)
        ZStack {
            if appearance.useMaterial {
                shape.fill(.ultraThinMaterial)
            }
            shape.fill(appearance.fillColor)
            if let media = gifMedia, media.isActive {
                ChromeBarGIFFill(media: media)
                    .clipShape(shape)
            }
            if appearance.matchAccent || appearance.tintOpacity > 0.01 {
                shape.fill(tint)
            }
        }
    }

    private func borderStack<S: InsettableShape>(_ shape: S) -> some View {
        let peak = max(0.05, appearance.borderOpacity)
        return shape.strokeBorder(
            LinearGradient(
                colors: [
                    .white.opacity(peak),
                    .white.opacity(peak * 0.2),
                    .white.opacity(peak * 0.45)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            lineWidth: 0.8
        )
    }
}

extension View {
    func floatingGlassChrome(
        cornerRadius: CGFloat = 26,
        appearance: FloatingChromeAppearance = .default,
        capsule: Bool = false,
        gifMedia: ChromeBarGiphyStore.Media? = nil
    ) -> some View {
        modifier(FloatingGlassChrome(
            cornerRadius: cornerRadius,
            appearance: appearance,
            capsule: capsule,
            gifMedia: gifMedia
        ))
    }

    /// Floating glass bar inset from the screen edges — same inset language as the tab pill.
    func floatingGlassBar(
        edge: Edge = .bottom,
        cornerRadius: CGFloat = 26,
        horizontalPadding: CGFloat = 12,
        outerPadding: CGFloat = 6,
        appearance: FloatingChromeAppearance = .default,
        gifMedia: ChromeBarGiphyStore.Media? = nil
    ) -> some View {
        self.floatingGlassChrome(
            cornerRadius: cornerRadius,
            appearance: appearance,
            gifMedia: gifMedia
        )
            .padding(.horizontal, horizontalPadding)
            .padding(edge == .top ? .bottom : .top, outerPadding)
            .padding(edge == .top ? .top : .bottom, outerPadding)
    }
}

/// App chrome top bar — flat (edge-to-edge) or floating pill, matching Tab Bar style.
struct FloatingAppTopBar: View {
    let title: String
    @Binding var searchText: String
    @Binding var isSearchExpanded: Bool
    var onSubmitSearch: () -> Void
    /// When nil, follows `TabBarStyleManager.shared.currentStyle`.
    var floatingOverride: Bool? = nil

    @FocusState private var fieldFocused: Bool
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var tabBarStyleManager = TabBarStyleManager.shared

    private var floating: Bool {
        floatingOverride ?? tabBarStyleManager.currentStyle.usesFloatingTopBar
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 36, height: 36)

                Spacer(minLength: 0)

                Text(title)
                    .font(.system(size: floating ? 20 : 17, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if isSearchExpanded {
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            isSearchExpanded = false
                            searchText = ""
                            fieldFocused = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            isSearchExpanded = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            fieldFocused = true
                        }
                    } label: {
                        Image(systemName: FlatChrome.symbol(.search))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(floating ? themeManager.accentColor : .white)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("tab_search".localized)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, floating ? 6 : 10)

            if isSearchExpanded {
                ChromeConnectedSearchField(
                    text: $searchText,
                    placeholder: "search_placeholder".localized,
                    onSubmit: onSubmitSearch
                )
                .focused($fieldFocused)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .modifier(FloatingChromeShell(
            floating: floating,
            cornerRadius: tabBarStyleManager.topBarConfig.cornerRadius,
            config: tabBarStyleManager.topBarConfig
        ))
    }
}

/// Search field that sits inside floating top chrome — no separate pill fill.
struct ChromeConnectedSearchField: View {
    @Binding var text: String
    var placeholder: String = "Search"
    var onSubmit: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 15))
                .foregroundStyle(.primary)
                .submitLabel(.search)
                .onSubmit { onSubmit?() }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }
}

/// Vertical ⋮ used for overflow / Edit on chrome trailing clusters.
struct ChromeEllipsisIcon: View {
    var accented: Bool = true
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(accented ? themeManager.accentColor : Color.secondary)
            .rotationEffect(.degrees(90))
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }
}

/// AirShare `TabTitleBar` — palette · centered title (+ optional icon) · trailing;
/// optional account chip under leading, optional caption under title.
/// Optional `attachedFooter` (e.g. connected search) stays inside the glass pill.
/// Tube layout (settings alt): AirShare logo + name · mail · log bell · trailing.
struct ChromeTopBar<Trailing: View, Account: View, TitleLeading: View, UnderTitle: View, LeadingAccessory: View, AttachedFooter: View>: View {
    let title: String
    var leadingSystemImage: String? = nil
    var leadingAction: (() -> Void)? = nil
    /// Optional second-row caption centered under the title (e.g. “Delisted”).
    var centerCaption: String? = nil
    /// AirShare Signed second-row left caption (e.g. “18 Apps”) — shown beside account chip.
    var accountRowCaption: String? = nil
    var showsAccountRow: Bool = false
    /// When true, title is ZStack-centered like AirShare TabTitleBar (Signed / Library).
    var centersTitleInZStack: Bool = false
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var accountAccessory: () -> Account
    @ViewBuilder var titleLeading: () -> TitleLeading
    @ViewBuilder var underTitle: () -> UnderTitle
    /// Optional control(s) immediately after the leading icon (e.g. device picker on Decrypt).
    @ViewBuilder var leadingAccessory: () -> LeadingAccessory
    /// Connected footer inside the glass (search field) — DELvEKBot-style.
    @ViewBuilder var attachedFooter: () -> AttachedFooter
    /// When false, caller wraps this bar (+ optional attached footer) in floating chrome itself.
    var appliesFloatingChrome: Bool = true

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var tabBarStyleManager = TabBarStyleManager.shared
    @ObservedObject private var mail = AirMailStore.shared
    @ObservedObject private var activityLog = ActivityLogStore.shared
    @ObservedObject private var accountChrome = AccountChromeController.shared

    private var usesTubeLayout: Bool {
        tabBarStyleManager.topBarLayout == .tube
    }

    var body: some View {
        // Always float — never the edge-to-edge black docked shell.
        floatingBody
    }

    private var floatingBody: some View {
        VStack(spacing: 0) {
            if usesTubeLayout {
                tubeTitleRow
            } else if centersTitleInZStack {
                ZStack {
                    VStack(spacing: 3) {
                        HStack(spacing: 7) {
                            titleLeading()
                            Text(title)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        if let centerCaption, !centerCaption.isEmpty {
                            Text(centerCaption)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(themeManager.accentColor)
                                .lineLimit(1)
                        }
                        underTitle()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 88)

                    HStack(spacing: 10) {
                        leadingCluster
                        Spacer(minLength: 0)
                        trailing()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            } else {
                HStack(alignment: .center, spacing: 8) {
                    leadingCluster

                    Spacer(minLength: 4)

                    // Center: app icon + name, optional Delisted under title
                    VStack(spacing: 3) {
                        HStack(spacing: 7) {
                            titleLeading()
                            Text(title)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        if let centerCaption, !centerCaption.isEmpty {
                            Text(centerCaption)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(themeManager.accentColor)
                                .lineLimit(1)
                        }
                        underTitle()
                    }

                    Spacer(minLength: 4)

                    trailing()
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, showsAccountRow ? 6 : 8)
            }

            // Two-tone strip under chrome (count / Apple ID / AS License chip).
            // Square fill is fine — `FloatingGlassChrome` clips the whole bar to the rounded shape.
            if showsAccountRow {
                HStack(spacing: 8) {
                    if let accountRowCaption, !accountRowCaption.isEmpty {
                        Text(accountRowCaption)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    accountAccessory()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.04))
            }

            // Connected search / footer — same glass as the title row (not a detached pill).
            attachedFooter()
        }
        .modifier(TopBarFloatingChrome(enabled: appliesFloatingChrome))
    }

    /// YouTube-style strip: AirShare mark + name · mail · log bell · page trailing.
    private var tubeTitleRow: some View {
        HStack(alignment: .center, spacing: 4) {
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                accountChrome.panelShown = false
                ThemePaletteController.shared.panelShown.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image("AppLogo")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 28, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text(AirShareBrand.displayName)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AirShareBrand.displayName)

            // Keep decrypt device picker / page leading accessory after the brand.
            leadingAccessory()

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                ChromeTopBarBadgeButton(
                    systemImage: "envelope",
                    count: mail.unreadCount,
                    accessibilityLabel: "mail_title".localized
                ) {
                    UISelectionFeedbackGenerator().selectionChanged()
                    ThemePaletteController.shared.panelShown = false
                    accountChrome.panelShown = false
                    accountChrome.presentMail = true
                    Task { await mail.sync(force: false) }
                }

                ChromeTopBarBadgeButton(
                    systemImage: "bell",
                    count: activityLog.unseenCount,
                    accessibilityLabel: "unl_install_log_title".localized
                ) {
                    UISelectionFeedbackGenerator().selectionChanged()
                    ThemePaletteController.shared.panelShown = false
                    accountChrome.panelShown = false
                    activityLog.markAllSeen()
                    accountChrome.presentInstallLog = true
                }

                trailing()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, showsAccountRow ? 6 : 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(AirShareBrand.displayName) · \(title)")
    }

    @ViewBuilder
    private var leadingCluster: some View {
        let hasAccessory = !(LeadingAccessory.self == EmptyView.self)
        if leadingSystemImage != nil || hasAccessory {
            HStack(spacing: 10) {
                leadingControl
                leadingAccessory()
            }
        }
    }

    @ViewBuilder
    private var leadingControl: some View {
        if let leadingSystemImage {
            let icon = Image(systemName: leadingSystemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(themeManager.accentColor)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())

            if let leadingAction {
                Button(action: leadingAction) { icon }
                    .buttonStyle(.plain)
                    .accessibilityLabel(leadingSystemImage)
            } else {
                icon
            }
        }
    }
}

extension ChromeTopBar where Account == EmptyView, TitleLeading == EmptyView, UnderTitle == EmptyView, LeadingAccessory == EmptyView, AttachedFooter == EmptyView {
    init(
        title: String,
        leadingSystemImage: String? = nil,
        leadingAction: (() -> Void)? = nil,
        centerCaption: String? = nil,
        accountRowCaption: String? = nil,
        centersTitleInZStack: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.leadingSystemImage = leadingSystemImage
        self.leadingAction = leadingAction
        self.centerCaption = centerCaption
        self.accountRowCaption = accountRowCaption
        self.showsAccountRow = false
        self.centersTitleInZStack = centersTitleInZStack
        self.trailing = trailing
        self.accountAccessory = { EmptyView() }
        self.titleLeading = { EmptyView() }
        self.underTitle = { EmptyView() }
        self.leadingAccessory = { EmptyView() }
        self.attachedFooter = { EmptyView() }
        self.appliesFloatingChrome = true
    }
}

extension ChromeTopBar where TitleLeading == EmptyView, UnderTitle == EmptyView, LeadingAccessory == EmptyView, AttachedFooter == EmptyView {
    init(
        title: String,
        leadingSystemImage: String? = nil,
        leadingAction: (() -> Void)? = nil,
        centerCaption: String? = nil,
        accountRowCaption: String? = nil,
        showsAccountRow: Bool = false,
        centersTitleInZStack: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder accountAccessory: @escaping () -> Account
    ) {
        self.title = title
        self.leadingSystemImage = leadingSystemImage
        self.leadingAction = leadingAction
        self.centerCaption = centerCaption
        self.accountRowCaption = accountRowCaption
        self.showsAccountRow = showsAccountRow
        self.centersTitleInZStack = centersTitleInZStack
        self.trailing = trailing
        self.accountAccessory = accountAccessory
        self.titleLeading = { EmptyView() }
        self.underTitle = { EmptyView() }
        self.leadingAccessory = { EmptyView() }
        self.attachedFooter = { EmptyView() }
        self.appliesFloatingChrome = true
    }
}

extension ChromeTopBar where LeadingAccessory == EmptyView, AttachedFooter == EmptyView {
    /// Convenience when callers omit `leadingAccessory` / `attachedFooter` (memberwise still covers the full form).
    init(
        title: String,
        leadingSystemImage: String? = nil,
        leadingAction: (() -> Void)? = nil,
        centerCaption: String? = nil,
        accountRowCaption: String? = nil,
        showsAccountRow: Bool = false,
        centersTitleInZStack: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder accountAccessory: @escaping () -> Account,
        @ViewBuilder titleLeading: @escaping () -> TitleLeading,
        @ViewBuilder underTitle: @escaping () -> UnderTitle
    ) {
        self.title = title
        self.leadingSystemImage = leadingSystemImage
        self.leadingAction = leadingAction
        self.centerCaption = centerCaption
        self.accountRowCaption = accountRowCaption
        self.showsAccountRow = showsAccountRow
        self.centersTitleInZStack = centersTitleInZStack
        self.trailing = trailing
        self.accountAccessory = accountAccessory
        self.titleLeading = titleLeading
        self.underTitle = underTitle
        self.leadingAccessory = { EmptyView() }
        self.attachedFooter = { EmptyView() }
        self.appliesFloatingChrome = true
    }
}

extension ChromeTopBar where LeadingAccessory == EmptyView {
    /// Convenience with connected `attachedFooter` (search) but no leading accessory.
    init(
        title: String,
        leadingSystemImage: String? = nil,
        leadingAction: (() -> Void)? = nil,
        centerCaption: String? = nil,
        accountRowCaption: String? = nil,
        showsAccountRow: Bool = false,
        centersTitleInZStack: Bool = false,
        appliesFloatingChrome: Bool = true,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder accountAccessory: @escaping () -> Account,
        @ViewBuilder titleLeading: @escaping () -> TitleLeading,
        @ViewBuilder underTitle: @escaping () -> UnderTitle,
        @ViewBuilder attachedFooter: @escaping () -> AttachedFooter
    ) {
        self.title = title
        self.leadingSystemImage = leadingSystemImage
        self.leadingAction = leadingAction
        self.centerCaption = centerCaption
        self.accountRowCaption = accountRowCaption
        self.showsAccountRow = showsAccountRow
        self.centersTitleInZStack = centersTitleInZStack
        self.trailing = trailing
        self.accountAccessory = accountAccessory
        self.titleLeading = titleLeading
        self.underTitle = underTitle
        self.leadingAccessory = { EmptyView() }
        self.attachedFooter = attachedFooter
        self.appliesFloatingChrome = appliesFloatingChrome
    }
}

extension ChromeTopBar where TitleLeading == EmptyView, UnderTitle == EmptyView, LeadingAccessory == EmptyView {
    /// Account-row chrome with connected search footer.
    init(
        title: String,
        leadingSystemImage: String? = nil,
        leadingAction: (() -> Void)? = nil,
        centerCaption: String? = nil,
        accountRowCaption: String? = nil,
        showsAccountRow: Bool = false,
        centersTitleInZStack: Bool = false,
        appliesFloatingChrome: Bool = true,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder accountAccessory: @escaping () -> Account,
        @ViewBuilder attachedFooter: @escaping () -> AttachedFooter
    ) {
        self.title = title
        self.leadingSystemImage = leadingSystemImage
        self.leadingAction = leadingAction
        self.centerCaption = centerCaption
        self.accountRowCaption = accountRowCaption
        self.showsAccountRow = showsAccountRow
        self.centersTitleInZStack = centersTitleInZStack
        self.trailing = trailing
        self.accountAccessory = accountAccessory
        self.titleLeading = { EmptyView() }
        self.underTitle = { EmptyView() }
        self.leadingAccessory = { EmptyView() }
        self.attachedFooter = attachedFooter
        self.appliesFloatingChrome = appliesFloatingChrome
    }
}

/// Tube top-bar icon with a YouTube-style count badge (9+ when large).
private struct ChromeTopBarBadgeButton: View {
    let systemImage: String
    let count: Int
    var accessibilityLabel: String
    var action: () -> Void

    private var badgeText: String {
        if count > 9 { return "9+" }
        return "\(count)"
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 36)
                if count > 0 {
                    Text(badgeText)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, count > 9 ? 4 : 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.red))
                        .offset(x: 4, y: -2)
                }
            }
            .frame(width: 40, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(count > 0 ? "\(count)" : "")
    }
}

/// Shared floating chrome shell for search-style top bars (always inset glass — never edge-to-edge black).
private struct FloatingChromeShell: ViewModifier {
    let floating: Bool
    let cornerRadius: CGFloat
    var config: FloatingTopBarConfig = .default
    @ObservedObject private var barGiphy = ChromeBarGiphyStore.shared

    func body(content: Content) -> some View {
        // `floating` kept for call-site compatibility; chrome always insets like the tab pill.
        _ = floating
        return content.floatingGlassBar(
            edge: .top,
            cornerRadius: cornerRadius,
            horizontalPadding: config.horizontalPadding,
            outerPadding: max(4, config.topOffset),
            appearance: config.appearance,
            gifMedia: barGiphy.top
        )
    }
}

/// Applies live `TabBarStyleManager.topBarConfig` to `ChromeTopBar`.
private struct TopBarFloatingChrome: ViewModifier {
    var enabled: Bool = true
    @ObservedObject private var tabBarStyleManager = TabBarStyleManager.shared
    @ObservedObject private var barGiphy = ChromeBarGiphyStore.shared

    func body(content: Content) -> some View {
        Group {
            if enabled {
                content.floatingGlassBar(
                    edge: .top,
                    cornerRadius: tabBarStyleManager.topBarConfig.cornerRadius,
                    horizontalPadding: tabBarStyleManager.topBarConfig.horizontalPadding,
                    outerPadding: max(4, tabBarStyleManager.topBarConfig.topOffset),
                    appearance: tabBarStyleManager.topBarConfig.appearance,
                    gifMedia: barGiphy.top
                )
            } else {
                content
            }
        }
    }
}

/// AirShare `AccountChip` — Apple ID sign-in until authenticated; then AS License + Apple ID.
struct SettingsAccountChip: View {
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared
    @ObservedObject private var accountChrome = AccountChromeController.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var appStore: AppStore
    /// Optional override; default opens the AS License account dropdown.
    var onTap: (() -> Void)? = nil

    private var isSignedIn: Bool { appStore.selectedAccount != nil }

    var body: some View {
        Button(action: {
            UISelectionFeedbackGenerator().selectionChanged()
            if let onTap {
                onTap()
            } else {
                ThemePaletteController.shared.panelShown = false
                if accountChrome.panelShown {
                    accountChrome.closeIfAllowed()
                } else {
                    accountChrome.panelShown = true
                }
            }
        }) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(chipTitle)
                            .font(.system(size: 8, weight: .heavy, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        // Role badge — color + stroke; shrink type, never truncate.
                        Text(fingerprint.privilege.title.uppercased())
                            .font(.system(size: roleBadgeFontSize, weight: .heavy, design: .monospaced))
                            .foregroundStyle(fingerprint.privilege.titleColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.45)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(fingerprint.privilege.titleColor.opacity(0.14))
                            .overlay(
                                Capsule()
                                    .strokeBorder(fingerprint.privilege.titleColor.opacity(0.55), lineWidth: 1)
                            )
                            .clipShape(Capsule())
                    }
                    // Live premium remaining (seconds) sits under Role.
                    UnLPremiumCountdown(compact: true)
                    Text(chipSubtitle)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(themeManager.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }

                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(accountChrome.panelShown ? 180 : 0))
                    .layoutPriority(2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.05))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(chipTitle), \(fingerprint.privilege.title)")
    }

    private var chipTitle: String {
        if !isSignedIn {
            return "apple_id_login_chip".localized
        }
        if let email = appStore.selectedAccount?.email, !email.isEmpty {
            let local = email.split(separator: "@").first.map(String.init) ?? email
            return local.uppercased()
        }
        return "apple_id".localized.uppercased()
    }

    /// AS License code always sits under the Apple ID line.
    private var chipSubtitle: String {
        fingerprint.code
    }

    /// Longer roles (e.g. Administrator) start smaller so the full word fits.
    private var roleBadgeFontSize: CGFloat {
        let count = fingerprint.privilege.title.count
        if count > 12 { return 6 }
        if count > 8 { return 6.5 }
        if count > 5 { return 7 }
        return 7.5
    }
}
