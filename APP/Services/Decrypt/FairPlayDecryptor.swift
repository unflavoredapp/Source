import Foundation

enum FairPlayDecryptor {

    static var candidateGroups: [String] {
        AppGroupDiagnostics.candidateGroups()
    }

    /// Working-directory order (priority verified historically):
    /// 1. App Group container — decrypt has worked here; FairPlay behaves normally
    /// 2. Documents — same data protection; use when the group is not writable
    /// 3. Caches — last resort (mremap_encrypted returns ENOMEM here; avoid if possible)
    static func containerURL() -> URL? {
        if let group = firstWritableGroup() { return group }

        let manager = FileManager.default
        if let docs = manager.urls(for: .documentDirectory, in: .userDomainMask).first {
            let dir = docs.appendingPathComponent("FairPlayedWork", isDirectory: true)
            if (try? manager.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
                return dir
            }
        }

        guard let caches = manager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("FairPlayedWork", isDirectory: true)
        try? manager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Return the first group container that is actually writable.
    private static func firstWritableGroup() -> URL? {
        let manager = FileManager.default
        for group in candidateGroups {
            guard let url = manager.containerURL(forSecurityApplicationGroupIdentifier: group) else { continue }
            let probe = url.appendingPathComponent(".fp-probe-\(UUID().uuidString)", isDirectory: true)
            guard (try? manager.createDirectory(at: probe, withIntermediateDirectories: true)) != nil else { continue }
            try? manager.removeItem(at: probe)
            return url
        }
        return nil
    }

    static var isAvailable: Bool { containerURL() != nil }

    enum DecryptError: LocalizedError {
        case noAppGroup
        case badArchive(String)
        case noPayload
        case notDecryptable(String)
        case noEntitlement
        case zipFailed(String)
        case verifyFailed(String)
        case notEnoughSpace(Int64, Int64)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .noAppGroup:
                return "dc_err_no_appgroup".localized
            case .badArchive(let detail):
                return "dc_err_unzip".localized + " (\(detail))"
            case .noPayload:
                return "dc_err_no_binary".localized
            case .noEntitlement:
                return "dc_err_no_entitlement".localized
            case .notDecryptable(let detail):
                let base = "dc_err_not_decryptable".localized
                return detail.isEmpty ? base : base + "\n" + detail
            case .zipFailed(let detail):
                return "dc_err_copy".localized(detail)
            case .verifyFailed(let detail):
                let base = "dc_err_verify".localized
                return detail.isEmpty ? base : base + "\n" + detail
            case .cancelled:
                return "dc_err_cancelled".localized
            case .notEnoughSpace(let free, let needed):
                let f = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
                let n = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
                return "dc_err_space".localized(f, n)
            }
        }
    }

    struct Outcome {
        let decrypted: Int
        let plain: Int
        let failed: Int
        let outputURL: URL
        let elapsed: TimeInterval
        /// Per-stage wall clocks (Extract / FairPlay / Verify / Pack).
        var stageTimings: DecryptStageTimings = DecryptStageTimings()
        var verificationSummary: String? = nil
        var verificationClean: Bool? = nil
        var encryptedRemaining: Int? = nil
        /// Kernel remapped + pages changed, but entropy/landmark verdict said no.
        var heuristicRejected: Int = 0
        /// Compact performance block lines (`📊` / `📦` / `📐` / …).
        var performanceLines: [String] = []
        /// First `📊` line (back-compat for callers that expect a single string).
        var performanceSummary: String? { performanceLines.first }
        /// Total Mach-O binaries inventoried (encrypted + plain).
        var binaryCount: Int = 0
        /// Sum of inventoried Mach-O file sizes used for MB/s.
        var processedBytes: Int64 = 0
    }

    static func decrypt(
        ipaURL: URL,
        cancelToken: DecryptCancelToken? = nil,
        /// TestFlight / explicit FairPlay callers may bypass the Prefer-AppStoreCTL jailbreak gate.
        bypassCtlPreferGate: Bool = false,
        /// Hand-rolled FairPlay profile for the Store device family that produced this IPA.
        deviceFamily: DeviceFamily = .phone,
        onEvent: (@Sendable (DecryptEvent) -> Void)? = nil
    ) throws -> Outcome {
        let profile = DeviceFamilyFairPlay.profile(for: deviceFamily)
        // Mac Store packages use hand-rolled StoreAgent unwrap (dpInfo) — never FairPlay zip/mremap.
        if deviceFamily == .mac
            || MacPackageDecryptor.shouldUseStoreAgentUnwrap(url: ipaURL, deviceFamily: deviceFamily) {
            throw DecryptError.notDecryptable(
                "dc_err_mac_unwrap".localized
            )
        }
        guard profile.supportsMremap else {
            throw DecryptError.notDecryptable(profile.consoleNote)
        }
        guard let groupRoot = containerURL() else { throw DecryptError.noAppGroup }

        let logHandle = makeDecryptLogHandle()
        defer { try? logHandle?.close() }
        let emit: @Sendable (DecryptEvent) -> Void = { event in
            appendDecryptLog(logHandle, event)
            onEvent?(event)
        }

        let manager = FileManager.default
        let started = Date()
        let stageClock = DecryptStageTimer()
        let stem = ipaURL.deletingPathExtension().lastPathComponent
        let removedStale = purgeWorkDirectories(in: groupRoot)
        if removedStale > 0 {
            emit(.line("purged \(removedStale) stale work dir(s)", .warning))
        }
        let workRoot = groupRoot.appendingPathComponent("fpwork-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: workRoot) }
        try manager.createDirectory(at: workRoot, withIntermediateDirectories: true)

        let sourceSize = (try? manager.attributesOfItem(atPath: ipaURL.path)[.size] as? Int64) ?? 0

        if let capacity = try? groupRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage {
            let needed = sourceSize * 3
            if capacity < needed {
                emit(.line("not enough space: \(capacity) < \(needed)", .failure))
                throw DecryptError.notEnoughSpace(capacity, needed)
            }
        }

        // CDN IPA + FairPlay mremap often returns ENOMEM on jailbreaks (esp. iOS 16.x) and can
        // jetsam the process. When Prefer AppStoreCTL is on, refuse FairPlay for App Store pulls —
        // callers should have routed to CTL already; this is the safety net if they did not.
        let ctlPreferred = UserDefaults.standard.bool(forKey: AppStoreCtl.preferredKey)
        if ctlPreferred {
            emit(.line("note: AppStoreCTL preferred — FairPlay mremap is a last resort on jailbreak", .warning))
        }

        let canExec = fp_exec_memory_available() == 1
        emit(.line("exec-memory (dynamic-codesigning): \(canExec ? "yes" : "NO")", canExec ? .info : .warning))
        guard canExec else {
            emit(.line("abort: current signature lacks dynamic-codesigning; kernel will not decrypt any pages", .failure))
            if EnvironmentDetector.shared.isJailbroken || ctlPreferred {
                emit(.line("hint: use Prefer AppStoreCTL in Install settings for free App Store apps", .warning))
                if ctlPreferred {
                    throw DecryptError.notDecryptable("dc_reason_ctl_preferred".localized)
                }
            }
            throw DecryptError.noEntitlement
        }
        // Prefer CTL + jailbreak: do not attempt mremap on encrypted store IPAs (ENOMEM / jetsam).
        if ctlPreferred, EnvironmentDetector.shared.isJailbroken, !bypassCtlPreferGate {
            emit(.line("abort: AppStoreCTL preferred on jailbreak — skipping FairPlay mremap", .failure))
            emit(.line("use Search › AppStoreCTL to pull + decrypt", .warning))
            throw DecryptError.notDecryptable("dc_reason_ctl_preferred".localized)
        }

        emit(.phase("EXTRACT"))
        stageClock.enter("Extract")
        emit(.line("root    \(groupRoot.path)", .info))
        emit(.line("source  \(ipaURL.lastPathComponent)  \(formatBytes(sourceSize))", .info))
        if IPAUnpack.looksLikeMacPackage(ipaURL) {
            emit(.line("note: filename looks Mac-related — if unwrap is needed, use Mac StoreAgent path", .warning))
        }

        do {
            try IPAUnpack.unpack(source: ipaURL, to: workRoot)
        } catch {
            let detail = error.localizedDescription
            emit(.line("unpack failed: \(detail)", .failure))
            throw DecryptError.badArchive(detail)
        }

        var errBuf = [CChar](repeating: 0, count: 1024)

        if cancelToken?.isCancelled == true {
            emit(.line("cancelled", .warning))
            throw DecryptError.cancelled
        }

        let payloadRoot = workRoot.appendingPathComponent("Payload", isDirectory: true)
        let entries = (try? manager.contentsOfDirectory(atPath: payloadRoot.path)) ?? []
        guard let bundleName = entries.first(where: { $0.hasSuffix(".app") }) else {
            if IPAUnpack.looksLikeMacPackage(ipaURL) {
                emit(.line("no Payload/*.app — Mac packages decrypt via StoreAgent unwrap, not FairPlay extract", .failure))
            } else {
                emit(.line("no Payload/*.app", .failure))
            }
            throw DecryptError.noPayload
        }
        let appDir = payloadRoot.appendingPathComponent(bundleName, isDirectory: true)
        emit(.line("payload  \(bundleName)", .info))

        emit(.phase("SINF"))
        stageClock.enter("SINF")
        emit(.line(profile.consoleNote, .info))
        // One tree walk: encrypted paths for SINF fan-out + slice counts for verify
        // + Mach-O totals for progress (replaces three separate scans).
        let treeFlags = profile.treeFlags
        let inventory = inventoryAppDir(appDir: appDir, treeFlags: treeFlags)
        let encryptedMachOs = inventory.encryptedPaths
        let encryptedSlicesByPath = inventory.encryptedSliceCounts
        let placed = placeManifestSinfs(appDir: appDir)
        if placed > 0 {
            emit(.line("placed \(placed) Manifest SinfPaths", .info))
        }
        let replicated = replicateSinf(appDir: appDir, machos: encryptedMachOs)
        emit(.line("replicated to \(replicated) paths", replicated > 0 ? .info : .warning))

        let total = inventory.machOCount
        let totalBytes = inventory.totalBytes
        emit(.phase("DECRYPT"))
        stageClock.enter("FairPlay")
        emit(.total(total))
        emit(.totalBytes(totalBytes))
        emit(.line("\(total) Mach-O found  \(formatBytes(totalBytes))", .info))
        if !encryptedSlicesByPath.isEmpty {
            emit(.line("\(encryptedSlicesByPath.count) encrypted path(s) before decrypt", .detail))
        }

        var failedCount: Int32 = 0
        var skippedCount: Int32 = 0
        let box = EventBox(emit, cancelToken: cancelToken)
        box.onFailureDetail = { detail in
            Self.noteFailureDetail(detail)
        }

        let decrypted = withExtendedLifetime(box) { () -> Int32 in
            appDir.path.withCString { dir in
                fp_decrypt_tree_ex(
                    dir,
                    { ctx, rel, status, size in
                        guard let ctx, let rel else { return }
                        let box = Unmanaged<EventBox>.fromOpaque(ctx).takeUnretainedValue()
                        let path = String(cString: rel)
                        let bytes = Int64(size)
                        box.noteEntryFinished(path: path, status: status, bytes: bytes)
                        let statusWord = status == 0 ? "ok" : (status == 1 ? "plain" : "fail")
                        // Closing marker so the timeline can keep ledger raw under this binary.
                        box.handler?(.line(
                            "binary: \(path) · status \(statusWord)",
                            status == 0 ? .detail : (status == 1 ? .info : .warning)
                        ))
                        box.handler?(.entry(path, status, bytes))
                    },
                    { ctx, line in
                        guard let ctx, let line else { return }
                        let box = Unmanaged<EventBox>.fromOpaque(ctx).takeUnretainedValue()
                        let text = String(cString: line)
                        box.noteLogLine(text)
                        if text.contains("mremap="), text.contains("pages=") {
                            box.onFailureDetail?(text)
                        }
                        box.handler?(.line(text, .detail))
                    },
                    { ctx in
                        guard let ctx else { return false }
                        let box = Unmanaged<EventBox>.fromOpaque(ctx).takeUnretainedValue()
                        return box.cancelToken?.isCancelled ?? false
                    },
                    Unmanaged.passUnretained(box).toOpaque(),
                    &failedCount,
                    &skippedCount,
                    &errBuf,
                    Int32(errBuf.count),
                    treeFlags
                )
            }
        }

        let documents = manager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let outDir = documents.appendingPathComponent("Decrypted", isDirectory: true)
        try? manager.createDirectory(at: outDir, withIntermediateDirectories: true)

        if decrypted == 0 && failedCount == 0 {
            let timings = stageClock.finish()
            emit(.phase("DONE"))
            emit(.line(skippedCount == 0 ? "no Mach-O binaries found in package" : "package is not encrypted, copied as-is", .warning))
            let copyURL = outDir.appendingPathComponent(ipaURL.lastPathComponent)
            try? manager.removeItem(at: copyURL)
            try manager.copyItem(at: ipaURL, to: copyURL)
            let outSize = (try? manager.attributesOfItem(atPath: copyURL.path)[.size] as? Int64) ?? sourceSize
            let perfLines = Self.emitPerformanceBlock(
                emit: emit,
                timings: timings,
                snap: DecryptPerfSnapshot(
                    bytes: totalBytes,
                    binaries: total,
                    decrypted: 0,
                    failed: 0,
                    plain: Int(skippedCount),
                    heuristicRejected: 0,
                    sourceBytes: sourceSize,
                    outputBytes: outSize,
                    slowestPath: box.slowest?.path,
                    slowestSeconds: box.slowest?.seconds,
                    peakMbps: box.peakMbps > 0 ? box.peakMbps : nil,
                    pagesOk: box.pagesOk,
                    pagesTotal: box.pagesTotal,
                    modeWins: box.modeWins,
                    modeFallbacks: box.modeFallbacks,
                    modeSkipped: box.modeSkipped,
                    ledgerSliceCount: box.ledgerSliceCount
                )
            )
            return Outcome(
                decrypted: 0,
                plain: Int(skippedCount),
                failed: 0,
                outputURL: copyURL,
                elapsed: Date().timeIntervalSince(started),
                stageTimings: timings,
                heuristicRejected: 0,
                performanceLines: perfLines,
                binaryCount: total,
                processedBytes: totalBytes
            )
        }

        if decrypted == -2 {
            emit(.line("cancelled", .warning))
            throw DecryptError.cancelled
        }

        guard decrypted >= 0 else {
            let detail = String(cString: errBuf)
            emit(.line("walk failed: \(detail)", .failure))
            throw DecryptError.badArchive(detail.isEmpty ? "traversal failed" : detail)
        }

        guard decrypted > 0 else {
            let raw = Self.firstFailure ?? ""
            Self.firstFailure = nil
            let detail = Self.humanReason(for: raw)
            emit(.line("main binary rejected by FairPlay", .failure))
            if !raw.isEmpty { emit(.line("  \(raw)", .failure)) }
            if !detail.isEmpty { emit(.line("  → \(detail)", .warning)) }
            if box.heuristicRejected > 0 {
                emit(.line(
                    "\(box.heuristicRejected) slice(s) remapped by the kernel but failed the plaintext verdict — not a ticket mismatch",
                    .warning
                ))
            }
            let lower = raw.lowercased()
            if EnvironmentDetector.shared.isJailbroken,
               Self.isMainDecryptPath(lower),
               lower.contains("errno 12") || lower.contains("cannot allocate memory") || detail.contains("ENOMEM") {
                emit(.line("hint: FairPlay ENOMEM on jailbreak — use AppStoreCTL Prefer for free apps", .warning))
            }
            // Throw a clean LocalizedError — do not re-enter C decrypt / large remaps.
            throw DecryptError.notDecryptable(detail)
        }
        Self.firstFailure = nil
        if box.heuristicRejected > 0 {
            emit(.line(
                "\(box.heuristicRejected) slice(s) were kernel-ok but verdict-rejected (see heuristic rejected lines)",
                .warning
            ))
        }

        // Nested Watch companions are not remapped on phone/pad — drop them
        // before verify/pack so we don't fail on intentionally skipped binaries
        // or ship an IPA that still looks encrypted to host checks.
        if profile.skipNestedWatch {
            let watchDir = appDir.appendingPathComponent("Watch", isDirectory: true)
            if manager.fileExists(atPath: watchDir.path) {
                try? manager.removeItem(at: watchDir)
                emit(.line("omitted nested Watch companion (not decrypted on this device)", .detail))
            }
        }

        // Verify on the unpacked tree before packing — same cryptid/entropy
        // checks without re-inflating crypt ranges from the zip.
        emit(.phase("VERIFY"))
        stageClock.enter("Verify")
        var verificationSummary: String?
        var verificationClean: Bool?
        var encryptedRemaining: Int?
        do {
            let result = try FairPlayVerifier.verify(
                appDir: appDir,
                wasEncrypted: encryptedSlicesByPath,
                skipNestedWatch: profile.skipNestedWatch
            )
            verificationSummary = result.summary
            verificationClean = result.isClean
            encryptedRemaining = result.encryptedRemaining
            let entropyBits = result.files.filter(\.wasEncrypted).prefix(3)
                .map { String(format: "%.2f", $0.entropy) }
                .joined(separator: "/")
            let line = "verify: \(result.summary)"
                + (entropyBits.isEmpty ? "" : " · entropy \(entropyBits)")
            emit(.line(line, result.isClean ? .success : .failure))
            for failure in result.failures.prefix(8) {
                emit(.line("verify failed: \(failure)", .failure))
            }
            if !result.isClean {
                throw DecryptError.verifyFailed(result.summary)
            }
        } catch let error as DecryptError {
            throw error
        } catch {
            emit(.line("verify skipped: \(error.localizedDescription)", .warning))
        }

        emit(.phase("PACK"))
        stageClock.enter("Pack")
        let suffix = failedCount > 0 ? "-PARTIAL" : "-decrypted"
        let outURL = outDir.appendingPathComponent("\(stem)\(suffix).ipa")
        let tempURL = outDir.appendingPathComponent("\(stem)\(suffix)-\(UUID().uuidString).ipa.tmp")
        try? manager.removeItem(at: tempURL)

        let packStatus = workRoot.path.withCString { src in
            tempURL.path.withCString { dst in
                fp_zip_pack(src, dst, &errBuf, Int32(errBuf.count))
            }
        }
        guard packStatus == 0 else {
            let detail = String(cString: errBuf)
            try? manager.removeItem(at: tempURL)
            emit(.line("pack failed: \(detail)", .failure))
            throw DecryptError.zipFailed(detail)
        }
        try? manager.removeItem(at: outURL)
        do {
            try manager.moveItem(at: tempURL, to: outURL)
        } catch {
            try? manager.removeItem(at: tempURL)
            throw DecryptError.zipFailed(error.localizedDescription)
        }

        let size = (try? manager.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0
        emit(.line("wrote \(outURL.lastPathComponent)  \(formatBytes(size))", .success))

        let timings = stageClock.finish()
        emit(.phase("DONE"))
        // Compact perf block — keeps the ⏱ stage detail below unchanged.
        let perfLines = Self.emitPerformanceBlock(
            emit: emit,
            timings: timings,
            snap: DecryptPerfSnapshot(
                bytes: totalBytes,
                binaries: total,
                decrypted: Int(decrypted),
                failed: Int(failedCount),
                plain: Int(skippedCount),
                heuristicRejected: box.heuristicRejected,
                sourceBytes: sourceSize,
                outputBytes: size,
                slowestPath: box.slowest?.path,
                slowestSeconds: box.slowest?.seconds,
                peakMbps: box.peakMbps > 0 ? box.peakMbps : nil,
                pagesOk: box.pagesOk,
                pagesTotal: box.pagesTotal,
                modeWins: box.modeWins,
                modeFallbacks: box.modeFallbacks,
                modeSkipped: box.modeSkipped,
                ledgerSliceCount: box.ledgerSliceCount
            )
        )
        // One-liners for parsers / web meta (Store + Upload added by the orchestrator).
        for stage in timings.stages {
            emit(.line("⏱ \(stage.label) \(DecryptStageTimings.format(stage.seconds))", .detail))
        }

        return Outcome(
            decrypted: Int(decrypted),
            plain: Int(skippedCount),
            failed: Int(failedCount),
            outputURL: outURL,
            elapsed: Date().timeIntervalSince(started),
            stageTimings: timings,
            verificationSummary: verificationSummary,
            verificationClean: verificationClean,
            encryptedRemaining: encryptedRemaining,
            heuristicRejected: box.heuristicRejected,
            performanceLines: perfLines,
            binaryCount: total,
            processedBytes: totalBytes
        )
    }

    /// Emits `⏱` summary + rich compact lines; returns the non-⏱ perf lines for Outcome.
    private static func emitPerformanceBlock(
        emit: @Sendable (DecryptEvent) -> Void,
        timings: DecryptStageTimings,
        snap: DecryptPerfSnapshot
    ) -> [String] {
        if !timings.summaryLine.isEmpty {
            emit(.line(timings.summaryLine, .info))
        }
        let lines = timings.performanceLines(snap)
        for line in lines {
            emit(.line(line, .info))
        }
        return lines
    }

    private struct AppInventory {
        var encryptedPaths: [String] = []
        var encryptedSliceCounts: [String: Int] = [:]
        var machOCount: Int = 0
        var totalBytes: Int64 = 0
    }

    /// Single enumerator producing SINF paths, verify keys, and progress totals.
    private static func inventoryAppDir(appDir: URL, treeFlags: Int32) -> AppInventory {
        var out = AppInventory()
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: appDir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return out }
        let root = appDir.standardizedFileURL.path
        let skipWatch = (treeFlags & Int32(FP_TREE_SKIP_WATCH)) != 0
        for case let fileURL as URL in enumerator {
            // Mirror FP_TREE_SKIP_WATCH: ignore nested Watch companions on phone IPAs.
            if skipWatch, fileURL.pathComponents.contains("Watch") { continue }
            let infos = MachOScanner.scan(fileURL: fileURL)
            guard !infos.isEmpty else { continue }
            var rel = fileURL.standardizedFileURL.path
            if rel.hasPrefix(root) {
                rel = String(rel.dropFirst(root.count))
                if rel.hasPrefix("/") { rel = String(rel.dropFirst()) }
            }
            guard !rel.isEmpty else { continue }
            out.machOCount += 1
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            out.totalBytes += size
            let cryptidNonZero = infos.filter { $0.cryptid != 0 }.count
            if cryptidNonZero > 0 {
                out.encryptedPaths.append(rel)
            }
            let encrypted = infos.filter(\.isEncrypted).count
            if encrypted > 0 {
                out.encryptedSliceCounts[rel] = encrypted
            }
        }
        return out
    }

    private final class EventBox {
        let handler: (@Sendable (DecryptEvent) -> Void)?
        let cancelToken: DecryptCancelToken?
        var onFailureDetail: (@Sendable (String) -> Void)?
        private let lock = NSLock()
        private var heuristicRejectedRaw = 0
        private var starts: [String: Date] = [:]
        private var slowestRaw: (path: String, seconds: TimeInterval)?
        private var peakMbpsRaw: Double = 0
        private var pagesOkRaw: UInt64 = 0
        private var pagesTotalRaw: UInt64 = 0
        private var modeWinsRaw: [String: Int] = [:]
        private var modeFallbacksRaw = 0
        private var modeSkippedRaw = 0
        private var ledgerSliceCountRaw = 0

        var heuristicRejected: Int {
            lock.lock(); defer { lock.unlock() }
            return heuristicRejectedRaw
        }

        var slowest: (path: String, seconds: TimeInterval)? {
            lock.lock(); defer { lock.unlock() }
            return slowestRaw
        }

        var peakMbps: Double {
            lock.lock(); defer { lock.unlock() }
            return peakMbpsRaw
        }

        var pagesOk: UInt64 {
            lock.lock(); defer { lock.unlock() }
            return pagesOkRaw
        }

        var pagesTotal: UInt64 {
            lock.lock(); defer { lock.unlock() }
            return pagesTotalRaw
        }

        var modeWins: [String: Int] {
            lock.lock(); defer { lock.unlock() }
            return modeWinsRaw
        }

        var modeFallbacks: Int {
            lock.lock(); defer { lock.unlock() }
            return modeFallbacksRaw
        }

        var modeSkipped: Int {
            lock.lock(); defer { lock.unlock() }
            return modeSkippedRaw
        }

        var ledgerSliceCount: Int {
            lock.lock(); defer { lock.unlock() }
            return ledgerSliceCountRaw
        }

        init(_ handler: (@Sendable (DecryptEvent) -> Void)?,
             cancelToken: DecryptCancelToken?) {
            self.handler = handler
            self.cancelToken = cancelToken
        }

        /// FPBridge emits the bare relative path (no leading space) when a worker starts a job.
        func noteLogLine(_ text: String) {
            lock.lock()
            defer { lock.unlock() }
            if text.localizedCaseInsensitiveContains("heuristic rejected") {
                heuristicRejectedRaw += 1
            }
            // Prefer compact `ledger:` pages (one per slice) over verbose [DECRYPTED].
            if text.contains("ledger:"), text.contains("pages ") {
                if let match = text.range(of: #"pages (\d+)/(\d+)"#, options: .regularExpression) {
                    let token = String(text[match]).dropFirst("pages ".count)
                    let parts = token.split(separator: "/")
                    if parts.count == 2,
                       let ok = UInt64(parts[0]),
                       let total = UInt64(parts[1]) {
                        pagesOkRaw += ok
                        pagesTotalRaw += total
                    }
                }
                ledgerSliceCountRaw += 1
                // Prefer explicit `fallbacks N` (this-slice prior attempts before win).
                if let fb = text.range(of: #"fallbacks (\d+)"#, options: .regularExpression) {
                    if let n = Int(text[fb].split(separator: " ").last ?? "") {
                        modeFallbacksRaw += n
                    }
                }
                if let skippedMatch = text.range(of: #"skipped (\d+)"#, options: .regularExpression) {
                    if let n = Int(text[skippedMatch].split(separator: " ").last ?? "") {
                        modeSkippedRaw += n
                    }
                }
            }
            // Per-file winning mode: `path: won R/cryptid2 · slices 1 · mode-fallbacks 0`
            if let pathRange = text.range(of: #"path:\s+"#, options: .regularExpression) {
                let rest = text[pathRange.upperBound...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                var modeToken = rest.split(separator: "·", maxSplits: 1, omittingEmptySubsequences: true)
                    .first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if modeToken.hasPrefix("won ") {
                    modeToken = String(modeToken.dropFirst(4))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !modeToken.isEmpty {
                    modeWinsRaw[modeToken, default: 0] += 1
                }
            }
            // Bare path start marker from FPBridge worker (not indented detail).
            guard !text.isEmpty,
                  !text.hasPrefix(" "),
                  !text.hasPrefix("\t"),
                  !text.contains("mremap="),
                  !text.contains("heuristic"),
                  !text.hasPrefix("["),
                  !text.contains(": ")
            else { return }
            starts[text] = Date()
        }

        func noteEntryFinished(path: String, status: Int32, bytes: Int64) {
            lock.lock()
            defer { lock.unlock() }
            let now = Date()
            let started = starts.removeValue(forKey: path) ?? now
            let secs = max(0, now.timeIntervalSince(started))
            if secs > 0.0005 {
                if slowestRaw == nil || secs > (slowestRaw?.seconds ?? 0) {
                    slowestRaw = (path, secs)
                }
                if status == 0, bytes > 0 {
                    let mbps = (Double(bytes) / 1_048_576.0) / secs
                    if mbps > peakMbpsRaw { peakMbpsRaw = mbps }
                }
            }
        }
    }

    /// The C core logs a line per attempt: "R/cryptid2: … mremap=-1(errno …) …".
    /// Prefer the main path (cid2 / native) over EXEC/RX fallback noise.
    nonisolated(unsafe) private static var firstFailure: String?

    /// Main FairPlay path — ticket/ENOMEM conclusions are only safe here.
    private static func isMainDecryptPath(_ lower: String) -> Bool {
        let main = lower.contains("cryptid2") || lower.contains("native/cryptid")
        let fallback = lower.contains("rx/") || lower.contains("exec") || lower.contains("cryptid1")
        return main && !fallback
    }

    private static func noteFailureDetail(_ text: String) {
        let lower = text.lowercased()
        // Only keep failed remaps — successful attempts must not poison diagnosis.
        guard lower.contains("mremap=-1") else { return }
        let incomingMain = isMainDecryptPath(lower)
        if let existing = firstFailure {
            let existingMain = isMainDecryptPath(existing.lowercased())
            if existingMain { return }
            if incomingMain { firstFailure = text }
            return
        }
        firstFailure = text
    }

    private static func humanReason(for raw: String) -> String {
        // Probe can allocate executable memory = signature has dynamic-codesigning; entitlement OK
        let hasEntitlement = fp_exec_memory_available() == 1
        guard !raw.isEmpty else {
            return hasEntitlement ? "" : "dc_reason_entitlement".localized
        }
        let lower = raw.lowercased()
        if !hasEntitlement {
            return "dc_reason_entitlement".localized
        }
        let main = isMainDecryptPath(lower)
        // Ticket / ENOMEM only from the main path. RX/EXEC fallbacks often fail
        // with EPERM on unentitled or already-failed slices — that is not proof
        // the Apple ID is wrong.
        if main {
            if lower.contains("errno 1 ") || lower.contains("operation not permitted")
                || lower.contains("errno 13 ") || lower.contains("permission denied") {
                return "dc_reason_ticket".localized
            }
            if lower.contains("errno 12 ") || lower.contains("cannot allocate memory") {
                return "dc_reason_enomem".localized
            }
        }
        if lower.contains("mremap=0") && lower.contains("pages=0/") {
            return "dc_reason_pages".localized
        }
        if lower.contains("changed=0") {
            return "dc_reason_unchanged".localized
        }
        if lower.contains("unsupported magic") || lower.contains("parse failed") {
            return "dc_reason_parse".localized
        }
        return ""
    }

    private static func formatBytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useKB, .useGB]
        return formatter.string(fromByteCount: value)
    }

    private static func makeDecryptLogHandle() -> FileHandle? {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("Decrypted", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("last-decrypt.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try? FileHandle(forWritingTo: url)
    }

    private static func appendDecryptLog(_ handle: FileHandle?, _ event: DecryptEvent) {
        guard let handle else { return }
        let line: String
        switch event {
        case .phase(let value):
            line = "== \(value)"
        case .line(let text, _):
            line = text
        case .entry(let relativePath, let status, let size):
            line = "[\(status)] \(relativePath)  \(size) bytes"
        case .total(let value):
            line = "targets: \(value)"
        case .totalBytes(let value):
            line = "bytes: \(value)"
        }
        guard let data = (line + "\n").data(using: .utf8) else { return }
        try? handle.write(contentsOf: data)
    }

    @discardableResult
    private static func purgeWorkDirectories(in root: URL) -> Int {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        let cutoff = Date().addingTimeInterval(-3600)
        var removed = 0
        for entry in entries where entry.lastPathComponent.hasPrefix("fpwork-") {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            if let modified, modified > cutoff { continue }
            if (try? manager.removeItem(at: entry)) != nil {
                removed += 1
            }
        }
        return removed
    }

    /// Ensure every Manifest `SinfPaths` entry exists next to the binary fairplayd will open.
    @discardableResult
    private static func placeManifestSinfs(appDir: URL) -> Int {
        let manager = FileManager.default
        let scInfo = appDir.appendingPathComponent("SC_Info", isDirectory: true)
        let manifestURL = scInfo.appendingPathComponent("Manifest.plist")
        guard let data = try? Data(contentsOf: manifestURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let manifest = plist as? [String: Any] else { return 0 }

        let paths = manifest["SinfPaths"] as? [String] ?? []
        guard !paths.isEmpty else { return 0 }

        // Prefer a personalized on-disk sinf (skip universal UUID placeholders).
        let seed: URL? = {
            let candidates = paths.map { appDir.appendingPathComponent($0) }
                .filter { manager.fileExists(atPath: $0.path) }
            if let preferred = candidates.first(where: { !sinfFileLooksUniversal($0) }) {
                return preferred
            }
            if let first = candidates.first { return first }
            guard let contents = try? manager.contentsOfDirectory(
                at: scInfo,
                includingPropertiesForKeys: nil
            ) else { return nil }
            let sinfs = contents.filter { $0.pathExtension.lowercased() == "sinf" }
            return sinfs.first(where: { !sinfFileLooksUniversal($0) }) ?? sinfs.first
        }()
        guard let seed else { return 0 }

        var placed = 0
        for relative in paths {
            // Nested Watch companions on phone IPAs are skipped by the tree walk.
            if relative.hasPrefix("Watch/") { continue }
            let destination = appDir.appendingPathComponent(relative)
            if manager.fileExists(atPath: destination.path) { continue }
            try? manager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if (try? manager.copyItem(at: seed, to: destination)) != nil {
                placed += 1
            }
        }
        return placed
    }

    @discardableResult
    private static func replicateSinf(appDir: URL, machos: [String]) -> Int {
        let manager = FileManager.default
        let manifestURL = appDir.appendingPathComponent("SC_Info/Manifest.plist")
        guard let data = try? Data(contentsOf: manifestURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let manifest = plist as? [String: Any] else { return 0 }

        let sources = manifest["SinfPaths"] as? [String] ?? []
        let existing = sources.map { appDir.appendingPathComponent($0) }
            .filter { manager.fileExists(atPath: $0.path) }
        guard let sourceURL = existing.first(where: { !sinfFileLooksUniversal($0) }) ?? existing.first
        else { return 0 }

        var copied = 0
        let targets = manifest["SinfReplicationPaths"] as? [String] ?? []
        for relative in targets {
            let destination = appDir.appendingPathComponent(relative)
            guard !manager.fileExists(atPath: destination.path) else { continue }
            try? manager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if (try? manager.copyItem(at: sourceURL, to: destination)) != nil {
                copied += 1
            }
        }

        // Gap-fill: Manifest spelling drifts (Extensions vs PlugIns). Plant a
        // SC_Info/<binary>.sinf next to every still-encrypted Mach-O.
        for machoPath in machos {
            let binary = appDir.appendingPathComponent(machoPath)
            let name = binary.lastPathComponent
            let parent = (machoPath as NSString).deletingLastPathComponent
            let sinfRelative = parent.isEmpty
                ? "SC_Info/\(name).sinf"
                : "\(parent)/SC_Info/\(name).sinf"
            let sinf = appDir.appendingPathComponent(sinfRelative)
            guard !manager.fileExists(atPath: sinf.path) else { continue }
            try? manager.createDirectory(
                at: sinf.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if (try? manager.copyItem(at: sourceURL, to: sinf)) != nil {
                copied += 1
            }
        }
        return copied
    }

    /// Universal UUID SINFs (id 0 / all-zero UUID) break FairPlay on free apps like Google.
    private static func sinfFileLooksUniversal(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return false }
        let zeroUUID = Data(repeating: 0, count: 16)
        if data.range(of: zeroUUID) != nil { return true }
        if let ascii = String(data: data, encoding: .ascii),
           ascii.contains("00000000-0000-0000-0000-000000000000") {
            return true
        }
        return false
    }
}
