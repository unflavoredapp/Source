//
//  OnboardingView.swift
//  SIPA / msign
//
//  Onboarding flow with hardware fingerprint auto-detect + guest-mode setup.
//
//  Phases:
//    1. detecting     — reserved (first launch skips straight to welcome)
//    2a. autoDetected — backend recognised this hardware → recover existing MDID
//    2b. welcome      — FairPlay boot log (DELvEK ASCII + status: Ok slides)
//    3. registering   — local guest identity confirm
//    4. success       — registered as a guest. User can use the app fully now.
//    5. error         — registration failed
//
//  GUEST ACCOUNT MODEL:
//  Every device gets a DBID (DB-XXXXXX-XX) at first launch. That DBID is
//  the user's guest identity — no email, no username, no password. They
//  can use every feature of the app immediately.
//
//  ASSETS REQUIRED IN BUNDLE:
//    msign_logo.jpg  — brand mark (1024x1024)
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

    // Welcome intro — terminal CLI mock (ASCII + typed decrypt logs)
    @State private var welcomeLogLines: [WelcomeCliLine] = []
    @State private var welcomeCursorVisible = true
    @State private var footerOpacity: Double = 0
    @State private var buttonScale: CGFloat = 0.92
    @State private var buttonOpacity: Double = 0
    @State private var welcomeIntroRunning = false
    @State private var welcomeCursorTimer: Timer?

    private let maxRetries = 3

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
        .onDisappear {
            dotTimer?.invalidate()
            welcomeCursorTimer?.invalidate()
        }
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
    // MARK: - 2b. Welcome Screen — FairPlay boot log
    // ═══════════════════════════════════════════════════════════════════

    /// Same # glyph style as `Tools/unl-license-api/workerCliBanner.js` HANDLE_ART.
    private static let delvekAsciiArt: [String] = [
        "####  ##### #     #   # ##### #   #",
        "#   # #     #     #   # #     #  # ",
        "#   # ####  #     #   # ####  ###  ",
        "#   # #     #      # #  #     #  # ",
        "####  ##### #####   #   ##### #   #"
    ]

    private static let bootGreen = Color(red: 0.22, green: 0.95, blue: 0.35)

    private var welcomeCliScript: [WelcomeCliStep] {
        let brand = AirShareBrand.displayName
        let dbidLabel = AirShareBrand.deviceIdLabel
        let license = AirShareBrand.licenseName
        let log = fingerprint.log
        let model = log.deviceModel.isEmpty ? UIDevice.current.model : log.deviceModel
        let ios = log.systemVersion.isEmpty ? UIDevice.current.systemVersion : log.systemVersion
        let code = {
            let c = effectiveMDID.isEmpty ? log.code : effectiveMDID
            return c.isEmpty ? "DB-······-··" : c
        }()
        let bundle = log.bundleID.isEmpty
            ? (Bundle.main.bundleIdentifier ?? AirShareBrand.bundleID)
            : log.bundleID
        let version = log.version.isEmpty ? "0" : log.version
        let build = log.build.isEmpty ? "0" : log.build
        let memBytes = ProcessInfo.processInfo.physicalMemory
        let memEnd = memBytes > 0x00100000
            ? String(format: "0x%08llX", memBytes - 1)
            : "0x0DEFAFFF"
        let memGB = String(format: "%.1f", Double(memBytes) / 1_073_741_824.0)
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let vendorShort: String = {
            let v = log.vendorID.replacingOccurrences(of: "-", with: "")
            guard v.count >= 8 else { return v.isEmpty ? "unknown" : v }
            return String(v.prefix(8)).uppercased()
        }()
        var steps: [WelcomeCliStep] = []

        func push(_ text: String, _ level: WelcomeCliLevel, pause: Double, highlight: String? = nil) {
            steps.append(WelcomeCliStep(text: text, level: level, pause: pause, highlight: highlight))
        }
        func stamp(_ secs: Double) -> String {
            String(format: "[%8.6f] ", secs)
        }

        push("_ Loading, please wait…", .loading, pause: 0.32)
        push("", .blank, pause: 0.08)

        for line in Self.delvekAsciiArt {
            push(line, .art, pause: 0.035)
        }
        push("", .blank, pause: 0.05)
        push(padCenter(brand.uppercased(), width: 35), .wordmark, pause: 0.08)
        push(padCenter("fairplay from the device", width: 35), .tag, pause: 0.10)
        push("", .blank, pause: 0.08)

        push(stamp(0.210004) + "fairplay0 [\(model)] Assuming SINF cache: write through", .kernel, pause: 0.10)
        push(stamp(0.310006) + "Logical Volume \"guest\" contains a filesystem of type fairplay (iOS \(ios)).", .kernel, pause: 0.10)
        push(stamp(0.884012) + "init_memory_mapping: [mem 0x00100000-\(memEnd)] · \(memGB) GB", .kernel, pause: 0.10)
        push(stamp(0.910014) + "FairPlay-DMA: \(cores) cores · software bounce buffering for io-tlb", .kernel, pause: 0.10)
        push(stamp(0.982016) + "vendor \(vendorShort) · \(bundle)", .kernel, pause: 0.10)
        push("", .blank, pause: 0.06)

        push(" Attempting to mount FairPlay decrypt fuse on \(model).", .started, pause: 0.16, highlight: "Started:")
        push("", .blank, pause: 0.06)

        // Three capability slides as status: Ok lines
        push(" Decrypt apps — FairPlay + Store versions, on-device or worker", .statusOk, pause: 0.18, highlight: "status: Ok")
        push(" Sign + Install — full app features, no account required", .statusOk, pause: 0.18, highlight: "status: Ok")
        push(" \(dbidLabel) · \(license) — device identity, no email or password", .statusOk, pause: 0.18, highlight: "status: Ok")
        push("", .blank, pause: 0.08)

        push(stamp(1.442018) + "Scanning FairPlay capabilities on \(model)…", .kernel, pause: 0.10)
        push(stamp(1.510022) + "Monitoring of \(AirShareBrand.delvekDomain) mirrors…", .kernel, pause: 0.10)
        push(stamp(1.602028) + "cli    \(brand) \(version) (\(build)) — fairplay from the device", .kernel, pause: 0.10)
        push("", .blank, pause: 0.08)

        push("Mounted device FairPlay: \(model) login:", .login, pause: 0.14)
        push(code, .loginCode, pause: 0.16)
        push("_ _ _ _ _ _ _ _ _ _ _ _", .dots, pause: 0.12)

        return steps
    }

    private func padCenter(_ text: String, width: Int) -> String {
        let w = max(width, text.count)
        let left = max(0, (w - text.count) / 2)
        return String(repeating: " ", count: left) + text
    }

    var welcomeScreen: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(welcomeLogLines) { line in
                            welcomeLogRow(line)
                                .id(line.id)
                        }

                        if welcomeIntroRunning {
                            Text(welcomeCursorVisible ? "_" : " ")
                                .font(.system(size: 12, weight: .regular, design: .monospaced))
                                .foregroundColor(Color.white.opacity(0.85))
                                .id("welcome-cli-cursor")
                        }

                        Color.clear.frame(height: 8).id("welcome-cli-bottom")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 28)
                    .padding(.bottom, 12)
                }
                .onChangeCompat(of: welcomeLogLines.count) { _ in
                    withAnimation(.easeOut(duration: 0.1)) {
                        proxy.scrollTo("welcome-cli-bottom", anchor: .bottom)
                    }
                }
            }
            .frame(maxHeight: .infinity)

            VStack(spacing: 14) {
                Text("\(AirShareBrand.delvekDomain) · Trusted Daily for Sideloaders · \(AirShareBrand.domain)")
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundColor(Color.white.opacity(0.38))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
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
                .disabled(buttonOpacity < 0.5)
                .padding(.horizontal, 32)
            }
            .padding(.bottom, 36)
        }
    }

    @ViewBuilder
    private func welcomeLogRow(_ line: WelcomeCliLine) -> some View {
        let mono = Font.system(
            size: line.level == .art || line.level == .wordmark ? 9.5 : 11.5,
            weight: line.level == .wordmark || line.level == .loginCode ? .bold : .regular,
            design: .monospaced
        )

        Group {
            if let highlight = line.highlight, !highlight.isEmpty {
                (Text(highlight)
                    .foregroundColor(Self.bootGreen)
                 + Text(line.text)
                    .foregroundColor(welcomeBodyColor(for: line.level)))
                    .font(mono)
            } else if line.text.isEmpty {
                Text(" ")
                    .font(mono)
                    .foregroundColor(.clear)
            } else {
                Text(line.text)
                    .font(mono)
                    .foregroundColor(welcomeBodyColor(for: line.level))
            }
        }
        .frame(maxWidth: .infinity, alignment: line.level == .art || line.level == .wordmark || line.level == .tag ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .minimumScaleFactor(line.level == .art ? 0.55 : 0.75)
        .lineLimit(line.level == .art ? 1 : 3)
    }

    private func welcomeBodyColor(for level: WelcomeCliLevel) -> Color {
        switch level {
        case .loading: return Color.white.opacity(0.88)
        case .art, .wordmark: return Color.white.opacity(0.92)
        case .tag: return Color.white.opacity(0.45)
        case .kernel: return Color.white.opacity(0.78)
        case .started, .statusOk: return Color.white.opacity(0.88)
        case .login: return Color.white.opacity(0.9)
        case .loginCode: return Self.bootGreen
        case .dots: return Color.white.opacity(0.35)
        case .blank: return .clear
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
        // First paint is the FairPlay boot welcome — no detecting splash.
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

    // MARK: - Welcome animation (FairPlay boot log)

    func animateWelcomeScreen() {
        guard !welcomeIntroRunning else { return }
        welcomeIntroRunning = true
        welcomeLogLines = []
        footerOpacity = 0
        buttonScale = 0.92
        buttonOpacity = 0
        welcomeCursorVisible = true

        welcomeCursorTimer?.invalidate()
        welcomeCursorTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { _ in
            welcomeCursorVisible.toggle()
        }

        UIImpactFeedbackGenerator(style: .soft).impactOccurred()

        var elapsed = 0.06
        let script = welcomeCliScript
        for (index, step) in script.enumerated() {
            elapsed += step.pause
            let delay = elapsed
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                welcomeLogLines.append(
                    WelcomeCliLine(text: step.text, level: step.level, highlight: step.highlight)
                )
                if step.level == .statusOk || step.level == .started || step.level == .loginCode {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                if index == script.count - 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                        welcomeCursorTimer?.invalidate()
                        welcomeCursorTimer = nil
                        welcomeIntroRunning = false
                        withAnimation(.easeOut(duration: 0.35)) {
                            footerOpacity = 1
                        }
                        withAnimation(.spring(response: 0.55, dampingFraction: 0.75)) {
                            buttonScale = 1
                            buttonOpacity = 1
                        }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                }
            }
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

enum WelcomeCliLevel {
    case loading
    case art
    case wordmark
    case tag
    case kernel
    case started
    case statusOk
    case login
    case loginCode
    case dots
    case blank
}

struct WelcomeCliStep {
    let text: String
    let level: WelcomeCliLevel
    let pause: Double
    var highlight: String? = nil
}

struct WelcomeCliLine: Identifiable {
    let id = UUID()
    let text: String
    let level: WelcomeCliLevel
    var highlight: String? = nil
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
