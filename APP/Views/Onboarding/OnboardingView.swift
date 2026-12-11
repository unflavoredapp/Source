//
//  OnboardingView.swift
//  SIPA / msign
//
//  Onboarding flow with hardware fingerprint auto-detect + guest-mode setup.
//
//  Phases:
//    1. detecting     — reserved (first launch skips straight to welcome)
//    2a. autoDetected — backend recognised this hardware → recover existing MDID
//    2b. welcome      — app icon glitches into center → bounces to top → features
//    3. registering   — local guest identity confirm
//    4. success       — registered as a guest. User can use the app fully now.
//    5. error         — registration failed
//
//  GUEST ACCOUNT MODEL:
//  Every device gets an MDID (MS-XXXXXX-XX) at first launch. That MDID is
//  the user's guest identity — no email, no username, no password. They
//  can use every feature of the app immediately. If they later want to
//  post on the forum or sync across devices, they tap "Link forum account"
//  which opens msign.party/register.php?mdid=... — the existing custom
//  register page captures the MDID and binds it to a new forum username.
//
//  ASSETS REQUIRED IN BUNDLE:
//    msign_logo.jpg  — the MS / DELvEK split image (1024x1024)
//    msign_anim.mp4  — the looping animation (476x464)
//

import SwiftUI
import UIKit
import AVKit
import AVFoundation

// MARK: - Phase

private enum OnboardingPhase: Equatable {
    case detecting
    case autoDetected
    case welcome
    case registering
    case success
    case error
}

// MARK: - Looping video player (AVPlayer wrapper for SwiftUI)

struct LoopingVideoPlayer: UIViewRepresentable {
    let resource: String
    let ext:      String
    var muted:    Bool = true

    func makeUIView(context: Context) -> UIView {
        let view = LoopingPlayerUIView()
        view.configure(resource: resource, ext: ext, muted: muted)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

private final class LoopingPlayerUIView: UIView {
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private let playerLayer = AVPlayerLayer()

    override class var layerClass: AnyClass { CALayer.self }

    func configure(resource: String, ext: String, muted: Bool) {
        guard let url = Bundle.main.url(forResource: resource, withExtension: ext) else {
            print("⚠️ [LoopingVideoPlayer] Missing bundle resource: \(resource).\(ext)")
            return
        }
        let item    = AVPlayerItem(url: url)
        let queue   = AVQueuePlayer()
        let looper  = AVPlayerLooper(player: queue, templateItem: item)
        queue.isMuted = muted
        queue.actionAtItemEnd = .none

        playerLayer.player       = queue
        playerLayer.videoGravity = .resizeAspectFill
        layer.addSublayer(playerLayer)
        backgroundColor = .clear

        self.player = queue
        self.looper = looper
        queue.play()

        // Resume if interrupted (e.g. backgrounded then foregrounded)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(resumePlayback),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    @objc private func resumePlayback() { player?.play() }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
    }

    deinit { NotificationCenter.default.removeObserver(self) }
}

// MARK: - OnboardingView

struct OnboardingView: View {
    /// App entry dismisses onboarding via this callback (same UX as `isPresented = false`).
    var onContinue: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    @AppStorage("appTintColorHex") var appTintColorHex = "FF9500"
    @Environment(\.colorScheme) var colorScheme

    @State private var phase: OnboardingPhase = .detecting

    // Auto-detect
    @State private var detectedAVXID:     String? = nil
    @State private var detectedTierEmoji: String  = ""
    @State private var deviceDescription: String  = ""

    // Returning-user profile (optional — kept for exact UI parity)
    @State private var returningUsername:    String? = nil
    @State private var returningAvatarURL:   String? = nil
    @State private var returningGroupTitle:  String? = nil
    @State private var returningPostnum:     Int     = 0
    @State private var returningRegdate:     String? = nil
    @State private var isLoadingProfile:     Bool    = false

    // Track how many times this user has come back (incremented on each auto-detect)
    @AppStorage("ms.return_visit_count") private var returnVisitCount: Int = 0

    // Error / retry
    @State private var errorMessage         = ""
    @State private var registrationAttempts = 0

    // Confetti
    @State private var confettiPieces: [ConfettiPiece] = []

    // Dot animation
    @State private var dotPhase: Int = 0
    @State private var dotTimer: Timer?

    // Pulse for the device-scan icon
    @State private var fpIconScale: CGFloat = 1.0

    // Welcome intro choreography — glitch center → bounce top → features → CTA
    @State private var logoOpacity: Double = 0
    @State private var logoScale: CGFloat = 0.72
    @State private var logoVerticalBias: CGFloat = 0.50   // 0.5 = dead center, ~0.16 = top
    @State private var logoGlitchSplit: CGFloat = 0
    @State private var logoGlitchJitter: CGSize = .zero
    @State private var logoGlitchFlash: Double = 0
    @State private var featureVisible: [Bool] = [false, false, false]
    @State private var footerOpacity: Double = 0
    @State private var buttonScale: CGFloat = 0.92
    @State private var buttonOpacity: Double = 0
    @State private var welcomeIntroRunning = false

    private let maxRetries = 3
    private let welcomeLogoSize: CGFloat = 148
    private let welcomeTopBias: CGFloat = 0.18

    /// Bumped so existing installs see this guest-mode onboarding once.
    static let completedKey = "MSign.onboarding.completed.v2"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    var accent: Color { themeManager.accentColor }

    /// Effective DBID — from InstallFingerprintStore (DB License / DEVICE PASS).
    var effectiveMDID: String {
        let code = detectedAVXID ?? fingerprint.code
        return code.isEmpty ? fingerprint.code : code
    }

    private var hasAnimResource: Bool {
        Bundle.main.url(forResource: "msign_anim", withExtension: "mp4") != nil
    }

    // MARK: Body

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Group {
                switch phase {
                case .detecting:    detectingScreen
                case .autoDetected: autoDetectedScreen
                case .welcome:      welcomeScreen
                case .registering:  loadingScreen
                case .success:      successScreen
                case .error:        errorScreen
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: phase)
        }
        .onAppear { startDetection() }
        .onDisappear { dotTimer?.invalidate() }
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - 1. Detecting Screen
    // ═══════════════════════════════════════════════════════════════════

    var detectingScreen: some View {
        VStack(spacing: 32) {
            Spacer()

            // Animated fingerprint icon
            ZStack {
                Circle().fill(accent.opacity(0.10)).frame(width: 110, height: 110)
                Circle().strokeBorder(accent.opacity(0.25), lineWidth: 1.5).frame(width: 110, height: 110)
                Image(systemName: "touchid")
                    .font(.system(size: 54, weight: .ultraLight))
                    .foregroundColor(accent)
                    .scaleEffect(fpIconScale)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                            fpIconScale = 1.12
                        }
                    }
            }

            VStack(spacing: 10) {
                Text("Scanning your device")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.white)

                Text(deviceDescription.isEmpty ? "Reading hardware identifiers…" : deviceDescription)
                    .font(.system(size: 13))
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 48)
                    .animation(.easeInOut(duration: 0.3), value: deviceDescription)
            }

            // Animated dot indicator
            HStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(i == dotPhase ? accent : Color.gray.opacity(0.3))
                        .frame(width: 8, height: 8)
                        .scaleEffect(i == dotPhase ? 1.4 : 1.0)
                        .animation(.easeInOut(duration: 0.35), value: dotPhase)
                }
            }

            Spacer()

            Text("\(AirShareBrand.domain) | \(AirShareBrand.maker)")
                .font(.system(size: 12)).foregroundColor(.gray.opacity(0.5))
                .padding(.bottom, 40)
        }
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - 2a. Auto-Detected Screen
    // ═══════════════════════════════════════════════════════════════════

    var autoDetectedScreen: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer().frame(height: 50)

                // ── Header: avatar + username + welcome ─────────────────
                avatarHeader
                    .padding(.bottom, 22)

                Text(welcomeHeading)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 6)

                Text(welcomeSubtitle)
                    .font(.system(size: 15))
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)

                // ── Donate nudge after 3+ visits ────────────────────────
                if returnVisitCount >= 3 {
                    donateNudge
                        .padding(.horizontal, 28)
                        .padding(.bottom, 22)
                }

                // ── Device info card (avatar/icon left, MDID + specs right)
                deviceInfoCard
                    .padding(.horizontal, 28)
                    .padding(.bottom, 24)

                // ── Restore status rows ─────────────────────────────────
                VStack(spacing: 14) {
                    AutoDetectRow(icon: "clock.arrow.circlepath", color: .green,
                                  text: "Your signing history has been restored")
                    AutoDetectRow(icon: "arrow.down.app.fill",    color: .blue,
                                  text: "Signed apps ready in Library tab")
                    AutoDetectRow(icon: "lock.shield.fill",       color: .orange,
                                  text: "Same certificate, seamless access")
                }
                .padding(.horizontal, 36)
                .padding(.bottom, 32)

                // ── Primary CTA ─────────────────────────────────────────
                Button(action: confirmAutoDetect) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.right.circle.fill").font(.system(size: 18))
                        Text("Continue").font(.system(size: 18, weight: .semibold))
                    }
                    .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 56)
                    .background(LinearGradient(colors: [.green, .green.opacity(0.8)],
                                              startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .padding(.horizontal, 32).padding(.bottom, 14)

                Button(action: proceedAsNew) {
                    Text("Use a different account")
                        .font(.system(size: 14)).foregroundColor(.gray)
                }
                .padding(.bottom, 40)
            }
        }
    }

    // MARK: - Auto-detect subviews

    /// Resolve a MyBB avatar path to a fully-qualified URL.
    /// MyBB returns either an absolute URL (Gravatar etc.) or a path
    /// like "uploads/avatars/avatar_123.gif" / "./uploads/avatars/..."
    /// / "/images/default_avatar.png". We normalise all of those.
    ///
    /// Empty/whitespace avatar (the user hasn't uploaded one) falls back
    /// to the brand logo at /logo.png on whatever server is currently
    /// selected, so the welcome-back UI always renders a real image
    /// instead of the bare green circle placeholder.
    private func resolveAvatarURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = AirShareBrand.siteURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if s.isEmpty {
            return URL(string: "\(base)/logo.png")
        }
        if s.hasPrefix("http://") || s.hasPrefix("https://") {
            return URL(string: s)
        }
        // Strip MyBB's leading "./" (relative-to-bburl) — Apple's URL parser
        // doesn't normalise "/./" the way browsers do.
        if s.hasPrefix("./") { s = String(s.dropFirst(2)) }
        if s.hasPrefix("/")  { s = String(s.dropFirst())  }
        return URL(string: "\(base)/\(s)")
    }

    /// Big avatar with a green check overlay.
    @ViewBuilder
    private var avatarHeader: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.10))
                    .frame(width: 124, height: 124)
                Circle()
                    .strokeBorder(Color.green.opacity(0.3), lineWidth: 1.5)
                    .frame(width: 124, height: 124)

                // resolveAvatarURL now handles nil/empty by falling back
                // to /logo.png — so we always have a URL to render once the
                // returning-user profile fetch has resolved (success or empty).
                // Only branch off the placeholder-only path if the fetch
                // hasn't run yet (returningAvatarURL is the initial nil).
                if let url = resolveAvatarURL(returningAvatarURL ?? "") {
                    // AsyncImage stands in for SDWebImageSwiftUI WebImage — same layout.
                    ZStack {
                        placeholderAvatar
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            default:
                                Color.clear
                            }
                        }
                        .frame(width: 110, height: 110)
                        .clipShape(Circle())
                    }
                } else if isLoadingProfile {
                    ProgressView().tint(.green)
                        .frame(width: 110, height: 110)
                } else {
                    placeholderAvatar
                }
            }

            // Small check overlay in bottom-right
            ZStack {
                Circle().fill(Color.black).frame(width: 36, height: 36)
                Circle().fill(Color.green).frame(width: 30, height: 30)
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(.white)
            }
            .offset(x: 4, y: 4)
        }
    }

    private var placeholderAvatar: some View {
        ZStack {
            Circle().fill(Color.green.opacity(0.20)).frame(width: 110, height: 110)
            Image(systemName: "person.fill")
                .font(.system(size: 50, weight: .semibold))
                .foregroundColor(.green.opacity(0.6))
        }
    }

    /// Heading text — personalised with username if available.
    private var welcomeHeading: String {
        if let u = returningUsername, !u.isEmpty { return "Welcome back, \(u)!" }
        return "Welcome back!"
    }

    /// Subtitle — varies by visit count.
    private var welcomeSubtitle: String {
        switch returnVisitCount {
        case 0, 1: return "We recognise this device."
        case 2:    return "Good to see you again."
        case 3, 4: return "Always great to have you back."
        case 5...9:return "You're becoming a regular — thank you!"
        default:   return "You're a true DELvEK veteran. Thank you for sticking with us."
        }
    }

    /// Donate nudge that appears after 3+ visits.
    @ViewBuilder
    private var donateNudge: some View {
        let url = AirShareBrand.siteURL.appendingPathComponent("donate.php")
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "heart.fill").foregroundColor(.pink)
                Text("Enjoying \(AirShareBrand.displayName)?")
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
            }
            Text("\(AirShareBrand.displayName) is run by one person and funded by personal time. If it's saved you a few dollars on apps, consider tossing a coffee back.")
                .font(.system(size: 12))
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)

            Link(destination: url) {
                HStack(spacing: 6) {
                    Image(systemName: "heart.circle.fill")
                    Text("Donate to \(AirShareBrand.displayName)").font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(LinearGradient(colors: [.pink, .pink.opacity(0.7)],
                                          startPoint: .leading, endPoint: .trailing))
                .clipShape(Capsule())
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.pink.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.pink.opacity(0.25), lineWidth: 1))
        )
    }

    /// Device info card — left side: device icon, right side: MDID + specs + auto-detected pill
    @ViewBuilder
    private var deviceInfoCard: some View {
        HStack(alignment: .center, spacing: 14) {
            // Left: device icon
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(accent.opacity(0.10))
                    .frame(width: 56, height: 56)
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 30, weight: .light))
                    .foregroundColor(accent)
            }

            // Right: MDID + auto-detected pill + device specs
            VStack(alignment: .leading, spacing: 6) {
                Text(effectiveMDID)
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .tracking(2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text("Auto-detected")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.green)
                    if returnVisitCount > 1 {
                        Text("·")
                            .font(.system(size: 11)).foregroundColor(.gray)
                        Text("\(returnVisitCount) visits")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.gray)
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundColor(.gray.opacity(0.7))
                    Text(deviceDescription)
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }

                if let group = returningGroupTitle {
                    HStack(spacing: 5) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 10))
                            .foregroundColor(groupColor(for: group))
                        Text(group)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(groupColor(for: group))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.green.opacity(0.20), lineWidth: 1))
        )
    }

    /// Color a usergroup pill should be tinted with.
    private func groupColor(for group: String) -> Color {
        let g = group.lowercased()
        if g.contains("admin") || g.contains("super") { return .red }
        if g.contains("mod")                          { return .purple }
        if g.contains("vip") || g.contains("premium") { return Color(red: 1.0, green: 0.84, blue: 0.0) }
        if g.contains("banned")                       { return .gray }
        return .green
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - 2b. Welcome Screen — icon glitch → top bounce → features
    // ═══════════════════════════════════════════════════════════════════

    private var welcomeFeatures: [(icon: String, title: String, subtitle: String)] {
        [
            ("lock.open.fill", "Decrypt apps", "FairPlay + Store versions, on-device or worker"),
            ("arrow.down.app.fill", "Sign + Install", "Full app features, no account required"),
            ("touchid", "\(AirShareBrand.deviceIdLabel) · \(AirShareBrand.licenseName)", "Device identity with no email or password")
        ]
    }

    var welcomeScreen: some View {
        GeometryReader { geo in
            let midX = geo.size.width * 0.5
            let logoY = geo.size.height * logoVerticalBias
            let contentTop = geo.size.height * welcomeTopBias + welcomeLogoSize * 0.55 + 28

            ZStack {
                // Scanline flash during glitch
                if logoGlitchFlash > 0.02 {
                    Color.white.opacity(logoGlitchFlash * 0.08)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                // Features + footer live under the settled logo
                VStack(spacing: 0) {
                    Color.clear.frame(height: max(0, contentTop))

                    VStack(spacing: 22) {
                        ForEach(Array(welcomeFeatures.enumerated()), id: \.offset) { index, item in
                            FeatureRow(
                                icon: item.icon,
                                title: item.title,
                                subtitle: item.subtitle,
                                accent: accent
                            )
                            .opacity(featureVisible[index] ? 1 : 0)
                            .offset(y: featureVisible[index] ? 0 : 28)
                        }
                    }
                    .padding(.horizontal, 36)

                    Spacer(minLength: 16)

                    VStack(spacing: 16) {
                        VStack(spacing: 4) {
                            Text("\(AirShareBrand.delvekDomain) | Trusted Daily for Sideloaders")
                                .font(.system(size: 13)).foregroundColor(.gray)
                            HStack(spacing: 4) {
                                Text("connect with us at").foregroundColor(.gray)
                                Link(AirShareBrand.domain, destination: AirShareBrand.siteURL)
                                    .foregroundColor(accent)
                                Text("|").foregroundColor(.gray)
                                Link(AirShareBrand.delvekDomain, destination: AirShareBrand.delvekURL)
                                    .foregroundColor(accent)
                            }
                            .font(.system(size: 13, weight: .semibold))
                        }
                        .opacity(footerOpacity)

                        Button(action: handleGetStarted) {
                            HStack(spacing: 8) {
                                Text("Continue")
                                    .font(.system(size: 18, weight: .semibold))
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(
                                LinearGradient(
                                    colors: [accent, accent.opacity(0.8)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                        .scaleEffect(buttonScale)
                        .opacity(buttonOpacity)
                        .padding(.horizontal, 32)
                    }
                    .padding(.bottom, 36)
                }

                // App icon — free-floating so it can glitch in the center then bounce up.
                welcomeBrandMark
                    .frame(width: welcomeLogoSize, height: welcomeLogoSize)
                    .scaleEffect(logoScale)
                    .opacity(logoOpacity)
                    .offset(x: logoGlitchJitter.width, y: logoGlitchJitter.height)
                    .position(x: midX, y: logoY)
                    .allowsHitTesting(false)
            }
        }
    }

    /// App mark with RGB-split glitch layers during the center intro.
    @ViewBuilder
    private var welcomeBrandMark: some View {
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        ZStack {
            if logoGlitchSplit > 0.5 {
                welcomeBrandImage
                    .opacity(0.55)
                    .colorMultiply(Color(red: 1, green: 0.15, blue: 0.25))
                    .offset(x: -logoGlitchSplit, y: logoGlitchSplit * 0.15)
                    .blendMode(.screen)
                welcomeBrandImage
                    .opacity(0.55)
                    .colorMultiply(Color(red: 0.15, green: 0.85, blue: 1))
                    .offset(x: logoGlitchSplit, y: -logoGlitchSplit * 0.12)
                    .blendMode(.screen)
            }

            welcomeBrandImage
                .clipShape(shape)
                .overlay(shape.strokeBorder(accent.opacity(0.35), lineWidth: 1))
                .shadow(color: accent.opacity(logoOpacity * 0.45), radius: 22, x: 0, y: 8)
        }
    }

    @ViewBuilder
    private var welcomeBrandImage: some View {
        if UIImage(named: "AppLogo") != nil {
            Image("AppLogo")
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else if let img = UIImage(named: "msign_logo") {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                accent.opacity(0.2)
                Image(systemName: "app.fill")
                    .font(.system(size: 64, weight: .bold))
                    .foregroundColor(accent)
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - 3. Loading Screen
    // ═══════════════════════════════════════════════════════════════════

    var loadingScreen: some View {
        VStack(spacing: 24) {
            ProgressView().scaleEffect(1.5).tint(accent)
            Text("Setting up your guest account…")
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(.white.opacity(0.8))
            Text(effectiveMDID)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundColor(accent.opacity(0.8))
                .tracking(2)
        }
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - 4. Success Screen — uses msign_anim.mp4
    // ═══════════════════════════════════════════════════════════════════

    var successScreen: some View {
        ZStack {
            // Confetti
            ForEach(confettiPieces) { piece in
                Circle()
                    .fill(piece.color)
                    .frame(width: 10, height: 10)
                    .scaleEffect(piece.scale)
                    .position(x: piece.x, y: piece.y)
            }

            VStack(spacing: 24) {
                Spacer().frame(height: 30)

                // ── Looping animation (falls back to msign_logo if mp4 missing) ─
                ZStack {
                    Group {
                        if hasAnimResource {
                            LoopingVideoPlayer(resource: "msign_anim", ext: "mp4")
                        } else if let img = UIImage(named: "msign_logo") {
                            Image(uiImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 72, weight: .bold))
                                .foregroundColor(accent)
                        }
                    }
                    .frame(width: 180, height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .strokeBorder(accent.opacity(0.3), lineWidth: 1)
                    )
                    .shadow(color: accent.opacity(0.5), radius: 24, x: 0, y: 8)
                }

                // MDID + Registered pill
                VStack(spacing: 10) {
                    Text(effectiveMDID)
                        .font(.system(size: 18, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white).tracking(2)

                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(accent)
                        Text("Account ready")
                            .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
                }

                Text("You're all set!")
                    .font(.system(size: 30, weight: .bold)).foregroundColor(.white)

                Text("Your identity is stored on this device and restores automatically if you reinstall.")
                    .font(.system(size: 13)).foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 32)

                Spacer(minLength: 12)

                mdidWhyCard
                    .padding(.horizontal, 28)

                Spacer(minLength: 12)

                VStack(spacing: 16) {
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            Text("Made by").foregroundColor(.gray)
                            Text(AirShareBrand.maker).foregroundColor(.white)
                        }.font(.system(size: 13))
                        HStack(spacing: 6) {
                            Text("Trusted by").font(.system(size: 12)).foregroundColor(.gray)
                            Link(AirShareBrand.delvekDomain, destination: AirShareBrand.delvekURL)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(accent)
                        }
                    }

                    Button(action: dismissOnboarding) {
                        HStack(spacing: 8) {
                            Text("Continue to app")
                                .font(.system(size: 18, weight: .semibold))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(
                            LinearGradient(
                                colors: [accent, accent.opacity(0.8)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .padding(.horizontal, 32)
                }
                .padding(.bottom, 36)
            }
        }
    }

    /// Identity explainer — DBID is the on-device username / DEVICE PASS.
    private var mdidWhyCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(accent)
                Text("DEVICE PASS")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(accent)
                    .tracking(0.6)
                Spacer(minLength: 0)
                Text(AirShareBrand.deviceIdLabel)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.gray)
            }

            Text("Your \(AirShareBrand.deviceIdLabel) is your username")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            Text(effectiveMDID)
                .font(.system(size: 14, weight: .heavy, design: .monospaced))
                .foregroundColor(accent)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(0.12))
                )

            Text("This \(AirShareBrand.deviceIdLabel) is minted on-device from hardware signals — it’s your username for \(AirShareBrand.displayName). Your \(AirShareBrand.licenseName) unlocks decrypt jobs, signing privileges, and mail, and it comes back after a reinstall. No email or password.")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(accent.opacity(0.28), lineWidth: 1)
                )
        )
        .onTapGesture {
            UIPasteboard.general.string = effectiveMDID
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        .accessibilityHint("Copies your \(AirShareBrand.deviceIdLabel)")
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - 5. Error Screen
    // ═══════════════════════════════════════════════════════════════════

    var errorScreen: some View {
        VStack(spacing: 32) {
            Spacer()
            VStack(spacing: 24) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 80)).foregroundColor(.orange)

                VStack(spacing: 8) {
                    Text("Setup Failed")
                        .font(.system(size: 24, weight: .bold)).foregroundColor(.white)
                    Text(errorMessage)
                        .font(.system(size: 16)).foregroundColor(.gray)
                        .multilineTextAlignment(.center).padding(.horizontal, 32)
                }

                if registrationAttempts < maxRetries {
                    Button(action: registerDevice) {
                        Text("Retry (\(registrationAttempts)/\(maxRetries))")
                            .font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                            .frame(width: 200, height: 56)
                            .background(RoundedRectangle(cornerRadius: 16).fill(accent))
                    }
                } else {
                    Button(action: dismissOnboarding) {
                        Text("Continue Anyway")
                            .font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                            .frame(width: 200, height: 56)
                            .background(RoundedRectangle(cornerRadius: 16).fill(accent))
                    }
                }
            }
            Spacer()
        }
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - Detection Logic
    // ═══════════════════════════════════════════════════════════════════

    func startDetection() {
        let log = fingerprint.log
        deviceDescription = "\(log.deviceModel) · iOS \(log.systemVersion)"
        detectedAVXID = fingerprint.code
        detectedTierEmoji = ""
        // First paint is the welcome glitch intro — no detecting splash.
        phase = .welcome
        animateWelcomeScreen()
    }

    func confirmAutoDetect() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation { phase = .registering }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { registerDevice() }
    }

    func proceedAsNew() {
        detectedAVXID     = nil
        detectedTierEmoji = ""
        withAnimation { phase = .welcome }
        animateWelcomeScreen()
    }

    // MARK: - Welcome animation

    func animateWelcomeScreen() {
        guard !welcomeIntroRunning else { return }
        welcomeIntroRunning = true

        // Reset choreography for re-entry (e.g. proceedAsNew).
        logoOpacity = 0
        logoScale = 0.62
        logoVerticalBias = 0.50
        logoGlitchSplit = 0
        logoGlitchJitter = .zero
        logoGlitchFlash = 0
        featureVisible = [false, false, false]
        footerOpacity = 0
        buttonScale = 0.92
        buttonOpacity = 0

        // 1) Glitch into the center frame
        withAnimation(.easeOut(duration: 0.18)) {
            logoOpacity = 1
            logoScale = 1.08
            logoGlitchSplit = 10
            logoGlitchFlash = 1
        }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()

        // Chromatic / jitter pulses
        let glitchBeats: [(Double, CGFloat, CGSize, Double)] = [
            (0.10, 14, CGSize(width: -5, height: 2), 0.85),
            (0.20, 4,  CGSize(width: 6, height: -3), 0.25),
            (0.30, 12, CGSize(width: -3, height: 4), 0.70),
            (0.42, 3,  CGSize(width: 2, height: -1), 0.15),
            (0.52, 8,  CGSize(width: -4, height: 1), 0.45),
            (0.64, 0,  .zero, 0)
        ]
        for beat in glitchBeats {
            DispatchQueue.main.asyncAfter(deadline: .now() + beat.0) {
                withAnimation(.easeInOut(duration: 0.07)) {
                    logoGlitchSplit = beat.1
                    logoGlitchJitter = beat.2
                    logoGlitchFlash = beat.3
                    logoScale = beat.1 == 0 ? 1.0 : 1.04
                }
                if beat.1 > 6 {
                    UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                }
            }
        }

        // 2) Bounce from center up to the top
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.78) {
            withAnimation(.spring(response: 0.62, dampingFraction: 0.68, blendDuration: 0.1)) {
                logoVerticalBias = welcomeTopBias
                logoScale = 1.0
                logoGlitchSplit = 0
                logoGlitchJitter = .zero
                logoGlitchFlash = 0
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }

        // 3) Feature rows stagger in under the settled mark
        for index in 0..<welcomeFeatures.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.12 + Double(index) * 0.14) {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                    featureVisible[index] = true
                }
            }
        }

        // 4) Footer + Continue
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) {
            withAnimation(.easeOut(duration: 0.35)) {
                footerOpacity = 1
            }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.75)) {
                buttonScale = 1
                buttonOpacity = 1
            }
            welcomeIntroRunning = false
        }
    }

    func handleGetStarted() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation { phase = .registering }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { registerDevice() }
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - Registration (creates the guest device record on backend)
    // ═══════════════════════════════════════════════════════════════════

    func registerDevice() {
        let mdid = effectiveMDID
        guard !mdid.isEmpty else {
            errorMessage = "Invalid device ID. Please restart the app."
            withAnimation { phase = .error }
            return
        }

        // Fully local — DBID already lives in InstallFingerprintStore / Keychain.
        // Stay on success until the user taps Continue to app.
        withAnimation { phase = .success }
        generateConfetti()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UserDefaults.standard.set(true, forKey: Self.completedKey)
    }

    private func dismissOnboarding() {
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        withAnimation(.easeInOut(duration: 0.35)) {
            onContinue()
        }
    }

    // MARK: - Helpers

    func startDotAnimation() {
        dotTimer?.invalidate()
        dotTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { _ in
            guard phase == .detecting else { dotTimer?.invalidate(); return }
            dotPhase = (dotPhase + 1) % 3
        }
    }

    func generateConfetti() {
        let colors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .pink]
        let w = UIScreen.main.bounds.width
        let h = UIScreen.main.bounds.height
        confettiPieces = (0..<60).map { _ in
            ConfettiPiece(x: .random(in: 0...w), y: -50,
                          color: colors.randomElement() ?? .orange,
                          scale: .random(in: 0.5...1.3))
        }
        for i in confettiPieces.indices {
            withAnimation(.easeIn(duration: .random(in: 2...4))) {
                confettiPieces[i].y = h + 100
            }
        }
    }
}

// MARK: - Supporting Views

struct AutoDetectRow: View {
    let icon: String; let color: Color; let text: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(color).frame(width: 28)
            Text(text).font(.system(size: 14)).foregroundColor(.gray)
            Spacer()
        }
    }
}

struct FeatureRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var accent: Color = .orange

    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: 50, height: 50)
                .background(Circle().fill(accent.opacity(0.15)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                Text(subtitle)
                    .font(.system(size: 13)).foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

struct ConfettiPiece: Identifiable {
    let id = UUID()
    var x: CGFloat
    var y: CGFloat
    let color: Color
    let scale: CGFloat
}

#Preview {
    OnboardingView(onContinue: {})
        .environmentObject(ThemeManager.shared)
}
