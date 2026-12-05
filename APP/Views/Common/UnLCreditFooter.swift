import SwiftUI

/// Shared credit stack: AirShare.lol Made by ᴍƦᴢᴇꜰΛ · Powered by device pass / DELvEK.
struct UnLCreditFooter: View {
    var accent: Color
    var titleColor: Color = .orange
    var monospaced: Bool = false
    var titleSize: CGFloat = 14
    var subtitleSize: CGFloat = 9
    /// Narrow bottom-bar slots (Export · credit · Sign) — keep each line single-line.
    var compact: Bool = false

    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    private var titleFont: Font {
        monospaced
            ? .system(size: titleSize, weight: .bold, design: .monospaced)
            : .system(size: titleSize, weight: .bold)
    }

    private var subtitleFont: Font {
        monospaced
            ? .system(size: subtitleSize, weight: .semibold, design: .monospaced)
            : .system(size: subtitleSize, weight: .semibold)
    }

    var body: some View {
        VStack(spacing: compact ? 1 : 2) {
            Text(AirShareBrand.creditLine)
                .font(titleFont)
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .minimumScaleFactor(compact ? 0.40 : 0.55)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("Powered by \(fingerprint.code)")
                .font(subtitleFont)
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(compact ? 0.4 : 0.55)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(AirShareBrand.creditLine). Powered by \(fingerprint.code)")
    }
}
