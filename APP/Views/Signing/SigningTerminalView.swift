import SwiftUI
import UIKit

/// Full-screen AirShare-style signing progress controller (agent timeline + bottom bar).
struct SigningTerminalView: SwiftUI.View {
    @ObservedObject var session: SigningSession
    let appName: String
    let bundleIdentifier: String
    let accentColor: Color
    var iconPNG: Data? = nil
    var installPhase: SigningInstallPhase = .idle
    let onCancel: () -> Void
    let onShare: () -> Void
    let onInstall: () -> Void
    let onDismiss: () -> Void

    /// Children stay collapsed; every phase row still streams live.
    @State private var showAll = false
    @State private var lastStepCount = 0

    private let green = Color(red: 0.2, green: 1.0, blue: 0.45)
    private var done: Bool { session.outcome != .running && session.outcome != .idle }
    private var errorText: String? {
        if session.outcome == .failed || session.outcome == .cancelled {
            return session.errorMessage
        }
        return nil
    }

    var body: some SwiftUI.View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                Divider().overlay(Color.white.opacity(0.08))
                logScroll
                if done || session.outcome == .running { bottomBar }
            }
        }
    }

    // MARK: Header

    private var header: some SwiftUI.View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                iconThumb(44)
                ZStack {
                    Circle().fill(Color.black).frame(width: 20, height: 20)
                    if session.outcome == .completed {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(green)
                    } else if session.outcome == .failed {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color(red: 1, green: 0.35, blue: 0.3))
                    } else if session.outcome == .running {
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
                Text(bundleIdentifier.isEmpty ? "Sign IPA" : bundleIdentifier)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.40))
                    .lineLimit(1)
            }
            Spacer()
            Button {
                if session.isRunning { onCancel() }
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 32, height: 32)
                    .background(Color.clear)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Color(white: 0.06))
    }

    // MARK: Timeline

    private var logScroll: some SwiftUI.View {
        ScrollViewReader { proxy in
            TimelineView(.periodic(from: .now, by: done ? 3600 : 0.25)) { tl in
                let now = tl.date
                let steps = SigningAgentStepParser.parse(
                    session.lines,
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

                        if session.outcome == .running {
                            DecryptAgentWorkingRow(
                                text: "uN is signing…",
                                since: session.lines.first?.time,
                                now: now
                            )
                            .padding(.top, 6)
                            .id("WORKING")
                        } else if session.outcome == .completed {
                            DecryptAgentStepRow(
                                step: DecryptAgentStep(
                                    id: "ready-to-install",
                                    icon: "checkmark.circle",
                                    title: "Ready to install",
                                    kind: .done,
                                    startedAt: session.lines.last?.time,
                                    endedAt: session.lines.last?.time
                                )
                            )
                            // AirShare: install tile replaces the summary icon while installing.
                            if installPhase != .idle {
                                installStatusRow.padding(.top, 14)
                            } else {
                                summaryCard.padding(.top, 10)
                            }
                        } else if session.outcome == .failed || session.outcome == .cancelled {
                            if let message = session.errorMessage, !message.isEmpty {
                                Text(message)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(session.outcome == .failed
                                                     ? Color(red: 1, green: 0.35, blue: 0.3)
                                                     : Color.orange)
                                    .padding(.top, 10)
                            }
                        }

                        Color.clear.frame(height: done ? 100 : 24).id("BOTTOM")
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
            .onChangeCompat(of: session.lines.count) { _ in
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("BOTTOM", anchor: .bottom)
                }
            }
            .onChangeCompat(of: session.outcome) { _ in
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
            iconThumb(64)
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

    private var installStatusRow: some SwiftUI.View {
        SigningInstallCard(
            phase: installPhase,
            accent: accentColor,
            appName: appName,
            iconPNG: iconPNG
        )
    }

    // MARK: Bottom bar

    private var bottomBar: some SwiftUI.View {
        VStack(spacing: 0) {
            Divider().overlay(Color.white.opacity(0.10))
            HStack(spacing: 0) {
                Button {
                    if session.outputURL != nil { onShare() }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 26))
                        Text("Download")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(session.outputURL == nil ? Color.white.opacity(0.35) : .white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .disabled(session.outputURL == nil)
                .accessibilityLabel("Download signed IPA")

                UnLCreditFooter(
                    accent: .white.opacity(0.55),
                    titleColor: .white.opacity(0.92),
                    monospaced: true,
                    titleSize: 11,
                    subtitleSize: 8,
                    compact: true
                )
                .frame(maxWidth: .infinity)

                if session.outcome == .running {
                    Button(action: onCancel) {
                        VStack(spacing: 4) {
                            Image(systemName: "stop.circle")
                                .font(.system(size: 26))
                            Text("Cancel")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(Color(red: 1, green: 0.35, blue: 0.3))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        guard session.outputURL != nil else { return }
                        onInstall()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: installPhase == .idle || installPhase.isTerminalFailure
                                  ? "signature" : "arrow.down.app")
                                .font(.system(size: 26))
                            Text(installPhase == .idle || installPhase.isTerminalFailure ? "Install" : "Installing…")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(session.outputURL == nil ? Color.white.opacity(0.35) : .white.opacity(0.9))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .disabled(session.outputURL == nil || (installPhase != .idle && !installPhase.isTerminalFailure && installPhase != .delivered))
                    .accessibilityLabel("Install signed IPA")
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 10)
            .background(Color(white: 0.06))
        }
    }

    private func iconThumb(_ side: CGFloat) -> some SwiftUI.View {
        Group {
            if let iconPNG, let img = UIImage(data: iconPNG) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: side * 0.22)
                    .fill(accentColor.opacity(0.15))
                    .overlay(
                        Image(systemName: session.outcome == .completed ? "checkmark.seal.fill" : "signature")
                            .foregroundStyle(accentColor)
                    )
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
    }
}

// MARK: - Signing log → agent steps (AirShare AgentStepParser style)

nonisolated enum SigningAgentStepParser {
    static func parse(_ lines: [DecryptLogLine], error: String?, finished: Bool) -> [DecryptAgentStep] {
        var out: [DecryptAgentStep] = []
        var childSeq = 0

        func stepID(_ title: String) -> String { "sign-\(out.count)-\(title)" }
        func childID() -> String {
            defer { childSeq += 1 }
            return "sign-child-\(out.count)-\(childSeq)"
        }

        func open(_ step: DecryptAgentStep, at time: Date) {
            var s = step
            s.startedAt = time
            if s.kind == .done { /* keep */ } else { s.kind = .running }
            if let last = out.indices.last, out[last].endedAt == nil, out[last].kind != .warn {
                out[last].endedAt = time
                if out[last].kind == .running {
                    // Failures should paint the prior phase red, not leave a green check.
                    out[last].kind = (s.kind == .error || s.kind == .warn) ? s.kind : .done
                }
            }
            out.append(s)
        }

        func attach(_ text: String, raw: String) {
            if let last = out.indices.last {
                out[last].children.append(DecryptAgentChild(id: childID(), text: text, raw: [raw]))
            } else {
                out.append(DecryptAgentStep(
                    id: stepID("Log"),
                    icon: "text.alignleft",
                    title: "Log",
                    kind: .running,
                    children: [DecryptAgentChild(id: childID(), text: text, raw: [raw])]
                ))
            }
        }

        for line in lines {
            var text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // zsign/uN ZLog prefixes lines with ">>> ".
            if text.hasPrefix(">>> ") {
                text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
            guard !text.isEmpty else { continue }
            let time = line.time
            let low = text.lowercased()

            if low.hasPrefix("signing ") && low.contains(" with ") {
                open(DecryptAgentStep(id: stepID("Signing"), icon: "signature", title: text, kind: .running), at: time)
                continue
            }
            if low.hasPrefix("input ") {
                open(DecryptAgentStep(id: stepID("Signing input"), icon: "signature", title: "Signing \(String(text.dropFirst(6)))", kind: .running), at: time)
                continue
            }
            if low.hasPrefix("prepare ") || low == "pre-flight" {
                open(DecryptAgentStep(id: stepID("Pre-flight"), icon: "checkmark.shield", title: "Pre-flight", kind: .running), at: time)
                continue
            }
            if low.hasPrefix("extracting ipa") || low.hasPrefix("unpack ") {
                open(DecryptAgentStep(id: stepID("Extract IPA"), icon: "archivebox", title: "Extract IPA", kind: .running), at: time)
                continue
            }
            if low.hasPrefix("signing:") {
                let path = String(text.dropFirst("signing:".count)).trimmingCharacters(in: .whitespaces)
                open(
                    DecryptAgentStep(
                        id: stepID("Read app bundle"),
                        icon: "doc.text.magnifyingglass",
                        title: "Read app bundle",
                        kind: .running,
                        children: [DecryptAgentChild(id: childID(), text: path, raw: [text])]
                    ),
                    at: time
                )
                continue
            }
            // AirShare/zsign SignFolder lines + realloc ("Can't Find CodeSignature Segment!" / "Success!").
            if low.hasPrefix("sign ")
                || low.hasPrefix("signfile:")
                || low.hasPrefix("signfolder:")
                || low.hasPrefix("target sign")
                || low.contains("can't find codesignature")
                || low.hasPrefix("realloc codesignature")
                || low == "success!"
                || low.hasPrefix("plugins/")
                || low.hasPrefix("frameworks/") {
                if out.last?.title == "Sign app bundle" {
                    attach(text, raw: text)
                } else {
                    open(
                        DecryptAgentStep(
                            id: stepID("Sign app bundle"),
                            icon: "folder.badge.gearshape",
                            title: "Sign app bundle",
                            kind: .running,
                            children: [DecryptAgentChild(id: childID(), text: text, raw: [text])]
                        ),
                        at: time
                    )
                }
                continue
            }
            if low.hasPrefix("signed ok") || low.hasPrefix("signed ") || low.hasPrefix("target signed") {
                if low.hasPrefix("signed ok") {
                    open(DecryptAgentStep(id: stepID(text), icon: "checkmark.seal", title: text, kind: .done), at: time)
                    if let last = out.indices.last { out[last].endedAt = time }
                } else if out.last?.title == "Sign app bundle" {
                    attach(text, raw: text)
                } else {
                    open(DecryptAgentStep(id: stepID("Signed OK"), icon: "checkmark.seal", title: "Signed OK", kind: .done), at: time)
                    if let last = out.indices.last {
                        out[last].endedAt = time
                        out[last].children.append(DecryptAgentChild(id: childID(), text: text, raw: [text]))
                    }
                }
                continue
            }
            if low.hasPrefix("packaging signed ipa") || low.hasPrefix("pack ") {
                open(DecryptAgentStep(id: stepID("Package signed IPA"), icon: "shippingbox", title: "Package signed IPA", kind: .running), at: time)
                continue
            }
            if low.hasPrefix("airshare") || low.contains("manifest ready") {
                open(DecryptAgentStep(id: stepID("AirShare manifest ready"), icon: "dot.radiowaves.left.and.right", title: "AirShare manifest ready", kind: .done), at: time)
                if let last = out.indices.last { out[last].endedAt = time }
                continue
            }
            if low.hasPrefix("inspect entitlements") || low.hasPrefix("entitlements ") {
                if out.last?.title.hasPrefix("Inspect entitlements") == true {
                    attach(text, raw: text)
                } else {
                    open(
                        DecryptAgentStep(
                            id: stepID("Inspect entitlements"),
                            icon: "checkmark.shield",
                            title: "Inspect entitlements",
                            kind: .running,
                            children: [DecryptAgentChild(id: childID(), text: text, raw: [text])]
                        ),
                        at: time
                    )
                }
                continue
            }
            if low.hasPrefix("done ") || low.hasPrefix("output ") {
                attach(text, raw: text)
                if let last = out.indices.last, out[last].endedAt == nil {
                    out[last].endedAt = time
                    out[last].kind = .done
                }
                continue
            }
            if line.level == .failure || low.contains("failed") || low.hasPrefix("failed ") {
                open(DecryptAgentStep(id: stepID("err-\(text.prefix(40))"), icon: "xmark.octagon", title: text, kind: .error), at: time)
                if let last = out.indices.last { out[last].endedAt = time }
                continue
            }
            if line.level == .warning || low.contains("cancelling") {
                attach(text, raw: text)
                continue
            }
            attach(text, raw: text)
        }

        if let error, out.last?.kind != .error {
            out.append(DecryptAgentStep(
                id: stepID("error-\(error.prefix(40))"),
                icon: "xmark.octagon",
                title: error,
                kind: .error,
                startedAt: lines.last?.time,
                endedAt: lines.last?.time
            ))
        }

        if !finished, let last = out.indices.last, out[last].kind == .done, out[last].endedAt == nil {
            out[last].kind = .running
        }
        if finished {
            for i in out.indices where out[i].endedAt == nil {
                out[i].endedAt = lines.last?.time
                if out[i].kind == .running { out[i].kind = .done }
            }
        } else if let last = out.indices.last, out[last].kind != .error, out[last].kind != .warn {
            out[last].kind = .running
        }
        return out
    }
}
