import SwiftUI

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
                    .font(.system(size: 17, weight: .bold))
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
            .padding(.vertical, floating ? 12 : 10)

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
        .background { topBarBackground }
        .padding(.horizontal, floating ? 12 : 0)
    }

    @ViewBuilder
    private var topBarBackground: some View {
        if floating {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color.black.opacity(0.28))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            )
        } else {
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

/// Floating / flat title chrome for Browse, Library, Decrypt, Signed, Settings roots.
struct ChromeTopBar<Trailing: View>: View {
    let title: String
    var leadingSystemImage: String? = nil
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var tabBarStyleManager = TabBarStyleManager.shared

    private var floating: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }

    var body: some View {
        VStack(spacing: floating ? 10 : 0) {
            HStack(spacing: 10) {
                if let leadingSystemImage {
                    Image(systemName: leadingSystemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(themeManager.accentColor)
                        .frame(width: 28, height: 28)
                } else {
                    Color.clear.frame(width: 28, height: 28)
                }

                Spacer(minLength: 0)

                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer(minLength: 0)

                trailing()
                    .frame(minWidth: 28, alignment: .trailing)
            }

            if floating, let subtitle, !subtitle.isEmpty {
                HStack {
                    Spacer(minLength: 0)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(themeManager.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.black.opacity(0.35))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
                        )
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, floating ? 12 : 10)
        .background { chromeBackground }
        .padding(.horizontal, floating ? 12 : 0)
    }

    @ViewBuilder
    private var chromeBackground: some View {
        if floating {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color.black.opacity(0.28))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            )
        } else {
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
