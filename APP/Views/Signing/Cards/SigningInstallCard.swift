import SwiftUI
import UIKit

/// AirShare-style native install tile — centered icon + progress bar + status,
/// not the Prepare/Connect/Transfer step strip.
struct SigningInstallCard: SwiftUI.View {
    let phase: SigningInstallPhase
    let accent: Color
    var appName: String = ""
    var iconPNG: Data? = nil

    private let green = Color(red: 0.2, green: 1.0, blue: 0.45)

    private var done: Bool {
        if case .delivered = phase { return true }
        return false
    }

    private var failed: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    private var fraction: Double {
        switch phase {
        case .idle: return 0
        case .preparing: return 0.08
        case .connecting: return 0.22
        case .transferring(let value): return max(0.08, min(0.95, value))
        case .awaitingSystem: return 0.92
        case .delivered: return 1
        case .failed: return 0
        }
    }

    private var status: String {
        if let failed { return failed }
        switch phase {
        case .idle: return "Preparing…"
        case .preparing: return "Preparing…"
        case .connecting: return "Connecting…"
        case .transferring: return "Sending…"
        case .awaitingSystem: return "Installing…"
        case .delivered: return "Sent to Home Screen"
        case .failed: return ""
        }
    }

    private var displayName: String {
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "App" : trimmed
    }

    var body: some SwiftUI.View {
        VStack(spacing: 12) {
            ZStack {
                iconThumb(76)
                if !done && failed == nil {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .fill(Color.black.opacity(0.5))
                        .frame(width: 76, height: 76)
                    Circle()
                        .stroke(Color.white.opacity(0.25), lineWidth: 4)
                        .frame(width: 34, height: 34)
                    Circle()
                        .trim(from: 0, to: max(0.04, fraction))
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: 34, height: 34)
                        .rotationEffect(.degrees(-90))
                }
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(green, .black)
                        .background(Circle().fill(Color.black).frame(width: 22, height: 22))
                        .offset(x: 30, y: 30)
                }
            }
            .frame(width: 84, height: 84)

            Text(displayName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            if failed == nil {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule()
                            .fill(done ? green : accent)
                            .frame(width: max(0, geometry.size.width * fraction))
                    }
                }
                .frame(height: 5)
                .padding(.horizontal, 40)
            }

            Text(status)
                .font(.system(size: 14, weight: done ? .bold : .medium))
                .foregroundStyle(
                    failed != nil
                        ? Color.red
                        : (done ? green : Color.white.opacity(0.7))
                )
                .multilineTextAlignment(.center)

            if !done && failed == nil {
                keepAliveBanner
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 16)
        .background(Color(white: 0.09))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.easeInOut(duration: 0.25), value: fraction)
        .animation(.easeInOut(duration: 0.25), value: done)
    }

    @ViewBuilder
    private var keepAliveBanner: some SwiftUI.View {
        if BackgroundKeepAlive.enabled {
            VStack(spacing: 4) {
                Label("You can leave UNlicense", systemImage: "checkmark.shield.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(green)
                Text("The install keeps going in the background and you'll get a notification when it's done.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(green.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.top, 4)
        } else {
            VStack(spacing: 4) {
                Label("Keep UNlicense open", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color(red: 1, green: 0.8, blue: 0.3))
                Text("Please stay on this screen until the app finishes installing. Leaving UNlicense may interrupt the installation process.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(Color(red: 1, green: 0.8, blue: 0.3).opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.top, 4)
        }
    }

    private func iconThumb(_ side: CGFloat) -> some SwiftUI.View {
        Group {
            if let iconPNG, let image = UIImage(data: iconPNG) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(accent.opacity(0.18))
                    .overlay(
                        Image(systemName: "app.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(accent)
                    )
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}
