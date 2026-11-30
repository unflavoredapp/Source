import SwiftUI

/// Kick-style first launch: glitch logo splash → logo rises → pitch + 3 lists → UnL scramble.
struct OnboardingView: View {
    var onContinue: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    @State private var logoAtTop = false
    @State private var glitchAmount: CGFloat = 1
    @State private var glitchTick = 0
    @State private var copyAppeared = false
    @State private var revealStarted = false
    @State private var displayedCode = ""
    @State private var revealProgress: Double = 0
    @State private var continueEnabled = false
    @State private var scrambleTick = 0

    private let scrambleAlphabet = Array("0123456789ABCDEF")
    private let kickGreen = Color(red: 0.325, green: 0.988, blue: 0.094) // #53FC18

    private var steps: [(icon: String, title: String, detail: String)] {
        [
            ("person.crop.circle.badge.checkmark", "onboarding_step_login_title".localized, "onboarding_step_login_detail".localized),
            ("lock.fill", "onboarding_step_store_title".localized, "onboarding_step_store_detail".localized),
            ("cube", "onboarding_step_repo_title".localized, "onboarding_step_repo_detail".localized)
        ]
    }

    private var accent: Color { themeManager.accentColor }
    private var splashLogoSize: CGFloat { 132 }
    private var dockedLogoSize: CGFloat { 72 }

    var body: some View {
        GeometryReader { geo in
            let logoSize = logoAtTop ? dockedLogoSize : splashLogoSize
            let logoCenterY = logoAtTop
                ? (28 + dockedLogoSize / 2)
                : (geo.size.height * 0.5)

            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()

                // Content sits under the docked logo once the splash settles.
                if logoAtTop {
                    contentColumn
                        .padding(.top, 28 + dockedLogoSize + 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(.opacity)
                }

                KickGlitchLogo(
                    size: logoSize,
                    cornerRadius: logoAtTop ? 18 : 30,
                    accent: logoAtTop ? accent : kickGreen,
                    amount: glitchAmount,
                    tick: glitchTick
                )
                .position(x: geo.size.width / 2, y: logoCenterY)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            _ = InstallFingerprintStore.shared
            runKickIntro()
        }
        .onReceive(Timer.publish(every: 0.045, on: .main, in: .common).autoconnect()) { _ in
            if !logoAtTop, glitchAmount > 0.02 {
                glitchTick &+= 1
            }
            guard revealStarted, !continueEnabled else { return }
            scrambleTick += 1
            displayedCode = scrambledFrame(target: fingerprint.code, progress: revealProgress, tick: scrambleTick)
        }
    }

    static let completedKey = "UnL.onboarding.completed.v2"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    // MARK: - Content (text + 3 lists + license)

    private var contentColumn: some View {
        VStack(spacing: 0) {
            Text("UNlicense")
                .font(.system(size: 32, weight: .black))
                .foregroundStyle(.white)
                .opacity(copyAppeared ? 1 : 0)
                .offset(y: copyAppeared ? 0 : 10)

            Text("onboarding_pitch_lead".localized)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.58))
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .padding(.horizontal, 36)
                .padding(.top, 8)
                .opacity(copyAppeared ? 1 : 0)

            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    pitchStep(
                        number: index + 1,
                        icon: step.icon,
                        title: step.title,
                        detail: step.detail
                    )
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 28)
            .opacity(copyAppeared ? 1 : 0)
            .offset(y: copyAppeared ? 0 : 12)

            Spacer(minLength: 16)

            VStack(spacing: 10) {
                Text("onboarding_minting".localized)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .textCase(.uppercase)
                    .tracking(1.0)
                    .opacity(revealStarted ? 1 : 0)

                Text(displayedCode.isEmpty ? placeholderCode : displayedCode)
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .foregroundStyle(
                        continueEnabled
                            ? accent
                            : Color.white.opacity(0.35 + 0.65 * revealProgress)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(accent.opacity(continueEnabled ? 0.55 : 0.12), lineWidth: 1)
                            )
                    )
                    .padding(.horizontal, 28)
                    .opacity(revealStarted ? 1 : 0)
                    .blur(radius: continueEnabled ? 0 : max(0, 4.5 * (1 - revealProgress)))
            }

            Spacer(minLength: 14)

            Button {
                SoundEffects.play(.tap)
                UserDefaults.standard.set(true, forKey: OnboardingView.completedKey)
                UserDefaults.standard.set(TabEnum.browse.rawValue, forKey: "initialTab")
                TabRouter.shared.select(.browse)
                onContinue()
            } label: {
                Text("onboarding_continue".localized)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(continueEnabled ? Color.black : Color.black.opacity(0.45))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accent.opacity(continueEnabled ? 1 : 0.35))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!continueEnabled)
            .padding(.horizontal, 28)
            .padding(.bottom, 34)
            .opacity(continueEnabled ? 1 : 0.55)
        }
    }

    private var placeholderCode: String {
        String(repeating: "•", count: max(fingerprint.code.count, 14))
    }

    private func pitchStep(number: Int, icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(accent)
                .frame(width: 28, height: 28)
                .padding(.top, 2)

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 42)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text("\(number)) \(title)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Sequence

    private func runKickIntro() {
        // Assemble out of glitch like Kick's ~3s intro GIF.
        withAnimation(.easeOut(duration: 2.4)) {
            glitchAmount = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.55) {
            withAnimation(.spring(response: 0.72, dampingFraction: 0.86)) {
                logoAtTop = true
            }
            withAnimation(.easeOut(duration: 0.45).delay(0.18)) {
                copyAppeared = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                startLicenseScramble()
            }
        }
    }

    private func startLicenseScramble() {
        revealStarted = true
        displayedCode = scrambledFrame(target: fingerprint.code, progress: 0, tick: 0)
        withAnimation(.easeInOut(duration: 1.65)) {
            revealProgress = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
            displayedCode = fingerprint.code
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                continueEnabled = true
            }
        }
    }

    private func scrambledFrame(target: String, progress: Double, tick: Int) -> String {
        let chars = Array(target)
        guard !chars.isEmpty else { return "" }
        let locked = Int((Double(chars.count) * min(max(progress, 0), 1)).rounded(.down))
        return String(chars.enumerated().map { index, ch in
            if index < locked { return ch }
            if ch == "-" { return "-" }
            let pick = (tick * 17 + index * 31) % scrambleAlphabet.count
            return scrambleAlphabet[pick]
        })
    }
}

// MARK: - Kick-style RGB / slice glitch over AppLogo

private struct KickGlitchLogo: View {
    let size: CGFloat
    let cornerRadius: CGFloat
    let accent: Color
    let amount: CGFloat
    let tick: Int

    private let sliceCount = 10

    var body: some View {
        let intensity = max(0, min(1, amount))
        let band = size / CGFloat(sliceCount)
        let jitter = CGFloat((tick % 7) - 3) * intensity

        ZStack {
            // Cyan / neon ghosts (Kick chromatic aberration).
            logoImage
                .colorMultiply(Color(red: 0.25, green: 0.95, blue: 1.0))
                .opacity(0.65 * Double(intensity))
                .offset(x: -5.5 * intensity + jitter * 0.4, y: intensity)
                .blendMode(.screen)

            logoImage
                .colorMultiply(accent)
                .opacity(0.7 * Double(intensity))
                .offset(x: 5.5 * intensity - jitter * 0.4, y: -intensity)
                .blendMode(.screen)

            // Horizontal slice scramble while assembling.
            if intensity > 0.04 {
                VStack(spacing: 0) {
                    ForEach(0..<sliceCount, id: \.self) { i in
                        let seed = (tick &* 13 &+ i &* 37) & 0xFF
                        let shift = CGFloat((seed % 19) - 9) * intensity * 2.1
                        logoImage
                            .frame(width: size, height: size, alignment: .top)
                            .offset(y: -CGFloat(i) * band)
                            .frame(height: band, alignment: .top)
                            .clipped()
                            .offset(x: shift)
                    }
                }
                .frame(width: size, height: size)
                .opacity(Double(0.35 + 0.65 * intensity))
            }

            // Clean logo settles as glitch dies.
            logoImage
                .opacity(1 - Double(intensity) * 0.9)
        }
        .frame(width: size, height: size)
        .animation(.linear(duration: 0.045), value: tick)
    }

    private var logoImage: some View {
        Image("AppLogo")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
