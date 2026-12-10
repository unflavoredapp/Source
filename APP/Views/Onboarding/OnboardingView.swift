//
//  OnboardingView.swift
//  SIPA / msign
//
//  Onboarding flow with hardware fingerprint auto-detect + guest-mode setup.
//
//  Phases:
//    1. detecting     — scanning hardware via AVXIDManager + querying backend
//    2a. autoDetected — backend recognised this hardware → recover existing MDID
//    2b. welcome      — first-time launch → show guest-account intro
//    3. registering   — POSTing the device to /api/register (creates guest entry)
//    4. success       — registered as a guest. User can use the app fully now.
//                       Optionally tap "Link forum account" to bind to a username.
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

    // Welcome animation
    @State private var logoScale:       CGFloat = 0.8
    @State private var logoOpacity:     Double  = 0
    @State private var featuresOffset:  CGFloat = 50
    @State private var featuresOpacity: Double  = 0
    @State private var buttonScale:     CGFloat = 0.9
    @State private var buttonOpacity:   Double  = 0

    private let maxRetries       = 3
    private let autoDismissDelay = 5.0  // longer so user can read + tap "link account"

    /// Bumped so existing installs see this guest-mode onboarding once.
    static let completedKey = "MSign.onboarding.completed.v2"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    var accent: Color { themeManager.accentColor }

    /// Effective MDID — from InstallFingerprintStore (MS License / DEVICE PASS).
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

            Text("\(AirShareBrand.domain) | DELvEK.net | \(AirShareBrand.maker)")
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
        default:   return "You're a true MSign veteran. Thank you for sticking with us."
        }
    }

    /// Donate nudge that appears after 3+ visits.
    @ViewBuilder
    private var donateNudge: some View {
        let url = URL(string: "https://\(AirShareBrand.domain)/donate.php")
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "heart.fill").foregroundColor(.pink)
                Text("Enjoying MSign?")
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
            }
            Text("MSign is run by one person and funded by personal time. If it's saved you a few dollars on apps, consider tossing a coffee back.")
                .font(.system(size: 12))
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)

            if let url = url {
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.circle.fill")
                        Text("Donate to MSign").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(LinearGradient(colors: [.pink, .pink.opacity(0.7)],
                                              startPoint: .leading, endPoint: .trailing))
                    .clipShape(Capsule())
                }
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
    // MARK: - 2b. Welcome Screen — uses msign_logo.jpg
    // ═══════════════════════════════════════════════════════════════════

    var welcomeScreen: some View {
        VStack(spacing: 0) {
            Spacer()

            // ── Brand image (MS / DELvEK split) ─────────────────────────
            VStack(spacing: 16) {
                Group {
                    if let img = UIImage(named: "msign_logo") {
                        Image(uiImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 180, height: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 36, style: .continuous)
                                    .strokeBorder(accent.opacity(0.3), lineWidth: 1)
                            )
                            .shadow(color: accent.opacity(0.4), radius: 24, x: 0, y: 8)
                    } else {
                        // Fallback if asset missing
                        Image(systemName: "signature.zh")
                            .font(.system(size: 80, weight: .bold))
                            .foregroundColor(accent)
                            .frame(width: 180, height: 180)
                            .background(RoundedRectangle(cornerRadius: 36).fill(accent.opacity(0.2)))
                    }
                }
                .scaleEffect(logoScale)
                .opacity(logoOpacity)

                Text(AirShareBrand.displayName)
                    .font(.system(size: 42, weight: .bold)).foregroundColor(.white)
                    .opacity(logoOpacity)

                // Guest-mode badge — sets expectations from the very first screen
                HStack(spacing: 6) {
                    Circle().fill(accent).frame(width: 6, height: 6)
                    Text("GUEST MODE READY")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundColor(accent)
                        .tracking(0.8)
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(accent.opacity(0.12)))
                .overlay(Capsule().stroke(accent.opacity(0.3), lineWidth: 1))
                .opacity(logoOpacity)
            }
            .padding(.bottom, 48)

            // ── Features (same top/bottom chrome; updated middle capabilities) ─
            VStack(spacing: 26) {
                // `touchid` — `fingerprint` is not a reliable SF Symbol and rendered blank.
                FeatureRow(icon: "lock.open.fill",
                           title: "Decrypt apps",
                           subtitle: "FairPlay + Store versions, on-device or worker")
                FeatureRow(icon: "arrow.down.app.fill",
                           title: "Sign + Install",
                           subtitle: "Full app features, no account required")
                FeatureRow(icon: "touchid",
                           title: "\(AirShareBrand.deviceIdLabel) · \(AirShareBrand.licenseName)",
                           subtitle: "Device identity with no email or password")
            }
            .offset(y: featuresOffset)
            .opacity(featuresOpacity)
            .padding(.horizontal, 36)

            Spacer()

            // ── Bottom CTA ───────────────────────────────────────────────
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text("DELvEK.net | Trusted Daily for Sideloaders")
                        .font(.system(size: 13)).foregroundColor(.gray)
                    HStack(spacing: 4) {
                        Text("connect with us at").foregroundColor(.gray)
                        Text(AirShareBrand.domain).foregroundColor(accent)
                        Text("|").foregroundColor(.gray)
                        Text(AirShareBrand.delvekDomain).foregroundColor(accent)
                    }
                    .font(.system(size: 13, weight: .semibold))
                }

                Button(action: handleGetStarted) {
                    HStack(spacing: 8) {
                        Text("Continue as Guest")
                            .font(.system(size: 18, weight: .semibold))
                        Image(systemName: "arrow.right").font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 56)
                    .background(LinearGradient(colors: [accent, accent.opacity(0.8)],
                                              startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .scaleEffect(buttonScale).opacity(buttonOpacity)
                .padding(.horizontal, 32)
            }
            .padding(.bottom, 36)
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

                // ── Local identity note ───────────────────────────────
                VStack(spacing: 10) {
                    Text("Your identity is stored on this device and restores automatically if you reinstall.")
                        .font(.system(size: 13)).foregroundColor(.gray)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                // Continue button — finishes onboarding without linking
                Button(action: dismissOnboarding) {
                    Text("Continue to app")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white.opacity(0.7))
                }
                .padding(.top, 8)

                // Keep the original top chrome (logo → Continue) and bottom
                // footer; only fill the empty stretch with the MDID explainer.
                Spacer(minLength: 12)

                mdidWhyCard
                    .padding(.horizontal, 28)

                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        Text("Made by").foregroundColor(.gray)
                        Text(AirShareBrand.maker).foregroundColor(.white)
                    }.font(.system(size: 13))
                    HStack(spacing: 6) {
                        Text("Trusted by").font(.system(size: 12)).foregroundColor(.gray)
                        Text("DELvEK.net").font(.system(size: 12, weight: .bold)).foregroundColor(accent)
                    }
                }
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
        }
    }

    /// AirShare-style identity explainer — why this device has an MDID.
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

            Text("Why you have an \(AirShareBrand.deviceIdLabel)")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(effectiveMDID)
                .font(.system(size: 14, weight: .heavy, design: .monospaced))
                .foregroundColor(accent)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(0.12))
                )

            Text("This \(AirShareBrand.licenseName) code is minted on-device from hardware signals. It unlocks decrypt jobs, signing privileges, and mail — and it comes back after a reinstall. No email, username, or password.")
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
        startDotAnimation()
        let log = fingerprint.log
        deviceDescription = "\(log.deviceModel) · iOS \(log.systemVersion)"

        // Identity is fully local — mint/confirm MDID via InstallFingerprintStore
        // and go straight to the welcome screen (exact pasted guest-mode path).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            dotTimer?.invalidate()
            detectedAVXID = fingerprint.code
            detectedTierEmoji = ""
            withAnimation { phase = .welcome }
            animateWelcomeScreen()
        }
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
        withAnimation(.spring(response: 0.8, dampingFraction: 0.7).delay(0.15)) {
            logoScale = 1.0; logoOpacity = 1.0
        }
        withAnimation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.4)) {
            featuresOffset = 0; featuresOpacity = 1.0
        }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.7).delay(0.7)) {
            buttonScale = 1.0; buttonOpacity = 1.0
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

        // Fully local — MDID already lives in InstallFingerprintStore / Keychain.
        withAnimation { phase = .success }
        generateConfetti()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + autoDismissDelay) {
            dismissOnboarding()
        }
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
    let icon: String; let title: String; let subtitle: String
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .semibold))
                .foregroundColor(.orange)
                .frame(width: 50, height: 50)
                .background(Circle().fill(Color.orange.opacity(0.15)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                Text(subtitle)
                    .font(.system(size: 13)).foregroundColor(.gray).lineLimit(2)
            }
            Spacer()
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
