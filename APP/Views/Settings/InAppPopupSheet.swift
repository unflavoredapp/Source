import SwiftUI

/// Pushable in-app popup (local What's New or remote announcement from airshare.lol).
struct InAppPopupSheet: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    let popup: InAppPopupStore.PresentedPopup
    var onDismiss: (String) -> Void

    @State private var didFinish = false

    private var accent: Color { themeManager.accentColor }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(popup.heading)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.primary)

                    if let subtitle = popup.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(popup.notes.enumerated()), id: \.offset) { _, note in
                            HStack(alignment: .top, spacing: 10) {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 7, height: 7)
                                    .padding(.top, 6)
                                Text(note)
                                    .font(.system(size: 14))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )

                    if let url = popup.url {
                        Link(destination: url) {
                            Label("popup_learn_more".localized, systemImage: "arrow.up.right.square")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .tint(accent)
                    }
                }
                .padding(20)
                .padding(.bottom, 12)
            }
            .background {
                LinearGradient(
                    colors: [
                        Color(red: 0.05, green: 0.08, blue: 0.16),
                        Color.black
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
            .navigationTitle(popup.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("done".localized) {
                        finish()
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(0.12)))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear {
            finish()
        }
    }

    private func finish() {
        guard !didFinish else { return }
        didFinish = true
        onDismiss(popup.id)
    }
}
