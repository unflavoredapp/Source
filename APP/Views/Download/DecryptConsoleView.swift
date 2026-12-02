import SwiftUI
import UIKit

enum DecryptConsoleOutcome {
    case idle
    case running
    case completed
    case failed
    case cancelled
}

/// AirShare-style signing terminal adapted for decrypt progress.
struct DecryptConsoleView: SwiftUI.View {
    @ObservedObject var log: DecryptLog
    let outcome: DecryptConsoleOutcome
    let appName: String
    let bundleIdentifier: String
    let message: String?
    let decryptedURL: URL?
    let accentColor: Color
    let onCancel: () -> Void
    /// Export / share the decrypted IPA (Files / share sheet).
    let onShare: () -> Void
    var onCollapse: () -> Void = {}
    /// Hand decrypted IPA into the signing sheet (OTA / native install after sign).
    var onSign: (() -> Void)? = nil
    var iconPNG: Data? = nil
    /// When true, fills the screen (fullScreenCover). When false, embeds as a tall card.
    var fillsScreen: Bool = false
    /// NewTerm command to copy when spawn is blocked (AppStoreCTL EPERM).
    var terminalCommand: String? = nil

    /// Children stay collapsed; every phase row still streams live.
    @State private var showAll = false
    @State private var lastStepCount = 0
    @State private var resolvedIconPNG: Data? = nil

    private let green = Color(red: 0.2, green: 1.0, blue: 0.45)
    private var done: Bool { outcome != .running && outcome != .idle }
    private var errorText: String? {
        if outcome == .failed { return message }
        return nil
    }
    private var displayIconPNG: Data? { resolvedIconPNG ?? iconPNG }

    var body: some SwiftUI.View {
        Group {
            if fillsScreen {
                // Black edge-to-edge; keep header / bottom bar inside the safe area
                // so they aren't clipped by the status bar or home indicator.
                ZStack {
                    Color.black.ignoresSafeArea()
                    terminalChrome
                }
            } else {
                terminalChrome
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    )
                    .frame(maxHeight: 520)
            }
        }
    }

    private var terminalChrome: some SwiftUI.View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.08))
            logScroll
            if done || outcome == .running { bottomBar }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .task(id: decryptedURL?.path) { await refreshIcon() }
        .onAppear { Task { await refreshIcon() } }
    }

    private func refreshIcon() async {
        if let iconPNG, UIImage(data: iconPNG) != nil {
            resolvedIconPNG = iconPNG
            return
        }
        guard let decryptedURL else { return }
        let icon = await Task.detached(priority: .utility) {
            IPAMetadata.read(at: decryptedURL)?.iconPNG
                ?? (try? SigningIPAInfo.read(url: decryptedURL))?.iconPNG
        }.value
        if let icon, UIImage(data: icon) != nil {
            resolvedIconPNG = icon
        }
    }

    // MARK: Header — icon · name+bundle · X

    private var header: some SwiftUI.View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                iconThumb(44, data: displayIconPNG)
                ZStack {
                    Circle().fill(Color.black).frame(width: 20, height: 20)
                    if outcome == .completed {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(green)
                    } else if outcome == .failed {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color(red: 1, green: 0.35, blue: 0.3))
                    } else if outcome == .running {
                        ProgressView().tint(accentColor).scaleEffect(0.65)
                    } else {
                        Image(systemName: "circle")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.25))
                    }
                }
                .offset(x: 5, y: 5)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(appName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(bundleIdentifier.isEmpty ? "Decrypt" : bundleIdentifier)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.40))
                    .lineLimit(1)
            }
            Spacer()
            Button(action: onCollapse) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 32, height: 32)
                    .background(Color.clear)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("dc_collapse_log".localized)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Color(white: 0.06))
    }

    private var logScroll: some SwiftUI.View {
        ScrollViewReader { proxy in
            TimelineView(.periodic(from: .now, by: done ? 3600 : 0.25)) { tl in
                let now = tl.date
                let steps = DecryptAgentStepParser.parse(
                    log.lines,
                    error: errorText,
                    finished: done
                )
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) { showAll.toggle() }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: showAll ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                                        .font(.system(size: 10, weight: .bold))
                                    Text(showAll ? "Collapse finished" : "Show all")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.06))
                                .foregroundStyle(.white.opacity(0.7))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.bottom, 4)

                        ForEach(Array(steps.enumerated()), id: \.element.id) { i, st in
                            DecryptAgentStepRow(
                                step: st,
                                isActive: !done && i == steps.count - 1,
                                forceExpanded: showAll,
                                now: now
                            )
                        }

                        if outcome == .running {
                            DecryptAgentWorkingRow(
                                text: (terminalCommand?.isEmpty == false)
                                    ? "appstorectl_waiting_newterm".localized
                                    : "uN is decrypting…",
                                since: log.lines.first?.time,
                                now: now
                            )
                            .padding(.top, 6)
                            .id("WORKING")
                            if let terminalCommand, !terminalCommand.isEmpty {
                                Button {
                                    UIPasteboard.general.string = terminalCommand
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Label("appstorectl_copy_command".localized, systemImage: "doc.on.doc")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(accentColor)
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 8)
                            }
                        } else if outcome == .completed {
                            DecryptAgentStepRow(
                                step: DecryptAgentStep(
                                    id: "ready-to-sign",
                                    icon: "checkmark.circle",
                                    title: "Ready to sign",
                                    kind: .done,
                                    startedAt: log.lines.last?.time,
                                    endedAt: log.lines.last?.time
                                )
                            )
                            summaryCard.padding(.top, 14)
                        } else if outcome == .failed || outcome == .cancelled {
                            if let message, !message.isEmpty {
                                Text(message)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(outcome == .failed
                                                     ? Color(red: 1, green: 0.35, blue: 0.3)
                                                     : Color.orange)
                                    .textSelection(.enabled)
                                    .padding(.top, 10)
                            }
                            if outcome == .failed, let terminalCommand, !terminalCommand.isEmpty {
                                Button {
                                    UIPasteboard.general.string = terminalCommand
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Label("appstorectl_copy_command".localized, systemImage: "doc.on.doc")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(accentColor)
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 8)
                            }
                        }

                        Color.clear.frame(height: done ? 24 : 24).id("BOTTOM")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChangeCompat(of: steps.count) { n in
                    if n > lastStepCount, lastStepCount > 0 {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                    }
                    lastStepCount = n
                }
            }
            .onChangeCompat(of: log.lines.count) { _ in
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("BOTTOM", anchor: .bottom)
                }
            }
            .onChangeCompat(of: outcome) { _ in
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("BOTTOM", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("BOTTOM", anchor: .bottom)
            }
        }
        .background(Color.black)
    }

    private var summaryCard: some SwiftUI.View {
        HStack {
            Spacer(minLength: 0)
            iconThumb(64, data: displayIconPNG)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(green)
                        .background(Circle().fill(Color.black).frame(width: 20, height: 20))
                        .offset(x: 4, y: 4)
                }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(white: 0.08))
        )
    }

    private var bottomBar: some SwiftUI.View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(FlatChrome.hairline)
                .frame(height: 1)
            HStack(spacing: 8) {
                Button {
                    if decryptedURL != nil { onShare() }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 26))
                            .frame(width: 28, height: 28)
                        Text("Export")
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(decryptedURL == nil ? Color.secondary : accentColor)
                    .frame(width: 100)
                }
                .buttonStyle(.plain)
                .disabled(decryptedURL == nil)
                .accessibilityLabel("Export decrypted IPA")

                // Match Decrypt detail footer: orange Made by · accent Powered by on black.
                UnLCreditFooter(accent: accentColor)
                    .frame(maxWidth: .infinity)

                if outcome == .running {
                    Button(action: onCancel) {
                        VStack(spacing: 4) {
                            Image(systemName: "stop.circle")
                                .font(.system(size: 26))
                                .frame(width: 28, height: 28)
                            Text("Cancel")
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(Color(red: 1, green: 0.35, blue: 0.3))
                        .frame(width: 100)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        guard decryptedURL != nil else { return }
                        if let onSign {
                            onSign()
                        } else {
                            onShare()
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "signature")
                                .font(.system(size: 26))
                                .frame(width: 28, height: 28)
                            Text("Sign")
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(decryptedURL == nil ? Color.secondary : accentColor)
                        .frame(width: 100)
                    }
                    .buttonStyle(.plain)
                    .disabled(decryptedURL == nil)
                    .accessibilityLabel("Sign decrypted IPA")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, fillsScreen ? 12 : 8)
            .background(Color.black)
        }
    }

    private func iconThumb(_ side: CGFloat, data: Data?) -> some SwiftUI.View {
        Group {
            if let data, let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: side * 0.22)
                    .fill(accentColor.opacity(0.15))
                    .overlay(
                        Image(systemName: outcome == .completed ? "lock.open.fill" : "shippingbox.fill")
                            .foregroundStyle(accentColor)
                    )
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
    }
}

