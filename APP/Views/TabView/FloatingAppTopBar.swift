import SwiftUI

/// AirShare floating chrome glass — material + soft fill + gradient stroke + shadow.
/// Named apart from `GlassSurface` (Views/Common) to avoid a type clash.
struct FloatingGlassChrome: ViewModifier {
    var cornerRadius: CGFloat = 26

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(.ultraThinMaterial, in: shape)
            .background(Color(white: 0.08).opacity(0.35), in: shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.32),
                            .white.opacity(0.06),
                            .white.opacity(0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
            )
            .shadow(color: Color.black.opacity(0.45), radius: 14, y: 6)
    }
}

extension View {
    func floatingGlassChrome(cornerRadius: CGFloat = 26) -> some View {
        modifier(FloatingGlassChrome(cornerRadius: cornerRadius))
    }

    /// Floating glass bar inset from the screen edges (AirShare `floatingGlassBar`).
    func floatingGlassBar(edge: Edge = .bottom, cornerRadius: CGFloat = 26) -> some View {
        self.floatingGlassChrome(cornerRadius: cornerRadius)
            .padding(.horizontal, 12)
            .padding(edge == .top ? .bottom : .top, 6)
            .padding(edge == .top ? .top : .bottom, 2)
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
                        Image(systemName: "magnifyingglass")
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
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)

                    TextField("search_placeholder".localized, text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($fieldFocused)
                        .foregroundStyle(.primary)
                        .submitLabel(.search)
                        .onSubmit(onSubmitSearch)

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(FlatChrome.elevated)
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .modifier(FloatingChromeShell(floating: floating, cornerRadius: 26))
    }
}

/// AirShare `TabTitleBar` — palette · centered title (+ optional icon) · trailing;
/// optional account chip under leading, optional caption under title.
struct ChromeTopBar<Trailing: View, Account: View, TitleLeading: View, UnderTitle: View, LeadingAccessory: View>: View {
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

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var tabBarStyleManager = TabBarStyleManager.shared

    private var floating: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }

    var body: some View {
        Group {
            if floating {
                floatingBody
            } else {
                dockedBody
            }
        }
    }

    private var floatingBody: some View {
        VStack(spacing: 0) {
            if centersTitleInZStack {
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

            // Full-width strip under chrome (Apple ID / Current Account / Signed count+chip)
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
                .padding(.horizontal, centersTitleInZStack ? 16 : 12)
                .padding(.vertical, centersTitleInZStack ? 6 : 0)
                .padding(.bottom, centersTitleInZStack ? 0 : 8)
                .background(centersTitleInZStack ? Color.white.opacity(0.04) : Color.clear)
            }
        }
        .floatingGlassBar(edge: .top, cornerRadius: 28)
    }

    private var dockedBody: some View {
        HStack(spacing: 10) {
            leadingCluster
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                titleLeading()
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
            trailing()
                .frame(minWidth: 28, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.22)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 0.5)
            }
        }
    }

    private var leadingCluster: some View {
        HStack(spacing: 10) {
            leadingControl
            leadingAccessory()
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
        } else {
            Color.clear.frame(width: 28, height: 28)
        }
    }
}

extension ChromeTopBar where Account == EmptyView, TitleLeading == EmptyView, UnderTitle == EmptyView, LeadingAccessory == EmptyView {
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
    }
}

extension ChromeTopBar where TitleLeading == EmptyView, UnderTitle == EmptyView, LeadingAccessory == EmptyView {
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
    }
}

extension ChromeTopBar {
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
        @ViewBuilder underTitle: @escaping () -> UnderTitle,
        @ViewBuilder leadingAccessory: @escaping () -> LeadingAccessory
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
        self.leadingAccessory = leadingAccessory
    }
}

extension ChromeTopBar where LeadingAccessory == EmptyView {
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
        self.init(
            title: title,
            leadingSystemImage: leadingSystemImage,
            leadingAction: leadingAction,
            centerCaption: centerCaption,
            accountRowCaption: accountRowCaption,
            showsAccountRow: showsAccountRow,
            centersTitleInZStack: centersTitleInZStack,
            trailing: trailing,
            accountAccessory: accountAccessory,
            titleLeading: titleLeading,
            underTitle: underTitle,
            leadingAccessory: { EmptyView() }
        )
    }
}

/// Shared floating chrome shell for search-style top bars.
private struct FloatingChromeShell: ViewModifier {
    let floating: Bool
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if floating {
            content.floatingGlassBar(edge: .top, cornerRadius: cornerRadius)
        } else {
            content
                .background {
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        Color.black.opacity(0.22)
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color.white.opacity(0.14))
                            .frame(height: 0.5)
                    }
                }
        }
    }
}

/// AirShare `AccountChip` — SIGN IN + UnL code (or role when elevated).
struct SettingsAccountChip: View {
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared
    @ObservedObject private var accountChrome = AccountChromeController.shared
    @EnvironmentObject private var themeManager: ThemeManager
    /// Optional override; default opens the UnL account dropdown.
    var onTap: (() -> Void)? = nil

    var body: some View {
        Button(action: {
            UISelectionFeedbackGenerator().selectionChanged()
            if let onTap {
                onTap()
            } else {
                ThemePaletteController.shared.panelShown = false
                accountChrome.panelShown.toggle()
            }
        }) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(chipTitle)
                        .font(.system(size: 8, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(fingerprint.code)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(themeManager.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(accountChrome.panelShown ? 180 : 0))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.05))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(chipTitle)
    }

    private var chipTitle: String {
        if fingerprint.privilege != .standard {
            return fingerprint.privilege.title.uppercased()
        }
        return "SIGN IN"
    }
}
