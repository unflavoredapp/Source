import SwiftUI
import UIKit

/// AirShare first-launch onboarding — local DEVICE PASS (AS License), no account required.
struct OnboardingView: View {
    var onContinue: () -> Void

    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared

    @State private var phase: Phase = .detecting
    @State private var deviceDescription = ""
    @State private var dotPhase = 0
    @State private var detectPulse = false
    @State private var detectLogoScale: CGFloat = 0.86
    @State private var detectLogoOpacity = 0.0
    @State private var logoScale: CGFloat = 0.80
    @State private var logoOpacity = 0.0
    @State private var featuresOffset: CGFloat = 50
    @State private var featuresOpacity = 0.0
    @State private var buttonScale: CGFloat = 0.90
    @State private var buttonOpacity = 0.0
    @State private var successMarkScale: CGFloat = 0.82
    @State private var successContentOpacity = 0.0
    @State private var licenseAcknowledged = false
    @State private var confettiPieces: [AirshareConfettiPiece] = []

    /// Match the main app: theme accent + navy Content Look canvas base.
    private var accent: Color { themeManager.accentColor }
    private var passBG: Color { FlatChrome.canvas }
    private var cardFill: Color { FlatChrome.elevated }

    private enum Phase: Equatable {
        case detecting
        case welcome
        case registering
        case success
    }

    /// Bumped so existing installs see the AirShare rebrand once.
    static let completedKey = "AirShare.onboarding.completed.v1"

    static var isCompleted: Bool {
        // New key only — prior UnL onboarding completions still see the AirShare intro once.
        UserDefaults.standard.bool(forKey: completedKey)
    }

    private var devicePassCode: String { fingerprint.code }

    var body: some View {
        ZStack {
            ContentCanvasBackground()
                .environmentObject(themeManager)

            Group {
                switch phase {
                case .detecting:
                    detectingScreen
                case .welcome:
                    welcomeScreen
                case .registering:
                    loadingScreen
                case .success:
                    successScreen
                }
            }
            // Parent WindowGroup uses `.ignoresSafeArea()` for full-bleed chrome —
            // re-apply insets so the header/logo aren't clipped under the status bar.
            .padding(.top, ScreenSafeArea.top)
            .padding(.bottom, max(ScreenSafeArea.bottom, 12))
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
            .animation(.spring(response: 0.5, dampingFraction: 0.82), value: phase)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            _ = InstallFingerprintStore.shared
            startDetection()
        }
    }

    // MARK: Detecting

    private var detectingScreen: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            ZStack {
                Circle()
                    .strokeBorder(accent.opacity(0.12), lineWidth: 1)
                    .frame(width: 196, height: 196)
                    .scaleEffect(detectPulse ? 1.08 : 0.94)
                    .opacity(detectPulse ? 0.35 : 0.8)

                Circle()
                    .strokeBorder(accent.opacity(0.28), lineWidth: 1.5)
                    .frame(width: 158, height: 158)
                    .scaleEffect(detectPulse ? 1.04 : 0.98)

                Circle()
                    .fill(accent.opacity(0.10))
                    .frame(width: 128, height: 128)

                Image("airshare_mark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 88, height: 88)
                    .shadow(color: accent.opacity(0.45), radius: 18)
            }
            .scaleEffect(detectLogoScale)
            .opacity(detectLogoOpacity)
            .padding(.bottom, 28)

            VStack(spacing: 10) {
                Text("onboarding_scanning_title".localized)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)

                Text("onboarding_scanning_detail".localized)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)

                if !deviceDescription.isEmpty {
                    Text(deviceDescription)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent.opacity(0.95))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(accent.opacity(0.14), in: Capsule())
                        .padding(.top, 4)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .opacity(detectLogoOpacity)

            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule()
                        .fill(i == dotPhase ? accent : Color.white.opacity(0.18))
                        .frame(width: i == dotPhase ? 18 : 8, height: 8)
                        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dotPhase)
                }
            }
            .padding(.top, 28)
            .opacity(detectLogoOpacity)

            Spacer(minLength: 24)

            Text("onboarding_detecting_footer".localized)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .padding(.bottom, 12)
        }
    }

    // MARK: Welcome

    private var welcomeScreen: some View {
        GeometryReader { geo in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        HStack(spacing: 12) {
                            brandMark(side: 40, radius: 12)
                                .scaleEffect(logoScale)
                            Text(AirShareBrand.displayName)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Spacer()
                        Text("STEP 1 / 2")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .kerning(1.4)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .opacity(logoOpacity)
                    .padding(.top, 12)

                    (Text("onboarding_headline_sign".localized).foregroundColor(.white)
                     + Text("onboarding_headline_local".localized).foregroundColor(accent))
                        .font(.system(size: 34, weight: .bold))
                        .lineSpacing(-2)
                        .padding(.top, 18)
                        .opacity(logoOpacity)

                    Text("onboarding_subhead".localized)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 310, alignment: .leading)
                        .padding(.top, 8)
                        .opacity(logoOpacity)

                    devicePassCard(phoneHeight: 44)
                        .padding(.top, 18)
                        .offset(y: featuresOffset)
                        .opacity(featuresOpacity)

                    VStack(spacing: 0) {
                        infoRow(
                            icon: "clock.arrow.circlepath",
                            title: "onboarding_feature_history_title".localized,
                            text: "onboarding_feature_history_detail".localized,
                            tint: accent.opacity(0.9)
                        )
                        Divider().overlay(Color.white.opacity(0.14))
                        infoRow(
                            icon: "bolt.fill",
                            title: "onboarding_feature_engine_title".localized,
                            text: "onboarding_feature_engine_detail".localized,
                            tint: accent
                        )
                        Divider().overlay(Color.white.opacity(0.14))
                        infoRow(
                            icon: "checkmark.circle",
                            title: "onboarding_feature_certs_title".localized,
                            text: "onboarding_feature_certs_detail".localized,
                            tint: Color(red: 0.6, green: 0.93, blue: 0.68),
                            highlight: true
                        )
                        Divider().overlay(Color.white.opacity(0.14))

                        HStack(alignment: .top, spacing: 0) {
                            linkTile(title: "MSign.City", url: "https://msign.city") {
                                brandMark(side: 32, radius: 9)
                            }
                            linkTile(title: "@DELvEKBot", url: "https://t.me/DELvEKBot", small: true) {
                                symbolTile("paperplane.fill", Color(red: 0.90, green: 0.22, blue: 0.21))
                            }
                            linkTile(title: "Donate", url: "https://delvek.net") {
                                symbolTile("bitcoinsign", Color(red: 0.2, green: 0.2, blue: 0.24))
                            }
                            linkTile(title: "DELvEK.NET", url: "https://delvek.net") {
                                assetTile("DelvekIcon", fallback: "pawprint.fill")
                            }
                        }
                        .padding(.vertical, 8)
                        Divider().overlay(Color.white.opacity(0.14))

                        HStack(spacing: 6) {
                            Text("onboarding_even_more".localized)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                            Text("onboarding_no_account".localized)
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 12)

                        Button(action: handleContinue) {
                            Text("onboarding_continue".localized)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(Color(white: 0.95), in: Capsule())
                        }
                        .scaleEffect(buttonScale)
                        .opacity(buttonOpacity)
                        .padding(.top, 10)
                    }
                    .padding(.top, 8)
                    .offset(y: featuresOffset)
                    .opacity(featuresOpacity)

                    Spacer(minLength: 8)
                    Color.clear.frame(height: 16)
                }
                .padding(.horizontal, 22)
                .frame(minHeight: geo.size.height)
            }
        }
    }

    // MARK: Loading / Success

    private var loadingScreen: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            ZStack {
                Circle()
                    .strokeBorder(accent.opacity(0.14), lineWidth: 1)
                    .frame(width: 168, height: 168)
                    .scaleEffect(detectPulse ? 1.06 : 0.96)
                    .opacity(detectPulse ? 0.4 : 0.85)

                Circle()
                    .fill(accent.opacity(0.10))
                    .frame(width: 128, height: 128)

                ProgressView()
                    .progressViewStyle(.circular)
                    .scaleEffect(1.45)
                    .tint(accent)
            }
            .padding(.bottom, 28)

            VStack(spacing: 10) {
                Text("onboarding_preparing".localized)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)

                Text(devicePassCode)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent.opacity(0.95))
                    .tracking(1.6)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(accent.opacity(0.12), in: Capsule())
            }

            Spacer(minLength: 24)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                detectPulse = true
            }
        }
    }

    private var successScreen: some View {
        ZStack {
            RadialGradient(
                colors: [accent.opacity(0.28), accent.opacity(0.06), .clear],
                center: UnitPoint(x: 0.5, y: 0.22),
                startRadius: 0,
                endRadius: 340
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            ForEach(confettiPieces) { piece in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(piece.color)
                    .frame(width: 8, height: 12)
                    .scaleEffect(piece.scale)
                    .rotationEffect(.degrees(Double(piece.x.truncatingRemainder(dividingBy: 50))))
                    .position(x: piece.x, y: piece.y)
            }

            GeometryReader { geo in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        HStack {
                            Spacer()
                            Text("STEP 2 / 2")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .kerning(1.4)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .opacity(successContentOpacity)
                        .padding(.top, 12)

                        ZStack {
                            Circle()
                                .strokeBorder(accent.opacity(0.14), lineWidth: 1)
                                .frame(width: 210, height: 210)
                            Circle()
                                .strokeBorder(accent.opacity(0.32), lineWidth: 1.5)
                                .frame(width: 164, height: 164)
                            Circle()
                                .fill(accent.opacity(0.10))
                                .frame(width: 132, height: 132)
                            Image("airshare_mark")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 112, height: 112)
                                .shadow(color: accent.opacity(0.55), radius: 26)
                        }
                        .scaleEffect(successMarkScale)
                        .opacity(logoOpacity)
                        .padding(.top, 20)

                        Text("onboarding_success_title".localized)
                            .font(.system(size: 38, weight: .bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.top, 22)
                            .opacity(successContentOpacity)

                        Text("onboarding_success_detail".localized)
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.62))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                            .padding(.top, 10)
                            .opacity(successContentOpacity)

                        devicePassCard(phoneHeight: 58, compact: true)
                            .padding(.top, 24)
                            .offset(y: featuresOffset)
                            .opacity(featuresOpacity)

                        licenseExplainer
                            .padding(.top, 18)
                            .offset(y: featuresOffset)
                            .opacity(featuresOpacity)

                        VStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Text("onboarding_made_by".localized).foregroundStyle(.white.opacity(0.5))
                                Text(AirShareBrand.maker).foregroundStyle(.white)
                            }
                            .font(.system(size: 13))

                            HStack(spacing: 6) {
                                Text("onboarding_powered_by".localized).foregroundStyle(.white.opacity(0.5))
                                Text("MSign.City")
                                    .fontWeight(.bold)
                                    .foregroundStyle(accent)
                            }
                            .font(.system(size: 13))
                        }
                        .padding(.top, 22)
                        .opacity(successContentOpacity)

                        Spacer(minLength: 16)

                        Button {
                            guard licenseAcknowledged else { return }
                            finish()
                        } label: {
                            Text("onboarding_continue_app".localized)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(licenseAcknowledged ? .white : .white.opacity(0.45))
                                .frame(maxWidth: .infinity)
                                .frame(height: 58)
                                .background(
                                    (licenseAcknowledged ? accent : Color.white.opacity(0.14)),
                                    in: Capsule()
                                )
                                .shadow(
                                    color: licenseAcknowledged ? accent.opacity(0.4) : .clear,
                                    radius: 18,
                                    y: 10
                                )
                        }
                        .disabled(!licenseAcknowledged)
                        .scaleEffect(buttonScale)
                        .opacity(buttonOpacity)
                        .padding(.bottom, 8)
                    }
                    .padding(.horizontal, 22)
                    .frame(minHeight: geo.size.height)
                }
            }
        }
    }

    private var licenseExplainer: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("onboarding_license_title".localized)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(accent)
                    .textCase(.uppercase)
                    .tracking(0.8)
                Text("onboarding_license_blurb".localized)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("onboarding_license_unlock_title".localized)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .textCase(.uppercase)
                    .tracking(0.7)

                unlockRow(icon: "signature", text: "onboarding_license_unlock_sign".localized)
                unlockRow(icon: "arrow.down.app.fill", text: "onboarding_license_unlock_install".localized)
                unlockRow(icon: "envelope.fill", text: "onboarding_license_unlock_mail".localized)
                unlockRow(icon: "person.badge.shield.checkmark.fill", text: "onboarding_license_unlock_roles".localized)
            }

            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text("onboarding_license_logs_title".localized)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("onboarding_license_logs_detail".localized)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 2)

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    licenseAcknowledged.toggle()
                }
                if licenseAcknowledged {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: licenseAcknowledged ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(licenseAcknowledged ? accent : .white.opacity(0.35))
                    Text("onboarding_license_ack".localized)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .accessibilityAddTraits(licenseAcknowledged ? [.isSelected] : [])
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func unlockRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: Pieces

    private func brandMark(side: CGFloat, radius: CGFloat) -> some View {
        Image("AppLogo")
            .resizable()
            .scaledToFit()
            .padding(side * 0.12)
            .frame(width: side, height: side)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(cardFill)
            )
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(accent.opacity(0.55), lineWidth: 1)
            )
            .shadow(color: accent.opacity(0.35), radius: 12)
    }

    private func devicePassCard(phoneHeight: CGFloat, compact: Bool = false) -> some View {
        Group {
            if compact {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("DEVICE PASS")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .kerning(1.6)
                            .foregroundStyle(.white.opacity(0.45))
                        Text(devicePassCode)
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .kerning(1.2)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                    }
                    Spacer(minLength: 8)
                    phoneGlyph(height: phoneHeight)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .background(
                    cardFill,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
            } else {
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("DEVICE PASS")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .kerning(1.6)
                                .foregroundStyle(.white.opacity(0.45))
                            Text(devicePassCode)
                                .font(.system(size: 20, weight: .bold, design: .monospaced))
                                .kerning(1.5)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.55)
                        }
                        Spacer(minLength: 8)
                        phoneGlyph(height: phoneHeight)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                    HStack(spacing: 0) {
                        Circle().fill(passBG).frame(width: 18, height: 18).offset(x: -9)
                        PassDash()
                            .stroke(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .frame(height: 1)
                        Circle().fill(passBG).frame(width: 18, height: 18).offset(x: 9)
                    }

                    HStack {
                        HStack(spacing: 8) {
                            Circle().fill(Color.green).frame(width: 8, height: 8)
                                .shadow(color: .green, radius: 5)
                            Text("onboarding_identity_detected".localized)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.green)
                        }
                        Spacer(minLength: 8)
                        Text(deviceDescription.replacingOccurrences(of: "iPhone · ", with: ""))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                }
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    FlatChrome.elevated,
                                    FlatChrome.row
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
    }

    private func phoneGlyph(height: CGFloat) -> some View {
        Group {
            if UIImage(named: "iphone_render") != nil {
                Image("iphone_render")
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: height * 0.5, weight: .regular))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: height * 0.59, height: height)
    }

    private func infoRow(
        icon: String,
        title: String,
        text: String,
        tint: Color,
        highlight: Bool = false
    ) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(highlight ? tint : .white)
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }

    private func assetTile(_ name: String, fallback: String) -> some View {
        Group {
            if UIImage(named: name) != nil {
                Image(name).resizable().scaledToFill()
            } else {
                ZStack {
                    Color(white: 0.12)
                    Image(systemName: fallback)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: 32, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    private func symbolTile(_ name: String, _ bg: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(bg)
            Image(systemName: name)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 32, height: 32)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func linkTile<Icon: View>(
        title: String,
        url: String?,
        small: Bool = false,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        let content = VStack(spacing: 5) {
            icon()
            Text(title)
                .font(.system(size: small ? 10 : 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)

        if let url, let destination = URL(string: url) {
            Link(destination: destination) { content }
        } else {
            content
        }
    }

    // MARK: Actions

    private func startDetection() {
        let device = UIDevice.current
        let bounds = UIScreen.main.nativeBounds
        // Delayed fill so the detecting chip can animate in after the logo.
        let description = "\(device.model) · iOS \(device.systemVersion) · \(Int(bounds.width))×\(Int(bounds.height))"

        withAnimation(.spring(response: 0.7, dampingFraction: 0.78)) {
            detectLogoScale = 1
            detectLogoOpacity = 1
        }
        withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
            detectPulse = true
        }

        Timer.scheduledTimer(withTimeInterval: 0.42, repeats: true) { timer in
            if phase != .detecting {
                timer.invalidate()
                return
            }
            dotPhase = (dotPhase + 1) % 3
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
                deviceDescription = description
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35) {
            withAnimation { phase = .welcome }
            animateWelcome()
        }
    }

    private func animateWelcome() {
        logoScale = 0.80
        logoOpacity = 0
        featuresOffset = 50
        featuresOpacity = 0
        buttonScale = 0.90
        buttonOpacity = 0

        withAnimation(.spring(response: 0.8, dampingFraction: 0.7).delay(0.05)) {
            logoScale = 1
            logoOpacity = 1
        }
        withAnimation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.25)) {
            featuresOffset = 0
            featuresOpacity = 1
        }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.7).delay(0.5)) {
            buttonScale = 1
            buttonOpacity = 1
        }
    }

    private func animateSuccess() {
        successMarkScale = 0.82
        logoOpacity = 0
        successContentOpacity = 0
        featuresOffset = 36
        featuresOpacity = 0
        buttonScale = 0.92
        buttonOpacity = 0
        licenseAcknowledged = false

        withAnimation(.spring(response: 0.72, dampingFraction: 0.72).delay(0.04)) {
            successMarkScale = 1
            logoOpacity = 1
        }
        withAnimation(.easeOut(duration: 0.45).delay(0.18)) {
            successContentOpacity = 1
        }
        withAnimation(.spring(response: 0.7, dampingFraction: 0.82).delay(0.28)) {
            featuresOffset = 0
            featuresOpacity = 1
        }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.74).delay(0.42)) {
            buttonScale = 1
            buttonOpacity = 1
        }
    }

    private func handleContinue() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        detectPulse = false
        withAnimation { phase = .registering }
        Task {
            _ = await InstallFingerprintStore.shared.registerWithServerIfNeeded()
            await MainActor.run {
                withAnimation { phase = .success }
                animateSuccess()
                generateConfetti()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        UserDefaults.standard.set(true, forKey: "UnL.onboarding.completed.v2")
        onContinue()
    }

    private func generateConfetti() {
        let colors: [Color] = [
            accent,
            accent.opacity(0.85),
            Color(red: 0.45, green: 0.78, blue: 1.0),
            Color(red: 0.20, green: 0.55, blue: 1.0),
            .white.opacity(0.9),
            Color(red: 0.55, green: 0.88, blue: 1.0)
        ]
        let w = UIScreen.main.bounds.width
        let h = UIScreen.main.bounds.height
        confettiPieces = (0..<56).map { _ in
            AirshareConfettiPiece(
                x: .random(in: 0...w),
                y: -50,
                color: colors.randomElement() ?? accent,
                scale: .random(in: 0.45...1.25)
            )
        }
        for i in confettiPieces.indices {
            withAnimation(.easeIn(duration: .random(in: 1.7...3.2)).delay(.random(in: 0...0.25))) {
                confettiPieces[i].y = h + 100
            }
        }
    }
}

private struct PassDash: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

private struct AirshareConfettiPiece: Identifiable {
    let id = UUID()
    var x: CGFloat
    var y: CGFloat
    let color: Color
    let scale: CGFloat
}
