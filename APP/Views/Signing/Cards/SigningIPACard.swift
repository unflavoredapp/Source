import SwiftUI

struct SigningIPACard: SwiftUI.View {
    let selectedIPA: SigningIPAInfo?
    let isLoading: Bool
    let accent: Color
    let colorScheme: ColorScheme
    let onPick: () -> Void
    let onImportFiles: () -> Void
    let onClear: () -> Void

    var body: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 6) {
            AirShareSectionLabel(title: "IPA TO SIGN")

            if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.8)
                        .tint(accent)
                    Text("sign_loading_ipa".localized)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
            } else if let selectedIPA {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(selectedIPA.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(selectedIPA.bundleIdentifier)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 8) {
                            SigningMetaText(title: "sign_version".localized, value: selectedIPA.version)
                            SigningMetaText(title: "sign_ipa_size".localized, value: selectedIPA.sizeText)
                            if selectedIPA.isEncrypted {
                                Label("sign_ipa_encrypted_tag".localized, systemImage: "lock.fill")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    Menu {
                        Button(action: onPick) {
                            Label("sign_from_downloads".localized, systemImage: "arrow.down.circle")
                        }
                        Button(action: onImportFiles) {
                            Label("sign_from_files".localized, systemImage: "doc.badge.plus")
                        }
                        Divider()
                        Button(role: .destructive, action: onClear) {
                            Label("sign_clear".localized, systemImage: "xmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                .padding(14)
                .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 14))
            } else {
                Button(action: onPick) {
                    VStack(spacing: 8) {
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(accent)
                        Text("sign_no_ipa".localized)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("sign_no_ipa_hint".localized)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.45))
                            .multilineTextAlignment(.center)
                        Text("sign_choose_ipa".localized)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [6]))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}
