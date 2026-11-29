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

/// AirShare `TabTitleBar` — palette · centered title · trailing; account chip row beneath.
struct ChromeTopBar<Trailing: View, Account: View>: View {
    let title: String
    var leadingSystemImage: String? = nil
    var leadingAction: (() -> Void)? = nil
    /// Optional second-row caption (left). Account chip sits on the right when provided.
    var centerCaption: String? = nil
    var showsAccountRow: Bool = false
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var accountAccessory: () -> Account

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
            // Row 1: leading · title (centered) · trailing
            ZStack {
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 90)

                HStack(spacing: 10) {
                    leadingControl
                    Spacer(minLength: 0)
                    trailing()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            if showsAccountRow {
                HStack(spacing: 8) {
                    if let centerCaption, !centerCaption.isEmpty {
                        Text(centerCaption)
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
        }
        .floatingGlassBar(edge: .top, cornerRadius: 28)
    }

    private var dockedBody: some View {
        HStack(spacing: 10) {
            leadingControl
            Spacer(minLength: 0)
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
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

extension ChromeTopBar where Account == EmptyView {
    init(
        title: String,
        leadingSystemImage: String? = nil,
        leadingAction: (() -> Void)? = nil,
        centerCaption: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.leadingSystemImage = leadingSystemImage
        self.leadingAction = leadingAction
        self.centerCaption = centerCaption
        self.showsAccountRow = false
        self.trailing = trailing
        self.accountAccessory = { EmptyView() }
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
    @EnvironmentObject private var themeManager: ThemeManager
    var onTap: () -> Void

    var body: some View {
        Button(action: {
            UISelectionFeedbackGenerator().selectionChanged()
            onTap()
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
