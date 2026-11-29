import SwiftUI
import UIKit

/// AirShare `appIcon` + `identity` blocks: APP ICON and APP NAME · BUNDLE ID · VERSION.
struct SigningAppMetaCard: SwiftUI.View {
    @Binding var displayName: String
    @Binding var bundleID: String
    @Binding var version: String
    let iconPNG: Data?
    let accent: Color
    let onReplaceIcon: () -> Void
    let onClearIcon: (() -> Void)?
    let hasCustomIcon: Bool

    var body: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 16) {
            appIcon
            identity
        }
    }

    private var appIcon: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 6) {
            AirShareSectionLabel(title: "APP ICON")
            Button(action: onReplaceIcon) {
                HStack(spacing: 12) {
                    iconThumb(iconPNG, side: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hasCustomIcon ? "Icon replaced" : "Replace app icon")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("PNG/JPEG — auto-resized to required sizes")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    if hasCustomIcon, let onClearIcon {
                        Button(action: onClearIcon) {
                            Image(systemName: "arrow.uturn.backward")
                                .foregroundStyle(accent.opacity(0.85))
                                .font(.system(size: 16, weight: .bold))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(FlatChrome.elevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [6]))
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var identity: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 6) {
            AirShareSectionLabel(title: "APP NAME · BUNDLE ID · VERSION")
            VStack(spacing: 0) {
                identRow(icon: "Aa", label: "Name", text: $displayName, mono: false)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.leading, 51)
                identRow(icon: "shippingbox.fill", label: "Bundle ID", text: $bundleID, mono: true)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.leading, 51)
                identRow(icon: "number", label: "Version", text: $version, mono: true)
            }
            .background(Color(white: 0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private func identRow(icon: String, label: String, text: Binding<String>, mono: Bool) -> some SwiftUI.View {
        HStack(spacing: 10.5) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accent.opacity(0.14))
                    .frame(width: 32, height: 32)
                if icon == "Aa" {
                    Text("Aa")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(accent.opacity(0.85))
                } else {
                    Image(systemName: icon)
                        .foregroundStyle(accent.opacity(0.85))
                }
            }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(label)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.88))
                TextField(label, text: text)
                    .font(.system(size: 12, weight: .medium, design: mono ? .monospaced : .default))
                    .foregroundStyle(.white)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        }
        .padding(12)
    }

    private func iconThumb(_ data: Data?, side: CGFloat) -> some SwiftUI.View {
        Group {
            if let data, let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: side * 0.22)
                    .fill(accent.opacity(0.15))
                    .overlay(Image(systemName: "app.fill").foregroundStyle(accent))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
    }
}
