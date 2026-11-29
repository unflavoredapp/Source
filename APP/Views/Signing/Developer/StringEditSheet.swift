import SwiftUI

struct StringEditSheet: View {
    let hit: AVXScanHit
    let blue: Color
    let onSave: (BinaryPatch) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(hit: AVXScanHit, blue: Color, onSave: @escaping (BinaryPatch) -> Void) {
        self.hit = hit; self.blue = blue; self.onSave = onSave
        _text = State(initialValue: hit.string)
    }

    private var capacity: Int { hit.string.utf8.count }           // must fit in original byte length
    private var fits: Bool { text.utf8.count <= capacity }
    private var offset: Int { Int(hit.address.replacingOccurrences(of: "0x", with: ""), radix: 16) ?? -1 }

    var body: some View {
        NavigationStack {
            List {
                Section("Original") { Text(hit.string).font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.subtle) }
                    .listRowBackground(Color(white: 0.08))
                Section("Replacement") {
                    TextField("New string", text: $text, axis: .vertical)
                        .font(.system(size: 14)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text(fits ? "Fits in-place (\(text.utf8.count)/\(capacity) bytes)"
                              : "Too long — must be ≤ \(capacity) bytes (\(text.utf8.count) now)")
                        .font(.caption).foregroundStyle(fits ? .green : .orange)
                }.listRowBackground(Color(white: 0.08))
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle("Edit String").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        // NUL-terminate + pad to the original byte length so surrounding data is preserved.
                        var b = Array(text.utf8)
                        b.append(0)
                        while b.count < capacity + 1 { b.append(0) }
                        let orig = Array(hit.string.utf8) + [0]
                        onSave(BinaryPatch(label: "str \(hit.address): \"\(text.prefix(20))\"", fileOffset: offset, bytes: b, original: orig))
                        dismiss()
                    }.disabled(!fits).foregroundStyle(fits ? blue : Theme.subtle)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}


private struct KeyValueEditorList: View {
    let title: String
    @Binding var values: [String: String]
    let addLabel: String
    var onRemoveKey: ((String) -> Void)? = nil

    @State private var newKey = ""
    @State private var newValue = "true"

    private var sortedKeys: [String] { values.keys.sorted() }

    var body: some View {
        List {
            ForEach(sortedKeys, id: \.self) { key in
                VStack(alignment: .leading, spacing: 6) {
                    Text(key).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                    TextField("Value", text: Binding(
                        get: { values[key] ?? "" },
                        set: { values[key] = $0 }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 15))
                }
                .padding(.vertical, 6)
                .listRowBackground(Color(white: 0.08))
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        values.removeValue(forKey: key)
                        onRemoveKey?(key)
                    } label: { Label("Remove", systemImage: "minus.circle.fill") }
                }
            }

            Section {
                VStack(spacing: 8) {
                    TextField("Key", text: $newKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Value", text: $newValue)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        let k = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !k.isEmpty else { return }
                        values[k] = newValue
                        newKey = ""
                        newValue = "true"
                    } label: {
                        HStack {
                            Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                            Text(addLabel)
                            Spacer()
                        }
                    }
                }
                .font(.system(size: 15))
                .padding(.vertical, 8)
            }
            .listRowBackground(Color(white: 0.08))
        }
        .scrollContentBackground(.hidden)
        .background(Color.black)
    }
}


// MARK: - Turbo local bulk signer

private struct TurboBulkSigningView: View {
    @ObservedObject private var liveTheme = ThemeManager.shared   // re-read the accent live (auto-cycle) without rebuilding
    let defaultOptions: SignOptions
    @Environment(\.dismiss) private var dismiss
    @State private var showPicker = false
    @State private var files: [URL] = []
    @State private var running = false
    @State private var completed = 0
    @State private var results: [BulkSignResult] = []
    @State private var log: [String] = []
    @State private var error: String?

    private var succeeded: Int { results.filter { if case .success = $0.outcome { return true }; return false }.count }
    private var failed: Int { results.filter { if case .failure = $0.outcome { return true }; return false }.count }
    private var totalTime: Double { results.reduce(0) { $0 + $1.elapsedSeconds } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    Image(systemName: "speedometer")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.accent)
                    Text("TrustCore Turbo")
                        .font(.title2.bold())
                    Text("Local bulk signing · adaptive workers · per-job parallelism")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 10)

                HStack(spacing: 10) {
                    metric("Queued", "\(files.count)")
                    metric("Done", "\(completed)")
                    metric("Failed", "\(failed)")
                    metric("Workers", "\(Signer.recommendedBulkConcurrency(parallelSigning: defaultOptions.parallelSigning))")
                }

                Button {
                    showPicker = true
                } label: {
                    Label(files.isEmpty ? "Choose IPAs" : "Add IPAs", systemImage: "plus.app")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(running)

                if !files.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(files.enumerated()), id: \.offset) { index, url in
                                HStack {
                                    Image(systemName: "doc.zipper")
                                    Text(url.lastPathComponent).lineLimit(1)
                                    Spacer()
                                    Text("#\(index + 1)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }

                if running {
                    ProgressView(value: Double(completed), total: Double(max(files.count, 1)))
                    Text("Signing \(completed) / \(files.count)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !results.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Results").font(.headline)
                        Text("\(succeeded) succeeded · \(failed) failed · aggregate job time \(String(format: "%.2f", totalTime))s")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let error {
                    Text(error).font(.caption).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer()

                Button {
                    start()
                } label: {
                    Label(running ? "Signing…" : "Sign All Locally", systemImage: "bolt.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(files.isEmpty || running)
            }
            .padding(16)
            .navigationTitle("Bulk Sign")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                        .disabled(running)
                }
            }
            .sheet(isPresented: $showPicker) {
                DocPicker(types: [UTType(filenameExtension: "ipa") ?? .data]) { urls in
                    let incoming = urls.filter { $0.pathExtension.lowercased() == "ipa" }
                    let existing = Set(files.map(\.standardizedFileURL))
                    files.append(contentsOf: incoming.filter { !existing.contains($0.standardizedFileURL) })
                }
            }
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.headline.monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func start() {
        guard !running else { return }
        guard let material = try? CertificateStore.shared.activeMaterial() else {
            error = "No active certificate."
            return
        }
        running = true
        completed = 0
        results = []
        error = nil
        var options = defaultOptions
        options.parallelSigning = true
        let batchFiles = files
        WidgetDataManager.shared.setBulkState(running: batchFiles.count, failed: 0)

        Task.detached(priority: .userInitiated) {
            let batch = await Signer.signBatch(
                ipaURLs: batchFiles,
                material: material,
                options: options,
                onProgress: { done, _, _ in
                    Task { @MainActor in
                        completed = done
                        WidgetDataManager.shared.setBulkState(running: max(0, batchFiles.count - done), failed: 0)
                    }
                },
                onLog: { line in
                    Task { @MainActor in log.append(line) }
                }
            )
            await MainActor.run {
                results = batch.sorted { $0.index < $1.index }
                completed = batch.count
                running = false
                let failureCount = batch.reduce(0) { partial, result in
                    switch result.outcome {
                    case .success: return partial
                    case .failure: return partial + 1
                    }
                }
                WidgetDataManager.shared.setBulkState(running: 0, failed: failureCount)
            }
        }
    }
}

struct DocPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        p.allowsMultipleSelection = true
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(onPick: onPick) }

    final class Coord: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
    }
}

// MARK: - Signing terminal (AirShare-style full-screen zsign log)

struct SigningTerminalView: View {
    @ObservedObject private var liveTheme = ThemeManager.shared   // re-read the accent live (auto-cycle) without rebuilding
    let appName: String
    let bundle: String
    let icon: Data?
    @Binding var lines: [String]
    @Binding var done: Bool
    let result: SignedEntry?
    let error: String?
    var certName: String = ""
    var sizeBefore: Int64 = 0
    var sizeAfter: Int64 = 0
    var onInstall: (SignedEntry) -> Void
    var onExit: () -> Void

    @State private var lineTimes: [Date] = []
    @State private var showAll = false
    @State private var lastStepCount = 0

    private var accent: Color { Theme.accent }
    private var blue: Color { Theme.accent }
    private let green = Color(red: 0.2, green: 1.0, blue: 0.45)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                Divider().overlay(Color.white.opacity(0.08))
                logScroll
                if done { bottomBar }
            }
        }
    }

    // Icon left · name+bundle centre · X right
    private var header: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                iconThumb(44)
                ZStack {
                    Circle().fill(Color.black).frame(width: 20, height: 20)
                    if done {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color(red: 0.2, green: 1.0, blue: 0.45))
                    } else {
                        ProgressView().tint(accent).scaleEffect(0.65)
                    }
                }
                .offset(x: 5, y: 5)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(appName).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(bundle).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.40)).lineLimit(1)
            }
            Spacer()
            Button(action: onExit) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 22)).foregroundStyle(.white.opacity(0.25))
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
        .background(Color(white: 0.06))
    }

    private var logScroll: some View {
        ScrollViewReader { proxy in
            TimelineView(.periodic(from: .now, by: done ? 3600 : 0.25)) { tl in
                let now = tl.date
                let steps = AgentStepParser.parse(lines, times: lineTimes, error: error, finished: done)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Show all / collapse finished
                        HStack {
                            Spacer()
                            Button { withAnimation(.easeInOut(duration: 0.15)) { showAll.toggle() } } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: showAll ? "rectangle.compress.vertical" : "rectangle.expand.vertical").font(.system(size: 10, weight: .bold))
                                    Text(showAll ? "Collapse finished" : "Show all").font(.system(size: 11, weight: .bold))
                                }
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Color.white.opacity(0.06)).foregroundStyle(.white.opacity(0.7)).clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.bottom, 4)

                        ForEach(Array(steps.enumerated()), id: \.element.id) { i, st in
                            AgentStepRow(step: st, isActive: !done && i == steps.count - 1, forceExpanded: showAll || done && i == steps.count - 1, now: now)
                        }
                        if !done {
                            AgentWorkingRow(text: "TetherLess is working…", since: lineTimes.first, now: now).padding(.top, 6)
                        } else if error == nil {
                            AgentStepRow(step: AgentStep(icon: "checkmark.circle", title: "Ready to install", kind: .done, startedAt: lineTimes.last, endedAt: lineTimes.last))
                            if NativeInstaller.isSelected, let result {
                                NativeInstallTile(entry: result).padding(.top, 14)
                            } else {
                                AgentSummaryCard(summary: summary(steps)).padding(.top, 10)
                            }
                        }
                        Color.clear.frame(height: done ? 100 : 24).id("BOTTOM")
                    }
                    .padding(.horizontal, 16).padding(.top, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: steps.count) { n in
                    if n > lastStepCount, lastStepCount > 0 { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6) }
                    lastStepCount = n
                }
            }
            .onAppear { syncTimes() }
            .onChange(of: lines.count) { _ in
                syncTimes()
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("BOTTOM", anchor: .bottom) }
            }
            .onChange(of: done) { _ in
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("BOTTOM", anchor: .bottom) }
            }
        }
        .background(Color.black)
    }

    /// One timestamp per log line, recorded as lines arrive (drives per-step timings).
    private func syncTimes() {
        while lineTimes.count < lines.count { lineTimes.append(Date()) }
        if lineTimes.count > lines.count { lineTimes = Array(lineTimes.prefix(lines.count)) }
    }

    private func summary(_ steps: [AgentStep]) -> AgentSummary {
        let files = steps.filter { $0.title.hasPrefix("Sign ") && $0.title.hasSuffix("file") || $0.title.hasPrefix("Sign ") && $0.title.hasSuffix("files") }
            .reduce(0) { $0 + $1.children.count }
        let warnings = steps.first { $0.kind == .warn }?.children.count ?? 0
        let total = (lineTimes.first).map { (lineTimes.last ?? $0).timeIntervalSince($0) } ?? 0
        return AgentSummary(app: appName, bundle: bundle, version: result?.version ?? "—", cert: certName,
                            sizeBefore: sizeBefore, sizeAfter: sizeAfter, filesSigned: files + (steps.contains { $0.title == "Sign app bundle" } ? 1 : 0),
                            duration: total, warnings: warnings, mdid: StaffGate.shared.mdid)
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.white.opacity(0.10))
            HStack(spacing: 0) {
                Button {
                    if let r = result { UIActivityViewController.share(r.ipaURL) }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "arrow.down.circle").font(.system(size: 26))
                        Text("Download").font(.system(size: 13, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(result == nil ? Color.white.opacity(0.35) : .white.opacity(0.9)).frame(maxWidth: .infinity)
                }
                .disabled(result == nil)

                VStack(spacing: 2) {
                    Text("Tetherless")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                    Text("Powered by DELvEK.NET")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity)

                Button {
                    guard let r = result else { return }
                    onInstall(r)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "signature").font(.system(size: 26))
                        Text(result == nil ? "Sign IPA" : "Install").font(.system(size: 13, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(result == nil ? Color.white.opacity(0.35) : .white.opacity(0.9)).frame(maxWidth: .infinity)
                }
                .disabled(result == nil)
            }
            .padding(.top, 12).padding(.bottom, 6)
            .background(Color(white: 0.06))
        }
    }

    private func iconThumb(_ side: CGFloat) -> some View {
        Group {
            if let icon, let img = UIImage(data: icon) { Image(uiImage: img).resizable().scaledToFill() }
            else { RoundedRectangle(cornerRadius: 10).fill(accent.opacity(0.15)).overlay(Image(systemName: "app.fill").foregroundStyle(accent)) }
        }
        .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
    }

}

struct TerminalCursor: View {
    let color: Color
    @State private var on = true
    var body: some View {
        Rectangle().fill(color).frame(width: 9, height: 15)
            .opacity(on ? 1 : 0)
            .onAppear { withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) { on = false } }
    }
}

extension UIActivityViewController {
    static func share(_ url: URL) {
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        var top = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        while let next = top?.presentedViewController { top = next }       // over any open sheet or full-screen cover
        vc.popoverPresentationController?.sourceView = top?.view
        top?.present(vc, animated: true)
    }
}

// MARK: - Install prompt (AirShare-style pre-install detail card)

struct InstallPromptOverlay: View {
    @ObservedObject private var liveTheme = ThemeManager.shared   // re-read the accent live (auto-cycle) without rebuilding
    let name: String
    let bundle: String
    let version: String
    let sizeBytes: Int64
    let icon: Data?
    let source: String
    var mdid: String = ""
    var cert: String = ""
    let entitlements: [String: String]
    var onInstall: () -> Void
    var onCancel: () -> Void
    /// Only shown when non-nil — the caller passes this exactly when
    /// OTAInstaller.trollStoreAvailable detected TrollStore on-device.
    var onTrollStore: (() -> Void)? = nil

    @State private var showSandboxing = false
    @State private var showCapabilities = false
    @State private var showContainers = false
    @State private var copied = false

    private var accent: Color { Theme.accent }
    private var blue: Color { Theme.accent }

    private var sizeText: String { sizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) : "—" }
    private var isUnsandboxed: Bool { entitlements["platform-application"] == "true" || entitlements["com.apple.security.app-sandbox"] == "false" }
    private var sandboxLabel: String { isUnsandboxed ? "Unsandboxed (platform-application active)" : "Standard iOS sandbox — app restricted to its container" }
    private var capabilityKeys: [String] {
        let skip: Set<String> = ["application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups", "com.apple.security.application-groups", "platform-application", "get-task-allow"]
        return entitlements.keys.filter { !skip.contains($0) }.sorted().map {
            $0.replacingOccurrences(of: "com.apple.developer.", with: "")
              .replacingOccurrences(of: "com.apple.security.", with: "")
              .replacingOccurrences(of: "com.apple.", with: "")
        }
    }
    private var appGroups: [String] { (entitlements["com.apple.security.application-groups"] ?? "").components(separatedBy: ", ").filter { !$0.isEmpty } }
    private var keychainGroups: [String] { (entitlements["keychain-access-groups"] ?? "").components(separatedBy: ", ").filter { !$0.isEmpty } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { onCancel() }
            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        header
                        Divider().overlay(Color.white.opacity(0.10))
                        info
                        section("Sandboxing", $showSandboxing) {
                            Text(sandboxLabel).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                        }
                        section("Capabilities", $showCapabilities) {
                            if capabilityKeys.isEmpty { Text("None").font(.caption).foregroundStyle(Theme.subtle) }
                            else { ForEach(capabilityKeys.prefix(40), id: \.self) { bullet($0) } }
                        }
                        section("Accessible Containers", $showContainers) {
                            if !appGroups.isEmpty {
                                Text("App Groups").font(.system(size: 12, weight: .bold)).foregroundStyle(blue)
                                ForEach(appGroups, id: \.self) { Text($0).font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.7)) }
                            }
                            if !keychainGroups.isEmpty {
                                Text("Keychain Groups").font(.system(size: 12, weight: .bold)).foregroundStyle(blue).padding(.top, 6)
                                ForEach(keychainGroups, id: \.self) { Text($0).font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.7)) }
                            }
                            if appGroups.isEmpty && keychainGroups.isEmpty { Text("None").font(.caption).foregroundStyle(Theme.subtle) }
                        }
                        Text("\(source) | tetherless.dev").font(.system(size: 12, weight: .semibold)).foregroundStyle(blue).padding(.vertical, 12)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxHeight: 460)
                if let onTrollStore {
                    Divider().overlay(Color.white.opacity(0.10))
                    Button(action: onTrollStore) {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill").font(.system(size: 13, weight: .bold))
                            Text("Install with TrollStore").font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.0))
                        .frame(maxWidth: .infinity, minHeight: 40)
                    }
                }
                Divider().overlay(Color.white.opacity(0.10))
                HStack(spacing: 0) {
                    Button(action: onCancel) { Text("Cancel").font(.system(size: 16)).foregroundStyle(blue).frame(maxWidth: .infinity, minHeight: 52) }
                    Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1, height: 52)
                    Button(action: onInstall) { Text("Install").font(.system(size: 16, weight: .bold)).foregroundStyle(blue).frame(maxWidth: .infinity, minHeight: 52) }
                }
                .frame(height: 52)
            }
            .fixedSize(horizontal: false, vertical: true)
            .background(Color(white: 0.11)).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .frame(maxWidth: 360)
            .padding(24)
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            iconThumb(64)
            Text(name).font(.system(size: 16, weight: .bold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
        }
        .padding(.top, 20).padding(.bottom, 12)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Bundle ID", bundle)
            row("Version", version)
            row("Size", sizeText)
            HStack(alignment: .top, spacing: 4) {
                Text("Partner:").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).frame(width: 72, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Reputable Repository").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.88))
                    Text(source).font(.system(size: 10, design: .monospaced)).foregroundStyle(accent.opacity(0.75))
                }
                Spacer()
                Button {
                    UIPasteboard.general.string = source
                    withAnimation { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { copied = false } }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 13))
                        .foregroundStyle(copied ? Color(red: 0.2, green: 1, blue: 0.45) : accent.opacity(0.65)).frame(width: 28, height: 28)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            if !mdid.isEmpty { row("ADID", mdid) }
            if !cert.isEmpty { row("Cert", cert) }
        }
        .padding(.vertical, 6)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Text(k + ":").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).frame(width: 72, alignment: .leading)
            Text(v).font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.9)).textSelection(.enabled)
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    @ViewBuilder private func section<C: View>(_ title: String, _ open: Binding<Bool>, @ViewBuilder content: () -> C) -> some View {
        Divider().overlay(Color.white.opacity(0.08))
        Button { withAnimation { open.wrappedValue.toggle() } } label: {
            HStack {
                Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.5)).rotationEffect(.degrees(open.wrappedValue ? 180 : 0))
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        }.buttonStyle(.plain)
        if open.wrappedValue {
            VStack(alignment: .leading, spacing: 5) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 12)
        }
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(blue).frame(width: 6, height: 6).padding(.top, 6)
            Text(s).font(.system(size: 13, design: .monospaced)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).truncationMode(.tail)
            Spacer()
        }
    }

    private func iconThumb(_ side: CGFloat) -> some View {
        Group {
            if let icon, let img = UIImage(data: icon) { Image(uiImage: img).resizable().scaledToFill() }
            else { RoundedRectangle(cornerRadius: 15).fill(accent.opacity(0.15)).overlay(Image(systemName: "app.fill").foregroundStyle(accent)) }
        }
        .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.white.opacity(0.08)))
    }
}

// MARK: - "Sent to Home Screen" success overlay (AirShare-style)

/// Native install status, drawn like an app installing on the Home Screen:
/// dimmed icon with a progress ring, app name, a progress bar, then "Sent to Home Screen".
struct NativeInstallTile: View {
    @ObservedObject private var liveTheme = ThemeManager.shared   // re-read the accent live (auto-cycle) without rebuilding
    let entry: SignedEntry
    @ObservedObject private var installer = NativeInstaller.shared

    private var mine: Bool {
        guard let job = installer.job else { return false }
        return job.bundleID == entry.bundleID || job.name == entry.name
    }
    private var done: Bool { mine && installer.stage == .done }
    private var failed: String? { if mine, case .failed(let m) = installer.stage { return m }; return nil }
    private var fraction: Double { done ? 1 : (mine ? min(max(installer.progress, 0), 1) : 0) }
    private var status: String {
        if let failed { return failed }
        if done { return "Sent to Home Screen" }
        guard mine else { return "Preparing…" }
        switch installer.stage {
        case .packing: return "Preparing…"
        case .connecting: return "Connecting…"
        case .uploading: return "Sending…"
        case .installing: return "Installing…"
        default: return "Waiting…"
        }
    }
    private var icon: UIImage? { entry.iconURL.flatMap { UIImage(contentsOfFile: $0.path) } }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Group {
                    if let icon { Image(uiImage: icon).resizable().scaledToFill() }
                    else { RoundedRectangle(cornerRadius: 16).fill(Theme.accent.opacity(0.18)).overlay(Image(systemName: "app.fill").font(.system(size: 30)).foregroundStyle(Theme.accent)) }
                }
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                if !done && failed == nil {
                    RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.black.opacity(0.5)).frame(width: 76, height: 76)
                    Circle().stroke(Color.white.opacity(0.25), lineWidth: 4).frame(width: 34, height: 34)
                    Circle().trim(from: 0, to: max(0.04, fraction)).stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: 34, height: 34).rotationEffect(.degrees(-90))
                }
                if done {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 24))
                        .foregroundStyle(Color(red: 0.2, green: 1.0, blue: 0.45), .black)
                        .background(Circle().fill(Color.black).frame(width: 22, height: 22))
                        .offset(x: 30, y: 30)
                }
            }
            .frame(width: 84, height: 84)
            Text(entry.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            if failed == nil {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(done ? Color(red: 0.2, green: 1.0, blue: 0.45) : Theme.accent)
                            .frame(width: g.size.width * fraction)
                    }
                }
                .frame(height: 5).padding(.horizontal, 40)
            }
            Text(status).font(.system(size: 14, weight: done ? .bold : .medium))
                .foregroundStyle(failed != nil ? Color.red : (done ? Color(red: 0.2, green: 1.0, blue: 0.45) : .white.opacity(0.7)))
                .multilineTextAlignment(.center)
            if !done && failed == nil {
                if BackgroundKeepAlive.enabled {
                    VStack(spacing: 4) {
                        Label("You can leave TetherLess", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Color(red: 0.2, green: 1.0, blue: 0.45))
                        Text("The install keeps going in the background and you'll get a notification when it's done.")
                            .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                    }
                    .padding(12).frame(maxWidth: .infinity)
                    .background(Color(red: 0.2, green: 1.0, blue: 0.45).opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.top, 4)
                } else {
                VStack(spacing: 4) {
                    Label("Keep TetherLess open", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.8, blue: 0.3))
                    Text("Please stay on this screen until the app finishes installing. Leaving TetherLess may interrupt the installation process.")
                        .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                }
                .padding(12).frame(maxWidth: .infinity)
                .background(Color(red: 1, green: 0.8, blue: 0.3).opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20).padding(.horizontal, 16)
        .background(Color(white: 0.09)).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.easeInOut(duration: 0.25), value: fraction)
        .animation(.easeInOut(duration: 0.25), value: done)
    }
}

struct SentToHomeOverlay: View {
    @ObservedObject private var liveTheme = ThemeManager.shared   // re-read the accent live (auto-cycle) without rebuilding
    let name: String
    let icon: Data?
    let host: String
    var title: String = "Sent to Home Screen"
    @State private var progress: CGFloat = 0

    private var blue: Color { Theme.accent }

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(spacing: 9) {
                ZStack(alignment: .bottomTrailing) {
                    iconThumb(60)
                    ZStack {
                        Circle().fill(Color.black).frame(width: 22, height: 22)
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 20))
                            .foregroundStyle(Color(red: 0.2, green: 1.0, blue: 0.45))
                    }
                    .offset(x: 5, y: 5)
                }
                Text(name).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text(host).font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Color(white: 0.18)).clipShape(Capsule())
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12)).frame(height: 5)
                        Capsule().fill(blue).frame(width: g.size.width * progress, height: 5)
                    }
                }
                .frame(height: 5).padding(.horizontal, 20).padding(.top, 2)
            }
            .padding(.vertical, 20).padding(.horizontal, 22)
            .frame(maxWidth: 270)
            .background(Color(white: 0.11)).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .onAppear { withAnimation(.easeInOut(duration: 2.4)) { progress = 1 } }
        }
    }

    private func iconThumb(_ side: CGFloat) -> some View {
        Group {
            if let icon, let img = UIImage(data: icon) { Image(uiImage: img).resizable().scaledToFill() }
            else { RoundedRectangle(cornerRadius: side * 0.22).fill(blue.opacity(0.15)).overlay(Image(systemName: "app.fill").foregroundStyle(blue)) }
        }
        .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
    }
}

// MARK: - PPQ timer

/// Live "PPQ TIMER" for the active certificate: time left until its provisioning profile expires,
/// with a progress bar of how much of the validity window remains. Ticks every 30 seconds.
struct PPQTimerView: View {
    let info: ProfileInfo
    let accent: Color

    private func parts(_ remaining: TimeInterval) -> String {
        let total = max(0, Int(remaining))
        let d = total / 86_400, h = (total % 86_400) / 3_600, m = (total % 3_600) / 60
        if d > 0 { return "\(d)d \(h)h \(m)m" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            if let expires = info.expires {
                let remaining = expires.timeIntervalSince(ctx.date)
                let expired = remaining <= 0
                let window = max(1, expires.timeIntervalSince(info.created ?? expires.addingTimeInterval(-365 * 86_400)))
                let fraction = expired ? 0 : min(1, max(0, remaining / window))
                let tint: Color = expired ? .red : (remaining < 14 * 86_400 ? .orange : accent)
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("PPQ TIMER").font(.system(size: 12, weight: .heavy)).kerning(0.8).foregroundStyle(tint)
                        Spacer()
                        Text(expired ? "Expired" : parts(remaining))
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.14))
                            Capsule().fill(tint).frame(width: g.size.width * fraction)
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
    }
}
