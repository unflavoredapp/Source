import SwiftUI

/// First-launch intro — Kick-style dark / electric-green carousel with UNlicense pitch + UnL mint.
struct OnboardingView: View {
    var onContinue: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    @State private var page = 0
    @State private var revealStarted = false
    @State private var displayedCode = ""
    @State private var revealProgress: Double = 0
    @State private var continueEnabled = false
    @State private var scrambleTick = 0
    @State private var heroAppeared = false

    private let scrambleAlphabet = Array("0123456789ABCDEF")
    private let lastPage = 4

    /// Kick-tight CTA radius / display weight feel, using the app accent.
    private var kickGreen: Color { themeManager.accentColor }
    private var canvas: Color { Color(red: 0.055, green: 0.055, blue: 0.063) } // #0E0E10

    private var pages: [(eyebrow: String, title: String, detail: String, icon: String)] {
        [
            (
                "WELCOME",
                "Decrypt. Sign.\nInstall.",
                "onboarding_pitch_lead".localized,
                "AppLogo"
            ),
            (
                "01",
                "onboarding_step_login_title".localized,
                "onboarding_step_login_detail".localized,
                "person.crop.circle.badge.checkmark"
            ),
            (
                "02",
                "onboarding_step_store_title".localized,
                "onboarding_step_store_detail".localized,
                "lock.fill"
            ),
            (
                "03",
                "onboarding_step_repo_title".localized,
                "onboarding_step_repo_detail".localized,
                "cube"
            ),
            (
                "UNL",
                "Your install license",
                "onboarding_minting".localized,
                "key.fill"
            )
        ]
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()

            RadialGradient(
                colors: [kickGreen.opacity(0.18), .clear],
                center: UnitPoint(x: 0.15, y: 0.08),
                startRadius: 10,
                endRadius: 340
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                TabView(selection: $page) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        pageView(index)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.easeInOut(duration: 0.28), value: page)

                pageDots
                    .padding(.bottom, 18)

                primaryButton
                    .padding(.horizontal, 22)
                    .padding(.bottom, 34)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            _ = InstallFingerprintStore.shared
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                heroAppeared = true
            }
        }
        .onChangeCompat(of: page) { newPage in
            if newPage == lastPage { startMintReveal() }
        }
        .onReceive(Timer.publish(every: 0.04, on: .main, in: .common).autoconnect()) { _ in
            guard page == lastPage, revealStarted, !continueEnabled else { return }
            scrambleTick += 1
            displayedCode = scrambledFrame(target: fingerprint.code, progress: revealProgress, tick: scrambleTick)
        }
    }

    static let completedKey = "UnL.onboarding.completed.v1"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    // MARK: - Pages

    @ViewBuilder
    private func pageView(_ index: Int) -> some View {
        let item = pages[index]
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                brandChip
                Spacer()
                Text(item.eyebrow)
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .kerning(1.6)
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.top, 18)

            Spacer(minLength: 24)

            if index == 0 {
                heroMark
                    .padding(.bottom, 28)
            } else if index == lastPage {
                mintCard
                    .padding(.bottom, 28)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(kickGreen.opacity(0.14))
                        .frame(width: 72, height: 72)
                    Image(systemName: item.icon)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(kickGreen)
                }
                .padding(.bottom, 28)
            }

            Text(item.title)
                .font(.system(size: 34, weight: .black))
                .foregroundStyle(.white)
                .lineSpacing(-2)
                .fixedSize(horizontal: false, vertical: true)

            Text(item.detail)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(0.58))
                .padding(.top, 12)
                .fixedSize(horizontal: false, vertical: true)

            if index == 0 {
                featureStrip
                    .padding(.top, 28)
            }

            Spacer(minLength: 20)
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var brandChip: some View {
        HStack(spacing: 8) {
            Image("AppLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text("UNlicense")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
        }
    }

    private var heroMark: some View {
        ZStack {
            Circle()
                .fill(kickGreen.opacity(0.28))
                .frame(width: 148, height: 148)
                .blur(radius: 28)
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 112, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                )
                .shadow(color: kickGreen.opacity(0.45), radius: 22, y: 10)
        }
        .scaleEffect(heroAppeared ? 1 : 0.88)
        .opacity(heroAppeared ? 1 : 0)
    }

    private var featureStrip: some View {
        VStack(alignment: .leading, spacing: 14) {
            miniRow(icon: "person.crop.circle.badge.checkmark", text: "onboarding_step_login_title".localized)
            miniRow(icon: "lock.fill", text: "onboarding_step_store_title".localized)
            miniRow(icon: "cube", text: "onboarding_step_repo_title".localized)
        }
    }

    private func miniRow(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(kickGreen)
                .frame(width: 22)
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
            Spacer(minLength: 0)
        }
    }

    private var mintCard: some View {
        VStack(spacing: 10) {
            Text(displayedCode.isEmpty ? placeholderCode : displayedCode)
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundStyle(continueEnabled ? kickGreen : Color.white.opacity(0.35 + 0.65 * revealProgress))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(kickGreen.opacity(continueEnabled ? 0.55 : 0.18), lineWidth: 1)
                        )
                )
                .blur(radius: continueEnabled ? 0 : max(0, 4.5 * (1 - revealProgress)))
        }
        .opacity(revealStarted ? 1 : 0.35)
    }

    private var pageDots: some View {
        HStack(spacing: 7) {
            ForEach(0..<pages.count, id: \.self) { i in
                Capsule()
                    .fill(i == page ? kickGreen : Color.white.opacity(0.22))
                    .frame(width: i == page ? 22 : 7, height: 7)
                    .animation(.easeInOut(duration: 0.22), value: page)
            }
        }
    }

    private var primaryButton: some View {
        Button {
            SoundEffects.play(.tap)
            if page < lastPage {
                withAnimation(.easeInOut(duration: 0.28)) { page += 1 }
                return
            }
            guard continueEnabled else { return }
            UserDefaults.standard.set(true, forKey: OnboardingView.completedKey)
            UserDefaults.standard.set(TabEnum.browse.rawValue, forKey: "initialTab")
            TabRouter.shared.select(.browse)
            onContinue()
        } label: {
            Text(page < lastPage ? "Next" : "onboarding_continue".localized)
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(page < lastPage || continueEnabled ? Color.black : Color.black.opacity(0.45))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(kickGreen.opacity(page < lastPage || continueEnabled ? 1 : 0.35))
                )
        }
        .buttonStyle(.plain)
        .disabled(page == lastPage && !continueEnabled)
    }

    // MARK: - UnL mint

    private var placeholderCode: String {
        String(repeating: "•", count: max(fingerprint.code.count, 14))
    }

    private func startMintReveal() {
        guard !revealStarted else { return }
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
