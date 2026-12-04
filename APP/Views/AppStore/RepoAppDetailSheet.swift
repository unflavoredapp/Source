import SwiftUI
import UIKit

/// App detail sheet for a repo.json SourceApp group.
struct RepoAppDetailSheet: View {
    let source: RepoSource
    let group: AppGroup

    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedID: String = ""
    private var app: SourceApp { group.versions.first { $0.id == selectedID } ?? group.latest }

    @State private var downloading = false
    @State private var progress: Double = 0
    @State private var completedBytes: Int64 = 0
    @State private var totalBytes: Int64 = 0
    @State private var speedText: String = ""
    @State private var remainingTime: TimeInterval = 0
    @State private var speedSamples: [DownloadRuntime.SpeedSample] = []
    @State private var lastSampleAt: Date?
    @State private var lastSampleBytes: Int64 = 0
    @State private var downloadStartedAt: Date?
    @State private var onDevice = false
    @State private var error: String?
    @State private var storeProbe: RepoPatchPipeline.Probe?
    @State private var storeProbeError: String?
    @State private var patchPhase: RepoPatchPipeline.Phase = .idle
    @State private var patchMessage = ""
    @State private var patchRunning = false
    @State private var patchTask: Task<Void, Never>?
    @State private var pendingPatch: RepoPatchPipeline.Result?
    @State private var showInjectablePicker = false
    @State private var patchTransfer: RepoPatchPipeline.TransferSnapshot?
    /// After a download, graph replaces versions until the user scrolls the detail sheet.
    @State private var preferVersionsOverGraph = false
    @State private var lastScrollY: CGFloat = 0

    private var accent: Color { themeManager.accentColor }
    private var storeOutdated: Bool {
        guard let probe = storeProbe else { return false }
        return VersionCompare.isNewer(remote: probe.storeVersion, than: app.version)
    }

    /// Offer Store fetch + inject whenever we have a listing (or a probe error to surface).
    private var showStoreInject: Bool {
        storeOutdated || storeProbe != nil || storeProbeError != nil
    }

    /// All repo versions — on-device builds stay listed with a checkmark.
    private var listedVersions: [SourceApp] {
        group.versions
    }

    private var hasDownloadGraph: Bool {
        downloading || onDevice || !speedSamples.isEmpty
    }

    /// Store patch is mid-flight (download / decrypt / pack) — hide the repo
    /// Completed graph so only the Store pipeline graph is visible.
    private var storePipelineHidesRepoGraph: Bool {
        guard patchRunning else { return false }
        switch patchPhase {
        case .probing, .downloadingRepo, .downloadingStore, .decrypting, .extracting:
            return true
        default:
            return false
        }
    }

    /// Live download graph; completed graph only until versions are preferred again.
    private var showDownloadGraph: Bool {
        guard !storePipelineHidesRepoGraph else { return false }
        if downloading { return true }
        return hasDownloadGraph && !preferVersionsOverGraph
    }

    /// Other versions stay reachable — never trap behind a Completed graph.
    private var showVersionsList: Bool {
        guard !storePipelineHidesRepoGraph else { return false }
        return !downloading || preferVersionsOverGraph
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    infoCard
                    Text("SCREENSHOTS")
                        .font(.system(size: 13, weight: .bold))
                        .kerning(1.5)
                        .foregroundStyle(.secondary)
                    if app.screenshots.isEmpty {
                        Text("No screenshots.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(Array(app.screenshots.enumerated()), id: \.offset) { _, u in
                                    AsyncImage(url: u) { phase in
                                        if let img = phase.image {
                                            img.resizable().scaledToFill()
                                        } else {
                                            FlatChrome.row.overlay(ProgressView().tint(accent))
                                        }
                                    }
                                    .frame(width: 150, height: 325)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .stroke(FlatChrome.hairline, lineWidth: 1)
                                    )
                                }
                            }
                        }
                    }

                    if showVersionsList {
                        Text("\(listedVersions.count) Versions Available")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.secondary)
                        versionsAvailabilityList
                    }

                    if showDownloadGraph {
                        serverDownloadCard
                    }

                    // Store fetch + inject — keep available after a repo download.
                    if showStoreInject {
                        updateInjectCard
                    }

                    if let error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Spacer(minLength: 20)
                }
                .padding(16)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: RepoDetailScrollOffsetKey.self,
                            value: geo.frame(in: .named("repoDetailScroll")).minY
                        )
                    }
                )
            }
            .coordinateSpace(name: "repoDetailScroll")
            .onPreferenceChange(RepoDetailScrollOffsetKey.self) { y in
                // Any meaningful scroll while the graph is up swaps to versions.
                if showDownloadGraph, abs(y - lastScrollY) > 28 {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        preferVersionsOverGraph = true
                    }
                }
                lastScrollY = y
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomBar
                    .background(Color.black)
            }
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .onAppear {
            selectedID = group.latest.id
            refreshDevice()
            // Already-on-device: show versions / Store inject, not a stuck Completed graph.
            if onDevice { preferVersionsOverGraph = true }
        }
        .task {
            await IPADownloader.prefetch(group.latest)
            await refreshStoreProbe()
        }
        .onChangeCompat(of: selectedID) { _ in refreshDevice() }
        .onDisappear {
            if patchRunning { cancelPatch() }
        }
        .sheet(isPresented: $showInjectablePicker) {
            if let pending = pendingPatch {
                InjectablePickerSheet(
                    decryptedIPA: pending.decryptedIPA,
                    candidates: pending.candidates,
                    excludedCount: pending.excludedCount,
                    storeVersion: pending.storeVersion,
                    repoVersion: pending.repoVersion,
                    accent: accent,
                    onConfirm: { selected in
                        showInjectablePicker = false
                        RepoPatchPipeline.finish(result: pending, selected: selected)
                        pendingPatch = nil
                        patchPhase = .done
                        dismiss()
                    },
                    onCancel: {
                        showInjectablePicker = false
                        pendingPatch = nil
                        patchPhase = .idle
                        patchMessage = ""
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private func refreshStoreProbe() async {
        storeProbeError = nil
        do {
            let probe = try await RepoPatchPipeline.probe(
                bundleID: group.bundle,
                repoVersion: group.latest.version
            )
            storeProbe = probe
            StoreOutdatedCache.shared.byBundleOverride(
                bundle: group.bundle,
                storeVersion: probe.storeVersion,
                repoVersion: probe.repoVersion,
                storeNewer: probe.storeNewer
            )
        } catch {
            storeProbe = nil
            storeProbeError = error.localizedDescription
        }
    }

    private func refreshDevice() {
        onDevice = IPAInbox.has(app)
        progress = onDevice ? 1 : 0
        if onDevice {
            let size = IPAInbox.size(app)
            completedBytes = size
            totalBytes = size
            if speedSamples.isEmpty {
                let t = Date().timeIntervalSince1970
                speedSamples = [
                    DownloadRuntime.SpeedSample(time: t - 1, bytes: 0, speed: 0),
                    DownloadRuntime.SpeedSample(time: t, bytes: size, speed: 0)
                ]
            }
        } else if !downloading {
            completedBytes = 0
            totalBytes = 0
            speedSamples = []
            speedText = ""
            remainingTime = 0
        }
    }

    private var infoCard: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    SourceIcon(url: app.iconURL, side: 64, fallback: app.name, accent: accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        Text(app.subtitle.isEmpty ? (source.url.host ?? "") : app.subtitle)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                        Text(app.bundle)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(accent.opacity(0.8))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if storeOutdated, let probe = storeProbe {
                            Text("Store \(probe.storeVersion) available")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(accent.opacity(0.14), in: Capsule())
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text((source.author ?? source.name).uppercased() + " EDITION")
                        .font(.system(size: 12, weight: .bold))
                        .kerning(1)
                        .foregroundStyle(accent)
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.system(size: 13))
                            .foregroundStyle(accent)
                        Text(app.description.isEmpty ? "No description." : app.description)
                            .font(.system(size: 13))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 6) {
                stat("v\(app.version)", "VERSION")
                stat(app.sizeMB, "SIZE")
                stat(updatedText, "UPDATED")
                stat(app.downloads, "DOWNLOADS")
            }
            .frame(width: 74)
        }
        .padding(.vertical, 10)
    }

    private func stat(_ v: String, _ k: String) -> some View {
        VStack(spacing: 4) {
            Text(v)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(k)
                .font(.system(size: 8, weight: .semibold))
                .kerning(0.8)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var updatedText: String { ageText(app.updated) }

    private func ageText(_ s: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withFullDate]
        if let d = f.date(from: s) ?? f2.date(from: s) {
            let days = Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
            return days == 0 ? "today" : (days == 1 ? "1 day ago" : "\(days) days ago")
        }
        return s
    }

    private var versionsAvailabilityList: some View {
        let versions = listedVersions
        let cap = min(versions.count, 5)
        let height = versions.isEmpty
            ? 48
            : CGFloat(cap) * 72 + CGFloat(max(0, cap - 1)) * 10
        return Group {
            if versions.isEmpty {
                Text("All listed versions are already on device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(showsIndicators: versions.count > 5) {
                    LazyVStack(spacing: 10) {
                        ForEach(versions) { v in versionRow(v) }
                    }
                }
                .frame(height: height)
                .clipped()
            }
        }
    }

    private func versionRow(_ v: SourceApp) -> some View {
        let sel = v.id == selectedID
        let has = IPAInbox.has(v)
        let busy = downloading && sel
        return HStack(spacing: 14) {
            Button {
                selectedID = v.id
                if !has && !downloading { Task { await download(v) } }
            } label: {
                ZStack {
                    if busy {
                        Circle().stroke(accent.opacity(0.25), lineWidth: 3)
                        Circle()
                            .trim(from: 0, to: max(0.04, progress))
                            .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    } else {
                        Image(systemName: has ? "checkmark.circle.fill" : "arrow.down.circle")
                            .font(.system(size: 28))
                            .foregroundStyle(accent)
                    }
                }
                .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .disabled(downloading || v.downloadURL == nil)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("v\(v.version)")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text(busy ? "Downloading \(Int(progress * 100))%" : "\(v.sizeMB)  \(ageText(v.updated))")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                if sel {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(accent)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { selectedID = v.id }
        }
        .padding(12)
        // Float on the canvas — no grey card chrome.
        .background(sel ? accent.opacity(0.10) : Color.clear)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(sel ? accent.opacity(0.35) : Color.clear, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var serverDownloadCard: some View {
        let status: DownloadStatus = {
            if downloading { return .downloading }
            if onDevice || progress >= 1 { return .completed }
            if error != nil { return .failed }
            return .waiting
        }()
        let bytesDone = onDevice && completedBytes == 0 ? IPAInbox.size(app) : completedBytes
        let bytesTotal = onDevice && totalBytes == 0 ? max(bytesDone, IPAInbox.size(app)) : totalBytes

        return VStack(alignment: .leading, spacing: 10) {
            KLineDownloadProgressView(
                progress: onDevice ? 1 : progress,
                status: status,
                // Only surface download failures here — never patch/inject messages.
                error: (downloading || (!onDevice && progress < 1)) ? error : nil,
                accentColor: accent,
                speed: speedText.isEmpty ? nil : speedText,
                completedBytes: bytesDone,
                totalBytes: bytesTotal,
                remainingTime: remainingTime,
                samples: speedSamples
            )

            HStack(spacing: 8) {
                Label(source.url.host ?? source.name, systemImage: "globe")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(accent)
                Spacer(minLength: 4)
                if onDevice {
                    Label("On device", systemImage: "sdcard.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.green)
                }
            }
        }
        // Graph floats on the page canvas — no grey card chrome.
        .padding(.vertical, 4)
    }

    private var updateInjectCard: some View {
        let showTransferGraph = patchRunning
            && (patchPhase == .downloadingRepo || patchPhase == .downloadingStore)
            && patchTransfer != nil
        let decryptGraph = patchDecryptGraphState
        let showPhaseRow = !showTransferGraph
            && decryptGraph == nil
            && (patchRunning
                || (patchPhase != .idle && patchPhase != .done && patchPhase != .cancelled))
        let patchPhaseFailed: Bool = {
            if case .failed = patchPhase { return true }
            return false
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(storeOutdated ? "Store update available" : "Decrypt latest & inject")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    if let probe = storeProbe {
                        Text(
                            storeOutdated
                                ? "Repo v\(app.version) → Store v\(probe.storeVersion)"
                                : "Store v\(probe.storeVersion) · inject repo dylibs"
                        )
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else if let storeProbeError {
                        Text(storeProbeError)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    } else {
                        Text("Download latest App Store build, decrypt it, inject repo dylibs.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if patchRunning {
                    Button("Cancel") { cancelPatch() }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                }
            }

            if showTransferGraph, let transfer = patchTransfer {
                // Same Library download card: status, Cur/Avg/Peak speed graph, sizes.
                KLineDownloadProgressView(
                    progress: transfer.progress,
                    status: transfer.status,
                    error: transfer.error,
                    accentColor: accent,
                    speed: transfer.speed.isEmpty ? nil : transfer.speed,
                    completedBytes: transfer.completedBytes,
                    totalBytes: transfer.totalBytes,
                    remainingTime: transfer.remainingTime,
                    samples: transfer.samples
                )
            } else if let decryptGraph {
                // Reuse the same graph chrome for DECRYPT / PACK (not a spinner row).
                KLineDownloadProgressView(
                    progress: decryptGraph.progress,
                    status: decryptGraph.done ? .completed : .downloading,
                    error: nil,
                    accentColor: accent,
                    speed: nil,
                    completedBytes: 0,
                    totalBytes: 0,
                    remainingTime: 0,
                    samples: patchTransfer?.samples ?? [],
                    statusTitle: decryptGraph.title,
                    statusSymbol: decryptGraph.symbol
                )
            } else if showPhaseRow {
                HStack(alignment: .top, spacing: 8) {
                    if case .failed = patchPhase {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .padding(.top, 1)
                    } else if patchPhase != .picking {
                        ProgressView()
                            .tint(accent)
                            .controlSize(.small)
                    }
                    Text(patchMessage.isEmpty ? patchPhaseLabel : patchMessage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(patchPhaseFailed ? Color.orange : Color.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }

            Button {
                startUpdateInject()
            } label: {
                HStack {
                    Image(systemName: "lock.open.fill")
                    Text("Decrypt latest & inject")
                        .font(.system(size: 14, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(.black)
                .background(accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(patchRunning)
            .opacity(patchRunning ? 0.55 : 1)
        }
        // Float on the canvas — no grey card fill.
        .padding(.vertical, 6)
    }

    /// Parsed DECRYPT / PACK progress for the Store update graph.
    private var patchDecryptGraphState: (title: String, symbol: String, progress: Double, done: Bool)? {
        guard patchRunning, patchPhase == .decrypting || patchPhase == .extracting else { return nil }
        let message = patchMessage.isEmpty ? patchPhaseLabel : patchMessage
        let upper = message.uppercased()
        let title: String
        let symbol: String
        if upper.contains("PACK") {
            title = "PACK"
            symbol = "shippingbox.fill"
        } else if patchPhase == .extracting {
            title = "EXTRACT"
            symbol = "shippingbox.fill"
        } else {
            title = "DECRYPT"
            symbol = "lock.open.fill"
        }
        // "DECRYPT 1%" / "PACK 100%" / "Decrypt 100%"
        let percent: Double = {
            if let range = message.range(of: #"(\d+)\s*%"#, options: .regularExpression) {
                let token = String(message[range]).filter(\.isNumber)
                if let value = Double(token) { return min(1, max(0, value / 100)) }
            }
            return patchPhase == .extracting ? 1 : 0.01
        }()
        let done = percent >= 1 && (title == "PACK" || title == "EXTRACT")
        return (title, symbol, percent, done)
    }

    private var patchPhaseLabel: String {
        switch patchPhase {
        case .idle: return ""
        case .probing: return "Checking App Store…"
        case .downloadingRepo: return "Preparing repo IPA…"
        case .downloadingStore: return "Downloading Store IPA…"
        case .decrypting: return "Decrypting…"
        case .extracting: return "Extracting dylibs…"
        case .picking: return "Choose injectables…"
        case .handingOff: return "Opening signer…"
        case .done: return "Ready"
        case .cancelled: return "Cancelled"
        case .failed(let m): return m
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button {
                downloadTapped()
            } label: {
                VStack(spacing: 4) {
                    ZStack {
                        if downloading {
                            Circle().stroke(accent.opacity(0.25), lineWidth: 3)
                            Circle()
                                .trim(from: 0, to: max(0.04, progress))
                                .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        } else {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 26))
                        }
                    }
                    .frame(width: 28, height: 28)
                    Text(downloading ? "\(Int(progress * 100))%" : "Download")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(app.downloadURL == nil && !IPAInbox.has(app) ? .secondary : accent)
                .frame(width: 100)
            }
            .disabled(downloading || patchRunning || (app.downloadURL == nil && !IPAInbox.has(app)))

            UnLCreditFooter(accent: accent)
                .frame(maxWidth: .infinity)

            Button {
                signTapped()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "signature")
                        .font(.system(size: 26))
                        .frame(width: 28, height: 28)
                    Text("Sign IPA")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(app.downloadURL == nil && !IPAInbox.has(app) ? .secondary : accent)
                .frame(width: 100)
            }
            .disabled(patchRunning || (app.downloadURL == nil && !IPAInbox.has(app)))
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .overlay(Rectangle().fill(FlatChrome.hairline).frame(height: 1), alignment: .top)
    }

    private func startUpdateInject() {
        guard !patchRunning else { return }
        patchRunning = true
        error = nil
        patchPhase = .probing
        patchMessage = "Checking App Store…"
        patchTransfer = nil
        pendingPatch = nil
        patchTask?.cancel()
        patchTask = Task {
            do {
                let result = try await RepoPatchPipeline.run(
                    group: group,
                    repoApp: app,
                    onPhase: { phase, message in
                        patchPhase = phase
                        patchMessage = message
                        if phase != .downloadingRepo && phase != .downloadingStore {
                            patchTransfer = nil
                        }
                    },
                    onTransfer: { snapshot in
                        patchTransfer = snapshot
                    }
                )
                guard !Task.isCancelled else {
                    patchPhase = .cancelled
                    patchRunning = false
                    patchTransfer = nil
                    return
                }
                patchRunning = false
                patchTransfer = nil
                if result.candidates.isEmpty {
                    patchPhase = .handingOff
                    patchMessage = result.excludedCount > 0
                        ? "Store already has those injectables — opening signer"
                        : "No injectables in repo IPA — opening decrypted Store build"
                    RepoPatchPipeline.finish(result: result, selected: [])
                    dismiss()
                } else {
                    pendingPatch = result
                    patchPhase = .picking
                    showInjectablePicker = true
                }
            } catch {
                if Task.isCancelled || (error as? RepoPatchPipeline.PipelineError) == .cancelled {
                    patchPhase = .cancelled
                    patchMessage = "Cancelled"
                } else {
                    // Keep patch failures off the download graph's `error` slot —
                    // that field is for IPA download failures only (was triple-showing
                    // "No injectables…" on graph + card + footer).
                    patchPhase = .failed(error.localizedDescription)
                    patchMessage = error.localizedDescription
                }
                patchRunning = false
                patchTransfer = nil
            }
        }
    }

    private func cancelPatch() {
        patchTask?.cancel()
        patchTask = nil
        patchRunning = false
        patchTransfer = nil
        patchPhase = .cancelled
        patchMessage = "Cancelled"
    }

    private func downloadTapped() {
        let target = app
        if IPAInbox.has(target) {
            handoffToSign(IPAInbox.url(for: target))
        } else if !downloading {
            Task { await download(target) }
        }
    }

    private func signTapped() {
        let target = app
        if IPAInbox.has(target) {
            dismiss()
            handoffToSign(IPAInbox.url(for: target))
            return
        }
        let d = PendingIPADownload.current(for: target)
        d.start()
        dismiss()
    }

    private func handoffToSign(_ url: URL) {
        SigningHandoff.shared.send(url, presentSheet: true)
    }

    private func download(_ target: SourceApp? = nil) async {
        let app = target ?? self.app
        downloading = true
        preferVersionsOverGraph = false
        error = nil
        progress = 0
        completedBytes = 0
        totalBytes = 0
        speedText = ""
        remainingTime = 0
        speedSamples = []
        lastSampleAt = nil
        lastSampleBytes = 0
        downloadStartedAt = Date()
        do {
            let dest = try await IPADownloader.shared.download(app) { update in
                Task { @MainActor in self.applyProgress(update) }
            }
            await IPAInbox.storeIcon(for: app)
            onDevice = IPAInbox.has(self.app)
            progress = 1
            if completedBytes == 0 {
                completedBytes = IPAInbox.size(self.app)
                totalBytes = max(totalBytes, completedBytes)
            }
            speedText = ""
            remainingTime = 0
            // Return versions / Store inject — don't leave the sheet stuck on Completed.
            preferVersionsOverGraph = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            handoffToSign(dest)
        } catch {
            self.error = error.localizedDescription
        }
        downloading = false
    }

    @MainActor
    private func applyProgress(_ update: IPADownloader.ByteProgress) {
        progress = update.fraction
        completedBytes = update.bytesWritten
        totalBytes = update.bytesExpected

        let now = Date()
        let elapsed = now.timeIntervalSince1970
        var measured: Double = 0
        if let lastSampleAt {
            let dt = now.timeIntervalSince(lastSampleAt)
            if dt > 0.05 {
                measured = Double(max(0, update.bytesWritten - lastSampleBytes)) / dt
            }
        } else if let downloadStartedAt {
            let dt = now.timeIntervalSince(downloadStartedAt)
            if dt > 0.05 {
                measured = Double(max(0, update.bytesWritten)) / dt
            }
        }

        let shouldSample: Bool = {
            guard let lastSampleAt else { return true }
            return now.timeIntervalSince(lastSampleAt) >= 0.2
                || update.bytesWritten - lastSampleBytes > 256 * 1024
        }()
        if shouldSample {
            speedSamples.append(
                DownloadRuntime.SpeedSample(
                    time: elapsed,
                    bytes: update.bytesWritten,
                    speed: measured
                )
            )
            if speedSamples.count > 400 {
                speedSamples.removeFirst(speedSamples.count - 400)
            }
            lastSampleAt = now
            lastSampleBytes = update.bytesWritten
        }

        if measured > 0 {
            speedText = ByteCountFormatter.string(fromByteCount: Int64(measured), countStyle: .file) + "/s"
            if update.bytesExpected > update.bytesWritten {
                remainingTime = Double(update.bytesExpected - update.bytesWritten) / measured
            } else {
                remainingTime = 0
            }
        } else if update.fraction <= 0 {
            speedText = ""
            remainingTime = 0
        }
    }
}

private struct RepoDetailScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
