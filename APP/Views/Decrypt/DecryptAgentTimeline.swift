import SwiftUI

// MARK: - Model (AirShare AgentTimeline)

struct DecryptAgentChild: Identifiable, Equatable {
    /// Stable across re-parses so rows don't remount every TimelineView tick.
    let id: String
    var text: String
    /// Raw attempt history (expandable) — used for per-slice forensic detail.
    var raw: [String] = []
    /// Nested rows (e.g. slices under a binary).
    var children: [DecryptAgentChild] = []

    init(id: String, text: String, raw: [String] = [], children: [DecryptAgentChild] = []) {
        self.id = id
        self.text = text
        self.raw = raw
        self.children = children
    }
}

struct DecryptAgentStep: Identifiable, Equatable {
    enum Kind: Equatable { case running, done, error, warn, info }
    /// Stable across re-parses so every phase streams in place.
    let id: String
    var icon: String
    var title: String
    var kind: Kind = .done
    var children: [DecryptAgentChild] = []
    var startedAt: Date? = nil
    var endedAt: Date? = nil

    init(
        id: String,
        icon: String,
        title: String,
        kind: Kind = .done,
        children: [DecryptAgentChild] = [],
        startedAt: Date? = nil,
        endedAt: Date? = nil
    ) {
        self.id = id
        self.icon = icon
        self.title = title
        self.kind = kind
        self.children = children
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    var duration: TimeInterval? {
        startedAt.flatMap { s in endedAt.map { $0.timeIntervalSince(s) } }
    }
}

// MARK: - Parser (decrypt log → steps)

nonisolated enum DecryptAgentStepParser {
    static func fmt(_ t: TimeInterval) -> String {
        t < 1
            ? String(format: "%.0fms", t * 1000)
            : (t < 60
               ? String(format: "%.1fs", t)
               : String(format: "%dm %02ds", Int(t) / 60, Int(t) % 60))
    }

    /// Lines that belong under the open binary (path/binary markers or slice forensic detail).
    private static func isBinaryLedgerLine(_ text: String) -> Bool {
        let low = text.lowercased()
        if low.hasPrefix("slice[") { return true }
        if low.hasPrefix("path:") { return true }
        if low.hasPrefix("binary:") { return true }
        if low.contains("[decrypted]") || low.contains("[--]") { return true }
        if low.contains("heuristic rejected") { return true }
        if low.contains(" skipped ") && low.contains("doomed") { return true }
        if low.hasPrefix("copy:") || low.hasPrefix("open out:") { return true }
        if low.contains("skip remaining cid=") { return true }
        return false
    }

    private static func sliceIndex(from text: String) -> Int? {
        guard let match = text.range(of: #"^slice\[(\d+)\]"#, options: .regularExpression) else {
            return nil
        }
        let token = text[match]
        guard let start = token.firstIndex(of: "["), let end = token.firstIndex(of: "]") else {
            return nil
        }
        return Int(token[token.index(after: start)..<end])
    }

    /// Worker start marker: relative Mach-O path emitted before slice work.
    private static func isBinaryStartPath(_ text: String) -> Bool {
        if text.hasPrefix("▸") { return false }
        if text.hasPrefix("⏱") || text.hasPrefix("📊") || text.hasPrefix("📦")
            || text.hasPrefix("📐") || text.hasPrefix("🧬") || text.hasPrefix("🧾")
            || text.hasPrefix("📈") || text.hasPrefix("🐢") || text.hasPrefix("📄")
            || text.hasPrefix("📱") || text.hasPrefix("—") { return false }
        let low = text.lowercased()
        if isBinaryLedgerLine(text) { return false }
        if low.contains("mach-o") || low.contains("encrypted path") { return false }
        if low.hasPrefix("verify:") || low.hasPrefix("wrote ") || low.hasPrefix("payload") { return false }
        if low.hasPrefix("note:") || low.hasPrefix("hint:") || low.hasPrefix("abort:") { return false }
        if low.hasPrefix("placed ") || low.hasPrefix("replicated ") { return false }
        if low.contains("mremap=") { return false }
        // Main binary is often a single token; nested paths contain "/".
        if text.contains("/") { return true }
        if text.contains(" ") { return false }
        if text.count >= 2, text.count <= 96 { return true }
        return false
    }

    private static func shortBinaryName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }

    static func parse(_ lines: [DecryptLogLine], error: String?, finished: Bool) -> [DecryptAgentStep] {
        var out: [DecryptAgentStep] = []
        var childSeq = 0
        /// Index of the open binary child under the current Decrypt binaries step.
        var openBinaryChild: Int? = nil
        /// Index of the open slice under that binary (raw attempts live here).
        var openSliceChild: Int? = nil

        func stepID(_ title: String) -> String { "step-\(out.count)-\(title)" }
        func childID() -> String {
            defer { childSeq += 1 }
            return "child-\(out.count)-\(childSeq)"
        }

        func open(_ step: DecryptAgentStep, at time: Date) {
            var s = step
            s.startedAt = time
            // New phases start as running so they stream with a live spinner.
            if s.kind == .done { s.kind = .running }
            if let last = out.indices.last, out[last].endedAt == nil, out[last].kind != .warn {
                out[last].endedAt = time
                if out[last].kind == .running {
                    // A failure/warn step means the prior phase did not succeed.
                    out[last].kind = (s.kind == .error || s.kind == .warn) ? s.kind : .done
                }
            }
            openBinaryChild = nil
            openSliceChild = nil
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

        func beginBinary(_ path: String) {
            guard let last = out.indices.last else {
                attach(shortBinaryName(path), raw: path)
                openBinaryChild = 0
                openSliceChild = nil
                return
            }
            let name = shortBinaryName(path)
            out[last].children.append(
                DecryptAgentChild(id: childID(), text: name, raw: [path])
            )
            openBinaryChild = out[last].children.indices.last
            openSliceChild = nil
        }

        func ensureSlice(_ index: Int) {
            guard let last = out.indices.last,
                  let bIdx = openBinaryChild,
                  out[last].children.indices.contains(bIdx)
            else { return }
            if let sIdx = openSliceChild,
               out[last].children[bIdx].children.indices.contains(sIdx),
               out[last].children[bIdx].children[sIdx].text.hasPrefix("slice[\(index)]") {
                return
            }
            let sliceID = "\(out[last].children[bIdx].id)-slice-\(index)"
            out[last].children[bIdx].children.append(
                DecryptAgentChild(id: sliceID, text: "slice[\(index)]", raw: [])
            )
            openSliceChild = out[last].children[bIdx].children.indices.last
        }

        func appendBinaryDetail(_ text: String) {
            guard let last = out.indices.last,
                  let bIdx = openBinaryChild,
                  out[last].children.indices.contains(bIdx)
            else {
                attach(text, raw: text)
                return
            }
            let low = text.lowercased()

            // Binary-level summaries stay on the binary row (not under a slice).
            if low.hasPrefix("path:") || low.hasPrefix("binary:") || low.hasPrefix("copy:") || low.hasPrefix("open out:") {
                out[last].children[bIdx].raw.append(text)
                if low.hasPrefix("path:"), let won = text.range(of: #"won\s+\S+"#, options: .regularExpression) {
                    let mode = text[won].dropFirst(3).trimmingCharacters(in: .whitespaces)
                    let base = shortBinaryName(out[last].children[bIdx].raw.first ?? out[last].children[bIdx].text)
                    out[last].children[bIdx].text = "\(base) · \(mode)"
                }
                if low.hasPrefix("binary:") {
                    let status: String
                    if low.contains("status ok") { status = "ok" }
                    else if low.contains("status plain") { status = "plain" }
                    else { status = "fail" }
                    let current = out[last].children[bIdx].text
                    if !current.contains("· \(status)") && !current.hasSuffix(" \(status)") {
                        out[last].children[bIdx].text = "\(current) · \(status)"
                    }
                }
                return
            }

            if let idx = sliceIndex(from: text) {
                ensureSlice(idx)
            }
            guard let sIdx = openSliceChild,
                  out[last].children[bIdx].children.indices.contains(sIdx)
            else {
                out[last].children[bIdx].raw.append(text)
                return
            }

            // Compact ledger becomes the slice title; raw keeps full attempt history.
            if low.contains("ledger:") {
                if let range = text.range(of: "ledger:") {
                    let body = text[range.upperBound...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let prefix = out[last].children[bIdx].children[sIdx].text
                        .split(separator: " ", maxSplits: 1).first.map(String.init)
                        ?? out[last].children[bIdx].children[sIdx].text
                    out[last].children[bIdx].children[sIdx].text = "\(prefix) · \(body)"
                }
                out[last].children[bIdx].children[sIdx].raw.append(text)
                return
            }

            out[last].children[bIdx].children[sIdx].raw.append(text)
        }

        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let time = line.time

            // Phase markers: "EXTRACT", "INSTALL …", or older "▸ EXTRACT" lines
            let phaseToken: String? = {
                let source = text.hasPrefix("▸")
                    ? String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
                    : text
                let token = source.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)?.uppercased() ?? ""
                let bare = ["INIT", "EXTRACT", "SINF", "DECRYPT", "VERIFY", "PACK", "DONE"]
                if bare.contains(source.uppercased()) { return source.uppercased() }
                if source.uppercased() == "MAC UNWRAP" { return "MAC UNWRAP" }
                let marked = ["INSTALL", "PREFLIGHT", "CDN", "FAIRPLAY", "FAIL", "FAILED", "ERROR", "ABORT", "CANCEL", "DONE", "REMOVE", "REMOVED"]
                if marked.contains(token), source.uppercased() == token || source.uppercased().hasPrefix(token + " ") {
                    return token
                }
                if text.hasPrefix("▸"), !token.isEmpty { return token }
                return nil
            }()

            if let phase = phaseToken {
                switch phase {
                case "INIT", "EXTRACT":
                    open(DecryptAgentStep(id: stepID("Extract IPA"), icon: "archivebox", title: "Extract IPA"), at: time)
                case "SINF":
                    open(DecryptAgentStep(id: stepID("FairPlay sinf"), icon: "key.fill", title: "FairPlay sinf"), at: time)
                case "DECRYPT":
                    open(DecryptAgentStep(id: stepID("Decrypt binaries"), icon: "lock.open", title: "Decrypt binaries"), at: time)
                case "VERIFY":
                    open(DecryptAgentStep(id: stepID("Verify cryptid"), icon: "checkmark.shield", title: "Verify cryptid"), at: time)
                case "PACK":
                    open(DecryptAgentStep(id: stepID("Package decrypted IPA"), icon: "shippingbox", title: "Package decrypted IPA"), at: time)
                case "INSTALL":
                    open(DecryptAgentStep(id: stepID("Install"), icon: "arrow.down.app", title: "Install"), at: time)
                case "PREFLIGHT":
                    open(DecryptAgentStep(id: stepID("Preflight"), icon: "checkmark.shield", title: "Preflight"), at: time)
                case "DONE":
                    open(DecryptAgentStep(id: stepID("Decrypt complete"), icon: "checkmark.seal", title: "Decrypt complete", kind: .done), at: time)
                    if let last = out.indices.last {
                        out[last].endedAt = time
                        out[last].kind = .done
                    }
                case "FAIL", "FAILED", "ERROR", "ABORT":
                    // "FAIL  <message>" — surface the message as an error, not a green "Fail" step.
                    let rest = text.hasPrefix("▸")
                        ? String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
                        : text
                    let parts = rest.split(whereSeparator: { $0.isWhitespace })
                    let message = parts.dropFirst().joined(separator: " ")
                    let title = message.isEmpty ? text : message
                    open(DecryptAgentStep(
                        id: stepID("err-\(title.prefix(40))"),
                        icon: "xmark.octagon",
                        title: title,
                        kind: .error
                    ), at: time)
                    if let last = out.indices.last { out[last].endedAt = time }
                case "CANCEL":
                    open(DecryptAgentStep(
                        id: stepID("Cancelled"),
                        icon: "exclamationmark.triangle",
                        title: "Cancelled",
                        kind: .warn
                    ), at: time)
                    if let last = out.indices.last { out[last].endedAt = time }
                default:
                    open(DecryptAgentStep(id: stepID(phase.capitalized), icon: "circle", title: phase.capitalized), at: time)
                }
                continue
            }

            let low = text.lowercased()
            let inDecrypt = out.last?.title == "Decrypt binaries"

            // Nest FairPlay execution history under each binary (expandable raw).
            if inDecrypt {
                if isBinaryStartPath(text) {
                    beginBinary(text)
                    continue
                }
                if isBinaryLedgerLine(text) {
                    appendBinaryDetail(text)
                    continue
                }
            }

            // Don't promote ledger count lines into top-level error steps.
            let looksLikeLedgerFailCount = low.contains("ledger:") || low.hasPrefix("binary:")
                || low.contains("this-slice") || low.contains("mode-fallbacks")
            if !looksLikeLedgerFailCount,
               line.level == .failure || low.contains("failed") || low.contains("abort:") {
                open(DecryptAgentStep(id: stepID("err-\(text.prefix(40))"), icon: "xmark.octagon", title: text, kind: .error), at: time)
                if let last = out.indices.last { out[last].endedAt = time }
                continue
            }
            if line.level == .warning || low == "cancelled" {
                if inDecrypt, openBinaryChild != nil {
                    appendBinaryDetail(text)
                } else if let last = out.indices.last {
                    out[last].children.append(DecryptAgentChild(id: childID(), text: text, raw: [text]))
                } else {
                    open(DecryptAgentStep(id: stepID("warn-\(text.prefix(40))"), icon: "exclamationmark.triangle", title: text, kind: .warn), at: time)
                    if let last = out.indices.last { out[last].endedAt = time }
                }
                continue
            }
            if line.level == .success {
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
        }
        return out
    }
}

// MARK: - Rows

struct DecryptAgentStepRow: View {
    let step: DecryptAgentStep
    var isActive: Bool = false
    var forceExpanded: Bool = false
    var now: Date = .now

    @State private var userCollapsed: Bool? = nil
    @State private var openRaw: Set<String> = []

    private var collapsed: Bool {
        // Phases always stay visible as rows; children stay collapsed while streaming
        // unless the user taps or turns on Show all. Errors/warnings stay open.
        if let u = userCollapsed { return u }
        if forceExpanded { return false }
        if step.kind == .error || step.kind == .warn { return false }
        return true
    }

    private var titleColor: Color {
        switch step.kind {
        case .error: return Color(red: 1, green: 0.35, blue: 0.3)
        case .warn: return Color(red: 1, green: 0.8, blue: 0.3)
        default: return .white.opacity(0.85)
        }
    }

    private var iconColor: Color {
        switch step.kind {
        case .error: return Color(red: 1, green: 0.35, blue: 0.3)
        case .warn: return Color(red: 1, green: 0.8, blue: 0.3)
        case .running: return Color(red: 1.0, green: 0.72, blue: 0.20)
        default: return .white.opacity(0.65)
        }
    }

    private var timing: String? {
        if let d = step.duration { return DecryptAgentStepParser.fmt(d) }
        if step.kind == .running, let s = step.startedAt {
            return DecryptAgentStepParser.fmt(now.timeIntervalSince(s))
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard !step.children.isEmpty else { return }
                withAnimation(.easeInOut(duration: 0.15)) { userCollapsed = !collapsed }
            } label: {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: step.icon)
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(iconColor)
                            .frame(width: 20, height: 20)
                        Group {
                            switch step.kind {
                            case .running:
                                ProgressView().tint(iconColor).scaleEffect(0.45).frame(width: 10, height: 10)
                            case .done where step.endedAt != nil:
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Color(red: 0.2, green: 1.0, blue: 0.45))
                            case .error:
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(iconColor)
                            default:
                                EmptyView()
                            }
                        }
                        .background(Circle().fill(Color.black).frame(width: 12, height: 12))
                        .offset(x: 4, y: 3)
                    }
                    Text(step.title)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(titleColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 6)
                    if let timing {
                        Text(timing)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                    if !step.children.isEmpty {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.3))
                            .rotationEffect(.degrees(collapsed ? -90 : 0))
                    }
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !step.children.isEmpty && !collapsed {
                HStack(alignment: .top, spacing: 0) {
                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 1)
                        .padding(.leading, 10)
                        .padding(.bottom, 4)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(step.children) { c in
                            DecryptAgentChildRow(child: c, openRaw: $openRaw, depth: 0)
                        }
                    }
                    .padding(.leading, 24)
                }
                .padding(.bottom, 4)
            }
        }
        .onChangeCompat(of: isActive) { _ in userCollapsed = nil }
    }
}

/// Binary row → nested slice rows; expanding a slice reveals raw attempt history.
private struct DecryptAgentChildRow: View {
    let child: DecryptAgentChild
    @Binding var openRaw: Set<String>
    var depth: Int = 0

    private var canExpand: Bool { !child.raw.isEmpty || !child.children.isEmpty }
    private var isOpen: Bool { openRaw.contains(child.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard canExpand else { return }
                withAnimation(.easeInOut(duration: 0.15)) {
                    if isOpen { openRaw.remove(child.id) } else { openRaw.insert(child.id) }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(child.text)
                        .font(.system(size: depth == 0 ? 12 : 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(.white.opacity(depth == 0 ? 0.55 : 0.48))
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if canExpand {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.35))
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen {
                if !child.children.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(child.children) { slice in
                            DecryptAgentChildRow(child: slice, openRaw: $openRaw, depth: depth + 1)
                        }
                    }
                    .padding(.leading, 12)
                }
                if !child.raw.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(child.raw.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.42))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 6)
                    .padding(.leading, depth == 0 && !child.children.isEmpty ? 12 : 0)
                }
            }
        }
    }
}

struct DecryptAgentWorkingRow: View {
    let text: String
    var since: Date? = nil
    var now: Date = .now
    @State private var phase: CGFloat = -1

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle.grid.3x3.fill")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 20, height: 20)
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .overlay {
                    GeometryReader { g in
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.9), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: g.size.width * 0.6)
                        .offset(x: phase * g.size.width)
                        .mask(Text(text).font(.system(size: 14, weight: .medium)))
                    }
                }
                .onAppear {
                    withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) {
                        phase = 1
                    }
                }
            Spacer()
            if let since {
                Text(DecryptAgentStepParser.fmt(now.timeIntervalSince(since)))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .padding(.vertical, 6)
    }
}
