import SwiftUI

/// Flat picture-diagrams for onboarding steps (no photo assets).
enum OnboardingStepKind {
    case login
    case store
    case repo
}

struct OnboardingStepDiagram: View {
    let kind: OnboardingStepKind
    var accent: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
                )

            switch kind {
            case .login:
                LoginDiagram(accent: accent)
            case .store:
                StoreDiagram(accent: accent)
            case .repo:
                RepoDiagram(accent: accent)
            }
        }
        .frame(height: 108)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Apple ID + certificate

private struct LoginDiagram: View {
    var accent: Color

    var body: some View {
        HStack(spacing: 14) {
            diagramTile {
                Image(systemName: "apple.logo")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white)
                Text("ID")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }

            Image(systemName: "plus")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white.opacity(0.35))

            diagramTile {
                Image(systemName: "doc.badge.gearshape.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(accent)
                Text("CERT")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(accent.opacity(0.9))
            }

            Image(systemName: "arrow.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white.opacity(0.35))

            diagramTile {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(accent)
                Text("READY")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - App Store → decrypt → install

private struct StoreDiagram: View {
    var accent: Color

    var body: some View {
        HStack(spacing: 10) {
            diagramTile {
                Image(systemName: "bag.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white)
                Text("STORE")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }

            flowArrow

            diagramTile {
                ZStack {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.35))
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(accent)
                        .offset(x: 10, y: -8)
                }
                Text("DECRYPT")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
            }

            flowArrow

            diagramTile {
                Image(systemName: "iphone")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(accent)
                Text("INSTALL")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - Repo → sign → OTA / native

private struct RepoDiagram: View {
    var accent: Color

    var body: some View {
        HStack(spacing: 8) {
            diagramTile {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white)
                Text("REPO")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }

            flowArrow

            diagramTile {
                Image(systemName: "signature")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(accent)
                Text("SIGN")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
            }

            flowArrow

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    miniBadge(title: "OTA", systemImage: "wifi")
                    miniBadge(title: "NATIVE", systemImage: "cable.connector")
                }
                Text("INSTALL")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(minWidth: 96)
        }
        .padding(.horizontal, 10)
    }

    private func miniBadge(title: String, systemImage: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.system(size: 9, weight: .bold))
            Text(title)
                .font(.system(size: 8, weight: .bold, design: .rounded))
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(accent.opacity(0.16))
                .overlay(Capsule().strokeBorder(accent.opacity(0.35), lineWidth: 0.5))
        )
    }
}

// MARK: - Shared tiles

private func diagramTile<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 6) {
        content()
    }
    .frame(width: 64, height: 64)
    .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.black.opacity(0.35))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
            )
    )
}

private var flowArrow: some View {
    Image(systemName: "chevron.right")
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(.white.opacity(0.3))
}
