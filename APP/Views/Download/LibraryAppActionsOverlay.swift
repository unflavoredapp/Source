import SwiftUI

/// Shared Decrypt / Sign / Inspect / Repackage long-press menu used by Library cards and Telegram TestFlight rows.
struct LibraryAppActionsOverlay: View {
    let title: String
    var decryptTitle: String = "dc_action".localized
    var showsSign: Bool = true
    var showsInspect: Bool = true
    var showsRepackage: Bool = true
    var showsSendNearby: Bool = true
    let onDecrypt: () -> Void
    let onSign: () -> Void
    var onInspect: (() -> Void)? = nil
    var onRepackage: (() -> Void)? = nil
    var onSendNearby: (() -> Void)? = nil
    let onDismiss: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                        onDismiss()
                    }
                }

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 14) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 8)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.lg) {
                            optionCard(
                                title: decryptTitle,
                                preview: { decryptToolPreview },
                                action: onDecrypt
                            )

                            if showsSign {
                                optionCard(
                                    title: "library_action_sign".localized,
                                    preview: {
                                        Image(systemName: "signature")
                                            .font(.system(size: 28, weight: .semibold))
                                            .foregroundStyle(themeManager.accentColor)
                                    },
                                    action: onSign
                                )
                            }

                            if showsInspect, onInspect != nil {
                                optionCard(
                                    title: "Inspect",
                                    preview: {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 28, weight: .semibold))
                                            .foregroundStyle(themeManager.accentColor)
                                    },
                                    action: { onInspect?() }
                                )
                            }

                            if showsRepackage, onRepackage != nil {
                                optionCard(
                                    title: "Repackage",
                                    preview: {
                                        Image(systemName: "shippingbox.and.arrow.backward")
                                            .font(.system(size: 26, weight: .semibold))
                                            .foregroundStyle(themeManager.accentColor)
                                    },
                                    action: { onRepackage?() }
                                )
                            }

                            if showsSendNearby, onSendNearby != nil {
                                optionCard(
                                    title: "Send Nearby",
                                    preview: {
                                        Image(systemName: "wifi")
                                            .font(.system(size: 26, weight: .semibold))
                                            .foregroundStyle(themeManager.accentColor)
                                    },
                                    action: { onSendNearby?() }
                                )
                            }
                        }
                        .padding(.horizontal, Spacing.lg)
                    }
                }
                .padding(.bottom, 96)
            }
        }
        .transition(.opacity)
    }

    private func optionCard<Preview: View>(
        title: String,
        @ViewBuilder preview: () -> Preview,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            SoundEffects.play(.tap)
            action()
        } label: {
            VStack(spacing: 10) {
                preview()
                    .frame(width: 88, height: 60)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        themeManager.accentColor.opacity(0.16),
                                        themeManager.accentColor.opacity(0.05)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(themeManager.accentColor.opacity(0.22), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(themeManager.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .frame(width: 112)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [themeManager.surfacePrimary, themeManager.surfaceSecondary],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                themeManager.accentColor,
                                themeManager.accentColor.opacity(0.15)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2
                    )
            )
            .shadow(color: themeManager.accentColor.opacity(0.35), radius: 14, x: 0, y: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var decryptToolPreview: some View {
        ZStack(alignment: .trailing) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(themeManager.accentColor.opacity(index == 3 ? 0.16 : 0.30))
                        .frame(width: index == 3 ? 26 : 40 - CGFloat(index) * 5, height: 3)
                }
            }
            .padding(.leading, 9)
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "lock.open.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(
                    Circle().fill(
                        LinearGradient(
                            colors: [
                                themeManager.accentColor,
                                themeManager.accentColor.opacity(0.65)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .shadow(color: themeManager.accentColor.opacity(0.45), radius: 6, x: 0, y: 2)
                .padding(.trailing, 7)
        }
    }
}
