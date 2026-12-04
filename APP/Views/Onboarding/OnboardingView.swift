import SwiftUI

/// Kick glitch assemble → logo rises → original UnL onboarding (pitch, 3 lists, license mint).
struct OnboardingView: View {
    var onContinue: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    @State private var stage: Stage = .assemble
    @State private var assembleFrame = 0
    @State private var logoAtTop = false
    @State private var chromeBlend: Double = 0
    @State private var copyAppeared = false
    @State private var revealStarted = false
    @State private var displayedCode = ""
    @State private var revealProgress: Double = 0
    @State private var continueEnabled = false
    @State private var scrambleTick = 0

    private let scrambleAlphabet = Array("0123456789ABCDEF")

    /// Discrete GIF-like frames for the glitch assemble (~3.2s at 40ms).
    private let assembleFrameCount = 80
    private let assembleTickMs: Double = 0.04
    private let settleHoldMs: Double = 0.55

    private enum Stage {
        case assemble
        case settled
        case content
    }

    private var steps: [(icon: String, title: String, detail: String)] {
        [
            ("person.crop.circle.badge.checkmark", "onboarding_step_login_title".localized, "onboarding_step_login_detail".localized),
            ("lock.fill", "onboarding_step_store_title".localized, "onboarding_step_store_detail".localized),
            ("cube", "onboarding_step_repo_title".localized, "onboarding_step_repo_detail".localized)
        ]
    }

    private var accent: Color { themeManager.accentColor }

    /// Ease-out so early frames stay chaotic longer (Kick-style).
    private var assembleProgress: CGFloat {
        let t = CGFloat(assembleFrame) / CGFloat(max(assembleFrameCount - 1, 1))
        return 1 - pow(1 - min(max(t, 0), 1), 2.4)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Icon-navy splash (no white fill) → original FlatChrome.
                Color(red: 0.012, green: 0.08, blue: 0.28).ignoresSafeArea()
                ContentCanvasBackground()
                    .environmentObject(themeManager)
                    .ignoresSafeArea()
                    .opacity(chromeBlend)

                RadialGradient(
                    colors: [
                        accent.opacity(0.22 * chromeBlend),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.18),
                    startRadius: 20,
                    endRadius: 280
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                if stage == .content {
                    originalContent
                        .transition(.opacity)
                } else {
                    splashLayer(in: geo.size)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            _ = InstallFingerprintStore.shared
            runKickIntro()
        }
        .onReceive(Timer.publish(every: assembleTickMs, on: .main, in: .common).autoconnect()) { _ in
            if stage == .assemble, assembleFrame < assembleFrameCount - 1 {
                assembleFrame += 1
                if assembleFrame >= assembleFrameCount - 1 {
                    finishAssemble()
                }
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

    // MARK: - Splash (centered glitch → rise)

    private func splashLayer(in size: CGSize) -> some View {
        let logoSize: CGFloat = logoAtTop ? 108 : 132
        let topY: CGFloat = 28 + logoSize / 2
        let centerY = size.height * 0.5
        let y = logoAtTop ? topY : centerY

        return ZStack {
            KickGlitchAssemble(
                size: logoSize,
                cornerRadius: logoAtTop ? 26 : 30,
                progress: stage == .assemble ? assembleProgress : 1,
                tick: assembleFrame
            )
            .position(x: size.width / 2, y: y)
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: - Original onboarding content

    private var originalContent: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 28)

            ZStack {
                Circle()
                    .fill(accent.opacity(0.35))
                    .frame(width: 150, height: 150)
                    .blur(radius: 36)

                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 108, height: 108)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
                    .shadow(color: accent.opacity(0.45), radius: 22, y: 10)
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 10)
            }

            Text("UNlicense")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.white)
                .padding(.top, 22)
                .opacity(copyAppeared ? 1 : 0)
                .offset(y: copyAppeared ? 0 : 10)

            Text("onboarding_pitch_lead".localized)
                .font(.system(size: 15, weight: .regular))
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

            Spacer(minLength: 20)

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
                                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
                            )
                    )
                    .padding(.horizontal, 28)
                    .opacity(revealStarted ? 1 : 0)
                    .blur(radius: continueEnabled ? 0 : max(0, 4.5 * (1 - revealProgress)))
            }

            Spacer(minLength: 18)

            Button {
                SoundEffects.play(.tap)
                UserDefaults.standard.set(true, forKey: OnboardingView.completedKey)
                UserDefaults.standard.set(TabEnum.browse.rawValue, forKey: "initialTab")
                TabRouter.shared.select(.browse)
                onContinue()
            } label: {
                Text("onboarding_continue".localized)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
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
        // Frame timer advances assembleFrame; finishAssemble fires at the last frame.
        assembleFrame = 0
        stage = .assemble
    }

    private func finishAssemble() {
        guard stage == .assemble else { return }
        stage = .settled
        DispatchQueue.main.asyncAfter(deadline: .now() + settleHoldMs) {
            // Push logo up, then hand off to original onboarding chrome.
            withAnimation(.spring(response: 0.78, dampingFraction: 0.88)) {
                logoAtTop = true
                chromeBlend = 1
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) {
                withAnimation(.easeOut(duration: 0.28)) {
                    stage = .content
                }
                withAnimation(.easeOut(duration: 0.45).delay(0.12)) {
                    copyAppeared = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    startLicenseScramble()
                }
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

// MARK: - Detailed Kick-style glitch assemble (frame-by-frame)

private struct KickGlitchAssemble: View {
    let size: CGFloat
    let cornerRadius: CGFloat
    let progress: CGFloat
    let tick: Int

    private let sliceCount = 18
    // App icon palette: electric blue / navy / ice / amber.
    private let electric = Color(red: 0.016, green: 0.486, blue: 0.953) // #047CF3
    private let deepNavy = Color(red: 0.016, green: 0.141, blue: 0.494) // #04247E
    private let midBlue = Color(red: 0.012, green: 0.337, blue: 0.886) // #0356E2
    private let ice = Color(red: 0.529, green: 0.882, blue: 0.969) // #87E1F7
    private let amber = Color(red: 0.992, green: 0.557, blue: 0.020) // #FD8E05

    var body: some View {
        let p = max(0, min(1, progress))
        // Abstract blocks dominate early; logo slices take over mid→late.
        let noiseOpacity = Double(max(0, 1 - p / 0.42))
        let logoReveal = Double(max(0, min(1, (p - 0.12) / 0.78)))
        let sliceChaos = max(0, 1 - p)
        let chroma = max(0, 1 - p) * 1.15

        ZStack {
            // Full-bleed noise field around the logo (Kick first frames).
            Canvas { context, canvasSize in
                drawNoiseField(context: context, size: canvasSize, progress: p, tick: tick)
            }
            .frame(width: size * 2.6, height: size * 1.9)
            .opacity(noiseOpacity)

            // Chromatic ghosts of sliced logo (ice + amber from icon).
            slicedLogo(chaos: sliceChaos, tick: tick, multiply: ice)
                .opacity(0.55 * logoReveal * Double(max(chroma, 0.15)))
                .offset(x: -6 * chroma, y: chroma)
                .blendMode(.screen)

            slicedLogo(chaos: sliceChaos, tick: tick &+ 3, multiply: amber)
                .opacity(0.55 * logoReveal * Double(max(chroma, 0.15)))
                .offset(x: 6 * chroma, y: -chroma)
                .blendMode(.screen)

            // Primary assembling logo slices.
            slicedLogo(chaos: sliceChaos, tick: tick, multiply: nil)
                .opacity(logoReveal)

            // Clean settle on top as progress completes.
            logoImage
                .opacity(Double(max(0, (p - 0.82) / 0.18)))
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }

    private var logoImage: some View {
        Image("AppLogo")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func slicedLogo(chaos: CGFloat, tick: Int, multiply: Color?) -> some View {
        let band = size / CGFloat(sliceCount)
        VStack(spacing: 0) {
            ForEach(0..<sliceCount, id: \.self) { i in
                let seed = hash(tick, i)
                // Alternate row direction + varying magnitude for GIF-like detail.
                let dir: CGFloat = (i % 2 == 0) ? -1 : 1
                let mag = CGFloat((seed % 28) + 6) * chaos
                let yJitter = CGFloat((seed >> 8) % 5) * chaos * 0.6
                sliceStrip(index: i, band: band, multiply: multiply)
                    .offset(x: dir * mag, y: (i % 3 == 0 ? yJitter : -yJitter * 0.5))
                    .opacity(Double(0.55 + 0.45 * (1 - chaos)) + Double((seed % 40)) * 0.002 * Double(chaos))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius * (1 - chaos * 0.4), style: .continuous))
    }

    @ViewBuilder
    private func sliceStrip(index: Int, band: CGFloat, multiply: Color?) -> some View {
        let strip = logoImage
            .frame(width: size, height: size, alignment: .top)
            .offset(y: -CGFloat(index) * band)
            .frame(height: band, alignment: .top)
            .clipped()
        if let multiply {
            strip.colorMultiply(multiply)
        } else {
            strip
        }
    }

    private func drawNoiseField(context: GraphicsContext, size: CGSize, progress: CGFloat, tick: Int) {
        let colors: [Color] = [
            deepNavy,
            midBlue,
            electric.opacity(0.85),
            ice.opacity(0.55),
            amber.opacity(0.65)
        ]
        let count = 42
        for i in 0..<count {
            let h = hash(tick, i &+ 101)
            let h2 = hash(tick &+ 17, i &+ 303)
            // Scatter toward center as progress rises.
            let scatter = 1 - progress
            let homeX = size.width * 0.5 + CGFloat((h % 60) - 30) * 0.4
            let homeY = size.height * 0.5 + CGFloat((h2 % 40) - 20) * 0.35
            let startX = CGFloat(h % Int(max(size.width, 1)))
            let startY = CGFloat(h2 % Int(max(size.height, 1)))
            let x = startX * scatter + homeX * (1 - scatter)
            let y = startY * scatter + homeY * (1 - scatter)
            let w = CGFloat(8 + (h % 90)) * (0.55 + scatter)
            let hh = CGFloat(2 + (h2 % 18)) * (0.5 + scatter * 0.9)
            let color = colors[h % colors.count]
            var rect = context
            rect.opacity = 0.28 + Double(h % 55) / 100.0
            rect.fill(
                Path(CGRect(x: x - w / 2, y: y - hh / 2, width: w, height: hh)),
                with: .color(color)
            )
        }
        // Extra thin scanlines for density.
        for i in 0..<14 {
            let h = hash(tick &+ 9, i &+ 777)
            let y = CGFloat(h % Int(max(size.height, 1)))
            let w = CGFloat(40 + (h % 140))
            let x = CGFloat((h >> 3) % Int(max(size.width, 1)))
            var line = context
            line.opacity = 0.15 + Double(h % 30) / 100.0 * Double(1 - progress)
            line.fill(
                Path(CGRect(x: x, y: y, width: w, height: 1.5)),
                with: .color(electric.opacity(0.75))
            )
        }
    }

    private func hash(_ a: Int, _ b: Int) -> Int {
        var x = UInt64(bitPattern: Int64(a &* 374_761_393 &+ b &* 668_265_263))
        x = (x ^ (x >> 13)) &* 0xC2B2AE3D
        x = x ^ (x >> 16)
        return Int(x & 0x7FFF_FFFF)
    }
}
