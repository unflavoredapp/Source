import SwiftUI

/// AirShare pinned bottom sign bar: Repackage · credit · Sign.
struct SigningActionCard: SwiftUI.View {
    let canSign: Bool
    let isRunning: Bool
    let hint: String
    let accent: Color
    let onTap: () -> Void
    var onRepackage: (() -> Void)? = nil
    var isRepackaging: Bool = false

    var body: some SwiftUI.View {
        VStack(spacing: 0) {
            if !canSign && !isRunning {
                Text(hint)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            HStack(alignment: .center, spacing: 8) {
                Button {
                    onRepackage?()
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            if isRepackaging {
                                ProgressView().tint(accent)
                            } else {
                                Image(systemName: "shippingbox")
                                    .font(.system(size: 26))
                            }
                        }
                        .frame(width: 28, height: 28)
                        Text(isRepackaging ? "Packing…" : "Repackage")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle((onRepackage == nil || isRunning || isRepackaging) ? Color.white.opacity(0.25) : accent)
                    .frame(width: 100)
                }
                .buttonStyle(.plain)
                .disabled(onRepackage == nil || isRunning || isRepackaging)

                UnLCreditFooter(accent: accent)
                    .frame(maxWidth: .infinity)

                Button(action: onTap) {
                    VStack(spacing: 4) {
                        ZStack {
                            if isRunning {
                                ProgressView().tint(accent)
                            } else {
                                Image(systemName: "signature")
                                    .font(.system(size: 26))
                            }
                        }
                        .frame(width: 28, height: 28)
                        Text(isRunning ? "Signing…" : "Sign IPA")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle((canSign || isRunning) ? accent : Color.white.opacity(0.25))
                    .frame(width: 100)
                }
                .buttonStyle(.plain)
                .disabled(isRunning)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            .background(Color.black)
        }
    }
}
