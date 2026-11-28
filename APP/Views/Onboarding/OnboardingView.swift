import SwiftUI

/// First-launch onboarding: brand, pitch, animated UnL mint reveal → Search tab.
struct OnboardingView: View {
    var onContinue: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    @State private var iconAppeared = false
    @State private var copyAppeared = false
    @State private var revealStarted = false
    @State private var displayedCode = ""
    @State private var revealProgress: Double = 0
    @State private var continueEnabled = false
    @State private var scrambleTick = 0

    private let scrambleAlphabet = Array("0123456789ABCDEF")

    var body: some View {
        ZStack {
            FlatChrome.canvas.ignoresSafeArea()

            // Soft atmosphere — not a flat slab.
            RadialGradient(
                colors: [
                    themeManager.accentColor.opacity(0.18),
                    Color.clear
                ],
                center: .top,
                startRadius: 40,
                endRadius: 420
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer(minLength: 40)

                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 112, height: 112)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                    .scaleEffect(iconAppeared ? 1 : 0.82)
                    .opacity(iconAppeared ? 1 : 0)

                Text("UNlicense")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.top, 24)
                    .opacity(copyAppeared ? 1 : 0)
                    .offset(y: copyAppeared ? 0 : 12)

                Text("onboarding_pitch_lead".localized)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 10)
                    .opacity(copyAppeared ? 1 : 0)

                VStack(alignment: .leading, spacing: 14) {
                    pitchStep(
                        icon: "person.crop.circle.badge.checkmark",
                        title: "onboarding_step_login_title".localized,
                        detail: "onboarding_step_login_detail".localized
                    )
                    pitchStep(
                        icon: "lock.open.fill",
                        title: "onboarding_step_store_title".localized,
                        detail: "onboarding_step_store_detail".localized
                    )
                    pitchStep(
                        icon: "shippingbox.fill",
                        title: "onboarding_step_repo_title".localized,
                        detail: "onboarding_step_repo_detail".localized
                    )
                }
                .padding(.horizontal, 32)
                .padding(.top, 22)
                .opacity(copyAppeared ? 1 : 0)
                .offset(y: copyAppeared ? 0 : 10)

                Spacer(minLength: 24)

                VStack(spacing: 10) {
                    Text("onboarding_minting".localized)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.8)
                        .opacity(revealStarted ? 1 : 0)

                    Text(displayedCode.isEmpty ? placeholderCode : displayedCode)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .foregroundStyle(
                            continueEnabled
                                ? themeManager.accentColor
                                : Color.white.opacity(0.35 + 0.65 * revealProgress)
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(FlatChrome.elevated.opacity(0.9))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
                                )
                        )
                        .padding(.horizontal, 28)
                        .opacity(revealStarted ? 1 : 0)
                        .blur(radius: continueEnabled ? 0 : max(0, 4.5 * (1 - revealProgress)))
                }

                Spacer(minLength: 24)

                Button {
                    SoundEffects.play(.tap)
                    UserDefaults.standard.set(true, forKey: OnboardingView.completedKey)
                    UserDefaults.standard.set(TabEnum.search.rawValue, forKey: "initialTab")
                    TabRouter.shared.select(.search)
                    onContinue()
                } label: {
                    Text("onboarding_continue".localized)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(themeManager.accentColor.opacity(continueEnabled ? 1 : 0.35))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!continueEnabled)
                .padding(.horizontal, 28)
                .padding(.bottom, 36)
                .opacity(continueEnabled ? 1 : 0.55)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            _ = InstallFingerprintStore.shared
            runIntro()
        }
        .onReceive(Timer.publish(every: 0.04, on: .main, in: .common).autoconnect()) { _ in
            guard revealStarted, !continueEnabled else { return }
            scrambleTick += 1
            displayedCode = scrambledFrame(target: fingerprint.code, progress: revealProgress, tick: scrambleTick)
        }
    }

    static let completedKey = "UnL.onboarding.completed.v1"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    private var placeholderCode: String {
        String(repeating: "•", count: max(fingerprint.code.count, 14))
    }

    private func pitchStep(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(themeManager.accentColor)
                .frame(width: 28, height: 28)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.white.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func runIntro() {
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
            iconAppeared = true
        }
        withAnimation(.easeOut(duration: 0.45).delay(0.22)) {
            copyAppeared = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            revealStarted = true
            displayedCode = scrambledFrame(target: fingerprint.code, progress: 0, tick: 0)
            // Decrypt reveal: scramble clears into the minted UnL code.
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
    }

    /// Scramble → clear: left side locks to real UnL chars as progress rises.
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
