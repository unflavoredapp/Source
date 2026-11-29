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

    private var steps: [(icon: String, title: String, detail: String)] {
        [
            ("person.crop.circle.badge.checkmark", "onboarding_step_login_title".localized, "onboarding_step_login_detail".localized),
            ("lock.fill", "onboarding_step_store_title".localized, "onboarding_step_store_detail".localized),
            ("cube", "onboarding_step_repo_title".localized, "onboarding_step_repo_detail".localized)
        ]
    }

    var body: some View {
        ZStack {
            FlatChrome.canvas.ignoresSafeArea()

            RadialGradient(
                colors: [
                    themeManager.accentColor.opacity(0.22),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.18),
                startRadius: 20,
                endRadius: 280
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                Spacer(minLength: 28)

                // Real UNlicense.app icon with soft accent bloom.
                ZStack {
                    Circle()
                        .fill(themeManager.accentColor.opacity(0.35))
                        .frame(width: 150, height: 150)
                        .blur(radius: 36)
                        .opacity(iconAppeared ? 1 : 0)

                    Image("AppLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 108, height: 108)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                        )
                        .shadow(color: themeManager.accentColor.opacity(0.45), radius: 22, y: 10)
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 10)
                }
                .scaleEffect(iconAppeared ? 1 : 0.86)
                .opacity(iconAppeared ? 1 : 0)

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
                                ? themeManager.accentColor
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
                                .fill(themeManager.accentColor.opacity(continueEnabled ? 1 : 0.35))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!continueEnabled)
                .padding(.horizontal, 28)
                .padding(.bottom, 34)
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

    private func pitchStep(number: Int, icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(themeManager.accentColor)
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

    private func runIntro() {
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
            iconAppeared = true
        }
        withAnimation(.easeOut(duration: 0.45).delay(0.22)) {
            copyAppeared = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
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
