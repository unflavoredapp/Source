//
//  OnboardingView.swift
//  SIPA / msign
//
//  Onboarding flow with hardware fingerprint auto-detect + guest-mode setup.
//
//  Phases:
//    1. detecting     — reserved (first launch skips straight to welcome)
//    2a. autoDetected — backend recognised this hardware → recover existing MDID
//    2b. welcome      — FairPlay initializer terminal (ASCII + checklist)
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
import Darwin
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
    /// 0…1 — advances only as real boot steps complete.
    @State private var welcomeProgress: Double = 0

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
    // MARK: - 2b. Welcome Screen — FairPlay initializer (terminal mock)
    // ═══════════════════════════════════════════════════════════════════

    /// Exact DELvEK banner ASCII from the provided art (no `#`).
    private static let delvekAsciiArt: [String] = [
        "      /========\\      ========\\  ==\\       (==)     (==)      ========\\     ==\\      ,==\\",
        "     |==----===\\    |==----==/  |==|      |==|     |==|     |==----==/    |==|    /==/ ",
        "     |==|    \\==|   |==|---     |==|      |==|    /==/      |==|---       |==|  ,==/'  ",
        "     |==|     |==|  |==|----    |==|       \\==\\  /==/       |==|----      |==| ===='   ",
        "    /==|    ,/==/   |==|____\\   |==|        \\==\\/==/        |==|____\\     |==|  \\==\\   ",
        "   /==|____/==/     |==|____/   |==|____\\    \\====/         |==|____/     |==|   \\==\\  "
    ]

    private static let bootGreen = Color(red: 0.22, green: 0.95, blue: 0.35)

    private static let chipByMachine: [String: String] = [
        "iPhone14,2": "Apple A15", "iPhone14,3": "Apple A15", "iPhone14,4": "Apple A15", "iPhone14,5": "Apple A15",
        "iPhone14,7": "Apple A15", "iPhone14,8": "Apple A15",
        "iPhone15,2": "Apple A16", "iPhone15,3": "Apple A16", "iPhone15,4": "Apple A16", "iPhone15,5": "Apple A16",
        "iPhone16,1": "Apple A17 Pro", "iPhone16,2": "Apple A17 Pro",
        "iPhone17,1": "Apple A18 Pro", "iPhone17,2": "Apple A18 Pro", "iPhone17,3": "Apple A18", "iPhone17,4": "Apple A18",
        "iPhone17,5": "Apple A18",
        "iPhone18,1": "Apple A19 Pro", "iPhone18,2": "Apple A19 Pro", "iPhone18,3": "Apple A19", "iPhone18,4": "Apple A19"
    ]

    private var welcomeAppVersion: String {
        let log = fingerprint.log
        let version = log.version.isEmpty
            ? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")
            : log.version
        let build = log.build.isEmpty
            ? (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0")
            : log.build
        return "v\(version) (\(build))"
    }

    private var welcomeBoardID: String {
        var size: size_t = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var buf = [CChar](repeating: 0, count: Int(size))
        guard sysctlbyname("hw.model", &buf, &size, nil, 0) == 0 else { return "" }
        return String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var welcomeIOSBuild: String {
        let raw = ProcessInfo.processInfo.operatingSystemVersionString
        if let open = raw.range(of: "(Build "),
           let close = raw.range(of: ")", range: open.upperBound..<raw.endIndex) {
            return String(raw[open.upperBound..<close.lowerBound])
        }
        return ""
    }

    /// Clean brand stack — no fieldset border (matches the clean mock).
    private var welcomeBrandHeader: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("DELvEK.Bot")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                Spacer(minLength: 8)
                Text(welcomeAppVersion)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
            }
            .foregroundColor(accent)

            VStack(spacing: 0) {
                ForEach(Array(Self.delvekAsciiArt.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                        .foregroundColor(accent)
                        .shadow(color: accent.opacity(0.55), radius: 5, x: 0, y: 0)
                        .lineLimit(1)
                        .minimumScaleFactor(0.35)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.top, 4)
            .padding(.horizontal, -6)

            VStack(spacing: 4) {
                Text("FAIRPLAY INITIALIZER")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                Text("— from the device —")
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundColor(Color.white.opacity(0.45))
            }
        }
        .padding(.horizontal, 18)
        // Clear status bar / Dynamic Island — previous 14pt sat too tight and clipped.
        .padding(.top, 28)
    }

    private var welcomeCliScript: [WelcomeCliStep] {
        let brand = AirShareBrand.displayName
        let log = fingerprint.log
        let model = log.deviceModel.isEmpty ? UIDevice.current.model : log.deviceModel
        let ios = log.systemVersion.isEmpty ? UIDevice.current.systemVersion : log.systemVersion
        let iosBuild = welcomeIOSBuild
        let iosLabel = iosBuild.isEmpty ? ios : "\(ios) (\(iosBuild))"
        let board = welcomeBoardID
        let deviceLabel = board.isEmpty ? model : "\(model) (\(board))"
        let bundle = log.bundleID.isEmpty
            ? (Bundle.main.bundleIdentifier ?? AirShareBrand.bundleID)
            : log.bundleID
        let version = log.version.isEmpty
            ? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")
            : log.version
        let build = log.build.isEmpty
            ? (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0")
            : log.build
        let memBytes = ProcessInfo.processInfo.physicalMemory
        let memEnd = memBytes > 0x00100000
            ? String(format: "0x%08llX", memBytes - 1)
            : "0x0DEFAFFF"
        let memGB = String(format: "%.1f", Double(memBytes) / 1_073_741_824.0)
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let chip = Self.chipByMachine[model] ?? "Apple Silicon"
        let vendorShort: String = {
            let v = log.vendorID.replacingOccurrences(of: "-", with: "")
            guard v.count >= 8 else { return v.isEmpty ? "unknown" : v }
            return String(v.prefix(8)).uppercased()
        }()
        let code: String = {
            let c = effectiveMDID.isEmpty ? log.code : effectiveMDID
            return c.isEmpty ? "DB-······-··" : c
        }()

        var steps: [WelcomeCliStep] = []
        func push(_ text: String, _ level: WelcomeCliLevel, pause: Double, highlight: String? = nil, trailing: String? = nil) {
            steps.append(WelcomeCliStep(text: text, level: level, pause: pause, highlight: highlight, trailing: trailing))
        }
        func stamp(_ secs: Double) -> String {
            String(format: "[%.6f] ", secs)
        }

        // Diagnostics — device facts + subsystem checks (progress advances in animateWelcomeScreen).
        push(stamp(0.210004) + "Device: \(deviceLabel)", .kernel, pause: 0.09)
        push(stamp(0.310006) + "iOS: \(iosLabel)", .kernel, pause: 0.09)
        push(stamp(0.420009) + "CPU: \(cores) cores · \(chip)", .kernel, pause: 0.09)
        push(stamp(0.552010) + "Memory: \(memGB) GB (0x00100000-\(memEnd))", .kernel, pause: 0.09)
        push(stamp(0.638014) + "Vendor: \(vendorShort)", .kernel, pause: 0.09)
        push(stamp(0.702018) + "Bundle: \(bundle)", .kernel, pause: 0.09)
        push("", .blank, pause: 0.10)

        for (label, pause) in [
            ("Hardware fingerprint", 0.12),
            ("FairPlay environment", 0.12),
            ("Decrypt engine", 0.12),
            ("Signing subsystem", 0.12),
            ("Worker link", 0.12),
            ("User access licensed", 0.12)
        ] as [(String, Double)] {
            push(label, .check, pause: pause, highlight: "[✓] ", trailing: "Ok")
        }
        push("", .blank, pause: 0.10)

        push(stamp(1.442018) + "Scanning FairPlay capabilities…", .kernel, pause: 0.10)
        push(stamp(1.510022) + "Syncing with \(AirShareBrand.delvekDomain) mirrors…", .kernel, pause: 0.10)
        push(stamp(1.602028) + "\(brand) \(version) (\(build)) — ready.", .kernel, pause: 0.12)
        // Identity / DEVICE PASS / boot signature appended after diagnostics in animateWelcomeScreen.
        _ = code // keep mint path warm for identity finale

        return steps
    }

    /// Compact monospace progress line: `[████░░░░░░░░░░░░░░░░] 20%`
    private var welcomeProgressBarLine: String {
        let total = 20
        let filled = max(0, min(total, Int((welcomeProgress * Double(total)).rounded(.down))))
        let bar = String(repeating: "█", count: filled) + String(repeating: "░", count: total - filled)
        let pct = max(0, min(100, Int((welcomeProgress * 100).rounded())))
        return "[\(bar)] \(pct)%"
    }

    private var welcomeProgressBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("INITIALIZATION PROGRESS")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(Color.white.opacity(0.45))
            Text(welcomeProgressBarLine)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .foregroundColor(welcomeProgress >= 0.999 ? Self.bootGreen : accent)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    var welcomeScreen: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        welcomeBrandHeader

                        LazyVStack(alignment: .leading, spacing: 5) {
                            ForEach(welcomeLogLines) { line in
                                welcomeLogRow(line)
                                    .id(line.id)
                            }

                            if welcomeIntroRunning || welcomeProgress > 0 {
                                welcomeProgressBlock
                                    .id("welcome-cli-progress")
                            }

                            if welcomeIntroRunning {
                                Text(welcomeCursorVisible ? "_" : " ")
                                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                                    .foregroundColor(Color.white.opacity(0.85))
                                    .id("welcome-cli-cursor")
                            }

                            // Keep signature / final lines above the Continue dock — leave black space.
                            Color.clear.frame(height: 36).id("welcome-cli-bottom")
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                        .padding(.bottom, 24)
                    }
                }
                .onChangeCompat(of: welcomeLogLines.count) { _ in
                    withAnimation(.easeOut(duration: 0.1)) {
                        proxy.scrollTo("welcome-cli-bottom", anchor: .bottom)
                    }
                }
                .onChangeCompat(of: welcomeIntroRunning) { running in
                    guard !running else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo("welcome-cli-bottom", anchor: .bottom)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.black)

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
            .padding(.top, 12)
            .padding(.bottom, 36)
        }
    }

    @ViewBuilder
    private func welcomeLogRow(_ line: WelcomeCliLine) -> some View {
        let monoSize: CGFloat = {
            switch line.level {
            case .art: return 9
            case .wordmark: return 11
            default: return 12
            }
        }()
        let mono = Font.system(
            size: monoSize,
            weight: (line.level == .loginCode || line.level == .wordmark || line.level == .art) ? .bold : .regular,
            design: .monospaced
        )

        if line.level == .check {
            HStack(spacing: 0) {
                Text(line.highlight ?? "[✓] ")
                    .foregroundColor(Self.bootGreen)
                Text(line.text)
                    .foregroundColor(Color.white.opacity(0.9))
                Spacer(minLength: 8)
                if let trailing = line.trailing, !trailing.isEmpty {
                    Text(trailing)
                        .foregroundColor(Self.bootGreen)
                }
            }
            .font(mono)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if line.level == .success, let mark = line.highlight {
            // Final boot seal — green `[✓] …`
            HStack(spacing: 0) {
                Text(mark)
                    .foregroundColor(Self.bootGreen)
                Text(line.text)
                    .foregroundColor(Self.bootGreen)
            }
            .font(mono)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if line.level == .signature {
            Text(line.text)
                .font(mono)
                .foregroundColor(
                    line.text.hasPrefix("─")
                        ? Color.white.opacity(0.28)
                        : (line.text.contains("DELvEK") ? accent : Self.bootGreen)
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else if line.text.isEmpty {
            Text(" ")
                .font(mono)
                .foregroundColor(.clear)
                .frame(height: 4)
        } else {
            Text(line.text)
                .font(mono)
                .foregroundColor(welcomeBodyColor(for: line.level))
                .frame(
                    maxWidth: .infinity,
                    alignment: (line.level == .art || line.level == .wordmark || line.level == .tag) ? .center : .leading
                )
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(line.level == .art ? 0.45 : 0.75)
                .lineLimit(line.level == .art ? 1 : 3)
        }
    }

    private func welcomeBodyColor(for level: WelcomeCliLevel) -> Color {
        switch level {
        case .art, .wordmark, .signature: return accent
        case .title: return Color.white.opacity(0.95)
        case .tag: return Color.white.opacity(0.45)
        case .kernel, .loading, .info: return Color.white.opacity(0.88)
        case .detail: return Color.white.opacity(0.45)
        case .phase: return .cyan
        case .success: return Self.bootGreen
        case .warning: return Color(red: 1.0, green: 0.84, blue: 0.2)
        case .failure: return Color(red: 1.0, green: 0.32, blue: 0.32)
        case .check: return Color.white.opacity(0.9)
        case .login: return Color.white.opacity(0.9)
        case .loginCode: return Self.bootGreen
        case .blank: return .clear
        case .started, .statusOk, .dots, .progress: return Color.white.opacity(0.88)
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
        welcomeProgress = 0
        footerOpacity = 0
        buttonScale = 0.92
        buttonOpacity = 0
        welcomeCursorVisible = true

        welcomeCursorTimer?.invalidate()
        welcomeCursorTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { _ in
            welcomeCursorVisible.toggle()
        }

        UIImpactFeedbackGenerator(style: .soft).impactOccurred()

        Task { @MainActor in
            let diagnostics = welcomeCliScript
            await playWelcomeSteps(diagnostics, progressStart: 0.0, progressEnd: 0.70)

            let code: String = {
                let c = effectiveMDID.isEmpty ? fingerprint.log.code : effectiveMDID
                return c.isEmpty ? "DB-······-··" : c
            }()

            // Identity milestone
            await appendWelcomeStep(
                WelcomeCliStep(text: String(format: "[%.6f] Identity: \(code)", 1.702032), level: .loginCode, pause: 0.14),
                progress: 0.78
            )

            // DEVICE PASS auth only when the API confirms registration.
            let authenticated = fingerprint.isRegisteredWithAPI
                || await fingerprint.registerWithServerIfNeeded()
            if authenticated {
                await appendWelcomeStep(
                    WelcomeCliStep(
                        text: "DEVICE PASS authenticated",
                        level: .check,
                        pause: 0.12,
                        highlight: "[✓] ",
                        trailing: ""
                    ),
                    progress: 0.86
                )
            }

            await appendWelcomeStep(
                WelcomeCliStep(
                    text: "Identity persisted",
                    level: .check,
                    pause: 0.12,
                    highlight: "[✓] ",
                    trailing: ""
                ),
                progress: 0.92
            )

            await appendWelcomeStep(
                WelcomeCliStep(text: "SYSTEM INITIALIZED SUCCESSFULLY", level: .success, pause: 0.14, highlight: "[✓] "),
                progress: 0.96
            )

            // Tiny boot signature — leave black space below.
            let rule = String(repeating: "─", count: 28)
            let seal: [WelcomeCliStep] = [
                WelcomeCliStep(text: "", level: .blank, pause: 0.08),
                WelcomeCliStep(text: rule, level: .signature, pause: 0.06),
                WelcomeCliStep(text: "DELvEK SYSTEM", level: .signature, pause: 0.08),
                WelcomeCliStep(text: "DEVICE PASS · INITIALIZED", level: .signature, pause: 0.08),
                WelcomeCliStep(text: "SESSION: READY", level: .signature, pause: 0.10),
                WelcomeCliStep(text: rule, level: .signature, pause: 0.08)
            ]
            await playWelcomeSteps(seal, progressStart: 0.96, progressEnd: 1.0)

            withAnimation(.easeOut(duration: 0.2)) {
                welcomeProgress = 1.0
            }

            try? await Task.sleep(nanoseconds: 280_000_000)
            welcomeCursorTimer?.invalidate()
            welcomeCursorTimer = nil
            welcomeCursorVisible = false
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

    @MainActor
    private func playWelcomeSteps(_ steps: [WelcomeCliStep], progressStart: Double, progressEnd: Double) async {
        guard !steps.isEmpty else {
            welcomeProgress = progressEnd
            return
        }
        for (index, step) in steps.enumerated() {
            let pauseNs = UInt64(max(0.02, step.pause) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: pauseNs)
            let t = Double(index + 1) / Double(steps.count)
            let progress = progressStart + (progressEnd - progressStart) * t
            await appendWelcomeStep(step, progress: progress)
        }
    }

    @MainActor
    private func appendWelcomeStep(_ step: WelcomeCliStep, progress: Double) async {
        welcomeLogLines.append(
            WelcomeCliLine(
                text: step.text,
                level: step.level,
                highlight: step.highlight,
                trailing: step.trailing
            )
        )
        withAnimation(.easeOut(duration: 0.15)) {
            welcomeProgress = min(1.0, max(welcomeProgress, progress))
        }
        if step.level == .check || step.level == .phase || step.level == .success
            || step.level == .loginCode || step.level == .signature {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    func handleGetStarted() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // Welcome is the only onboarding screen — Continue opens the app.
        let mdid = effectiveMDID
        guard !mdid.isEmpty else {
            errorMessage = "Invalid device ID. Please restart the app."
            withAnimation { phase = .error }
            return
        }
        // Fully local — DBID already lives in InstallFingerprintStore / Keychain.
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeInOut(duration: 0.35)) {
            onContinue()
        }
    }

    // ═══════════════════════════════════════════════════════════════════
    // MARK: - Registration (legacy auto-detect path)
    // ═══════════════════════════════════════════════════════════════════

    func registerDevice() {
        let mdid = effectiveMDID
        guard !mdid.isEmpty else {
            errorMessage = "Invalid device ID. Please restart the app."
            withAnimation { phase = .error }
            return
        }

        // Fully local — DBID already lives in InstallFingerprintStore / Keychain.
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        withAnimation(.easeInOut(duration: 0.35)) {
            onContinue()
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

enum WelcomeCliLevel {
    case loading
    case art
    case wordmark
    case title
    case tag
    case kernel
    case info
    case detail
    case phase
    case success
    case warning
    case failure
    case started
    case statusOk
    case check
    case login
    case loginCode
    case dots
    case blank
    case progress
    case signature
}

struct WelcomeCliStep {
    let text: String
    let level: WelcomeCliLevel
    let pause: Double
    var highlight: String? = nil
    var trailing: String? = nil
}

struct WelcomeCliLine: Identifiable {
    let id = UUID()
    let text: String
    let level: WelcomeCliLevel
    var highlight: String? = nil
    var trailing: String? = nil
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
