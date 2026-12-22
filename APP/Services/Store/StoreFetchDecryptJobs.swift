import Foundation

/// Shared Store resolve → download → decrypt helpers (used by repo patch pipeline).
@MainActor
enum StoreFetchDecryptJobs {
    enum JobError: LocalizedError {
        case noAccount
        case notFound(String)
        case downloadFailed(String)
        case decryptFailed(String)
        case timeout(String)

        var errorDescription: String? {
            switch self {
            case .noAccount: return "Sign in to an App Store account in the app first."
            case .notFound(let t): return "App not found: \(t)"
            case .downloadFailed(let t): return "Download failed: \(t)"
            case .decryptFailed(let t): return "Decrypt failed: \(t)"
            case .timeout(let t): return "Timed out: \(t)"
            }
        }
    }

    /// Resolve bundle id, numeric adam/track id, or App Store URL → iTunes result
    /// using signed-in Apple ID storefronts (link country preferred when available).
    static func resolveApp(
        _ target: String,
        deviceFamily: DeviceFamily = .phone
    ) async throws -> iTunesSearchResult {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let store = AppStore.this
        _ = store.activateStorefrontMatchingInput(trimmed)
        let preferred = store.sessionStorefrontCountry
        var regions = store.searchStorefrontCountries
        if !regions.contains(where: { $0.caseInsensitiveCompare(preferred) == .orderedSame }) {
            regions.insert(preferred, at: 0)
        }

        if let trackId = AppStoreLink.extractAdamID(from: trimmed) {
            for country in regions {
                if let hit = try await iTunesClient.shared.lookup(
                    trackId: trackId,
                    countryCode: country,
                    deviceFamily: deviceFamily
                ) {
                    if country.caseInsensitiveCompare(preferred) != .orderedSame {
                        _ = store.selectAccountMatching(countryCode: country)
                    }
                    return hit
                }
            }
        }

        if trimmed.contains("."),
           !trimmed.contains(" "),
           !AppStoreLink.looksLikeStoreURL(trimmed) {
            for country in regions {
                if let hit = try await iTunesClient.shared.lookup(
                    bundleIdentifier: trimmed,
                    countryCode: country,
                    deviceFamily: deviceFamily
                ) {
                    if country.caseInsensitiveCompare(preferred) != .orderedSame {
                        _ = store.selectAccountMatching(countryCode: country)
                    }
                    return hit
                }
            }
        }

        for country in regions {
            if let results = try await iTunesClient.shared.search(
                term: trimmed,
                limit: 5,
                countryCode: country,
                deviceFamily: deviceFamily
            ),
               let first = results.first {
                if country.caseInsensitiveCompare(preferred) != .orderedSame {
                    _ = store.selectAccountMatching(countryCode: country)
                }
                return first
            }
        }

        throw JobError.notFound(trimmed)
    }

    typealias ProgressHandler = (_ message: String, _ percent: Int?) async -> Void
    /// Raw FairPlay / decrypt console lines (same text the in-app Decrypt log shows).
    typealias LogHandler = (_ lines: [String]) async -> Void
    typealias TransferHandler = (_ runtime: DownloadRuntime) async -> Void

    /// History/UI labels are often truncated (`9.49`) while the IPA’s
    /// `CFBundleShortVersionString` is the full store build (`9.49.2`) for the same evid.
    static func versionsCompatible(_ got: String, _ wanted: String) -> Bool {
        let a = got.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty || b.isEmpty { return true }
        if a == b { return true }
        if a.hasPrefix(b + ".") || b.hasPrefix(a + ".") { return true }
        let ac = a.split(separator: ".").map(String.init)
        let bc = b.split(separator: ".").map(String.init)
        let n = min(ac.count, bc.count)
        guard n > 0 else { return false }
        for i in 0..<n {
            if ac[i] == bc[i] { continue }
            if let ai = Int(ac[i]), let bi = Int(bc[i]), ai == bi { continue }
            return false
        }
        return true
    }

    static func fetch(
        app: iTunesSearchResult,
        deviceFamily: DeviceFamily = .phone,
        versionId: String? = nil,
        versionLabel: String? = nil,
        forceRedownload: Bool = false,
        onProgress: @escaping ProgressHandler,
        onTransfer: TransferHandler? = nil
    ) async throws -> URL {
        guard AppStore.this.selectedAccount != nil else { throw JobError.noAccount }

        do {
            let freshness: (account: Account, didReauthenticate: Bool)
            do {
                freshness = try await AppStore.this.ensureFreshStoreSessionResult(force: false)
            } catch {
                freshness = try await AppStore.this.ensureFreshStoreSessionResult(force: true)
            }
            if freshness.didReauthenticate {
                await onProgress("Store session refreshed", 0)
            } else {
                await onProgress("Store session ready", 0)
            }
        } catch {
            throw JobError.downloadFailed(error.localizedDescription)
        }

        // Pin platform evid for Mac/TV/Watch/Vision so we don't fetch the iOS IPA.
        // Fail closed on pin miss (except TV catalog miss, matching UnifiedDownloadManager).
        var pinnedVersionId = versionId?.trimmingCharacters(in: .whitespacesAndNewlines)
        if pinnedVersionId?.isEmpty == true { pinnedVersionId = nil }
        if pinnedVersionId == nil, deviceFamily.requiresPlatformVersionPin, app.trackId > 0 {
            let country = AppStore.this.sessionStorefrontCountry
            do {
                pinnedVersionId = try await StorePlatformVersionLookup.latestExternalVersionID(
                    adamId: app.trackId,
                    countryCode: country,
                    deviceFamily: deviceFamily,
                    bundleId: app.bundleId
                )
            } catch {
                if deviceFamily.allowsUnpinnedCatalogMiss,
                   let lookup = error as? StorePlatformVersionLookup.LookupError {
                    switch lookup {
                    case .appNotFound, .offersNotFound, .missingExternalVersionId, .productVersionNotFound:
                        pinnedVersionId = nil
                    default:
                        throw JobError.downloadFailed(
                            "Could not resolve a \(deviceFamily.displayName) build: \(error.localizedDescription)"
                        )
                    }
                } else {
                    throw JobError.downloadFailed(
                        "Could not resolve a \(deviceFamily.displayName) build: \(error.localizedDescription)"
                    )
                }
            }
        }
        if deviceFamily.requiresPlatformVersionPin,
           (pinnedVersionId ?? "").isEmpty,
           !deviceFamily.allowsUnpinnedCatalogMiss {
            throw JobError.downloadFailed(
                "Could not resolve a \(deviceFamily.displayName) build for download"
            )
        }

        // Use the selected marketing version for the request identity/file name —
        // never the live iTunes "current" version when an older evid was pinned.
        let trimmedLabel = versionLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayVersion = trimmedLabel.isEmpty ? app.version : trimmedLabel

        // Reuse a completed Library IPA when evid (or label) matches.
        // Evid is authoritative — marketing labels often truncate (9.49 vs 9.49.2).
        let wantedEvid = (pinnedVersionId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let reused = UnifiedDownloadManager.shared.findCompletedIPA(
            bundleIdentifier: app.bundleId,
            deviceFamily: deviceFamily,
            versionId: pinnedVersionId,
            versionLabel: displayVersion
        ) {
            // When an evid is pinned, findCompletedIPA already requires an evid match.
            let gotLabel = IPAMetadata.read(at: reused)?.version.trimmingCharacters(in: .whitespacesAndNewlines) ?? displayVersion
            let note = wantedEvid.isEmpty ? gotLabel : "\(gotLabel) · evid \(wantedEvid)"
            await onProgress("Reusing local \(note)", 70)
            return reused
        }
        if forceRedownload {
            let stale = UnifiedDownloadManager.shared.downloadRequests.filter {
                $0.bundleIdentifier == app.bundleId
                    && $0.package.deviceFamily == deviceFamily
                    && !$0.bundleIdentifier.isEmpty
                    && (wantedEvid.isEmpty
                        || ($0.versionId ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == wantedEvid)
            }
            for req in stale {
                UnifiedDownloadManager.shared.cancelDownload(request: req)
                UnifiedDownloadManager.shared.deleteDownload(request: req)
            }
            await onProgress("Refetching \(displayVersion) from App Store…", 0)
        }

        let downloadId = UnifiedDownloadManager.shared.addDownload(
            bundleIdentifier: app.bundleId,
            name: app.trackName,
            version: displayVersion,
            identifier: app.trackId,
            iconURL: app.artworkUrl512,
            versionId: pinnedVersionId,
            price: app.price,
            currency: app.currency,
            deviceFamily: deviceFamily
        )

        guard let request = UnifiedDownloadManager.shared.downloadRequests.first(where: { $0.id == downloadId }) else {
            throw JobError.downloadFailed("could not create download request")
        }
        // If we reused a request, force the evid pin onto it.
        if let pinnedVersionId, request.versionId != pinnedVersionId {
            request.versionId = pinnedVersionId
        }
        // Web / forced refetch — open more parallel Store CDN segments on good links.
        if forceRedownload {
            request.maxConnections = DownloadConnectionSettings.clamp(
                max(request.maxConnections, DownloadConnectionSettings.fastPath)
            )
        }
        // Never start a completed leftover — force a new download cycle.
        if forceRedownload, request.runtime.status == .completed {
            request.runtime.status = .waiting
            request.runtime.progressValue = 0
            request.localFilePath = nil
        }

        let evidNote = pinnedVersionId.map { " · evid \($0)" } ?? ""
        await onProgress("Downloading \(app.trackName) \(displayVersion)\(evidNote)…", 1)
        await onTransfer?(request.runtime)
        UnifiedDownloadManager.shared.startDownload(for: request)

        var lastReported = -1
        let deadline = Date().addingTimeInterval(60 * 45)
        while Date() < deadline {
            try Task.checkCancellation()
            if let live = UnifiedDownloadManager.shared.downloadRequests.first(where: { $0.id == downloadId }) {
                await onTransfer?(live.runtime)
                switch live.runtime.status {
                case .completed:
                    await onProgress("Download 100%", 70)
                    await onTransfer?(live.runtime)
                    if let path = live.localFilePath {
                        return URL(fileURLWithPath: path)
                    }
                    throw JobError.downloadFailed("completed without file path")
                case .failed, .cancelled:
                    throw JobError.downloadFailed(live.runtime.error ?? live.runtime.status.rawValue)
                case .downloading, .waiting, .paused:
                    let raw = max(0, min(100, Int((live.runtime.progressValue * 100).rounded())))
                    let mapped = max(1, Int((Double(raw) / 100.0 * 70.0).rounded()))
                    if mapped != lastReported {
                        lastReported = mapped
                        // Report overall job % only (never "Download 100% · 70%").
                        await onProgress("Downloading \(displayVersion)… \(mapped)%", mapped)
                    }
                }
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw JobError.timeout("download")
    }

    static func decrypt(
        ipaURL: URL,
        expectedVersion: String? = nil,
        allowReuseCompleted: Bool = true,
        onProgress: @escaping ProgressHandler,
        onLog: LogHandler? = nil
    ) async throws -> URL {
        let meta = IPAMetadata.read(at: ipaURL)
        let wanted = expectedVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !wanted.isEmpty,
           let got = meta?.version.trimmingCharacters(in: .whitespacesAndNewlines),
           !got.isEmpty,
           !versionsCompatible(got, wanted) {
            throw JobError.downloadFailed("Downloaded \(got) but requested \(wanted) — refuse wrong IPA")
        }
        DecryptInboxStore.shared.reload()

        func matchingJob() -> DecryptJob? {
            let targetPath = ipaURL.standardizedFileURL.path
            // Prefer exact path / hardlinked Library IPA so marketing-version collisions cannot reuse the wrong job.
            if let byPath = DecryptInboxStore.shared.jobs.first(where: {
                $0.url.standardizedFileURL.path == targetPath
            }) {
                return byPath
            }
            return DecryptInboxStore.shared.jobs.first(where: { candidate in
                if candidate.url.lastPathComponent == ipaURL.lastPathComponent {
                    return true
                }
                guard let meta else { return false }
                let versionOK = wanted.isEmpty
                    ? candidate.metadata.version == meta.version
                    : versionsCompatible(candidate.metadata.version, wanted)
                        || versionsCompatible(candidate.metadata.version, meta.version)
                return candidate.metadata.bundleIdentifier == meta.bundleIdentifier
                    && versionOK
                    && candidate.size == ((try? ipaURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map(Int64.init) ?? candidate.size
            })
        }

        if let existing = matchingJob() {
            // Web decrypt always re-runs FairPlay on the freshly fetched IPA.
            if allowReuseCompleted, existing.state == .completed, let out = existing.outputURL {
                await emitExistingDecryptLog(job: existing, onLog: onLog)
                await onProgress("Decrypt already done (\(existing.metadata.version))", 98)
                return out
            }
            await onProgress("Decrypting \(existing.displayName)…", 72)
            DecryptInboxStore.shared.start(existing)
            return try await waitForDecrypt(job: existing, onProgress: onProgress, onLog: onLog)
        }

        await onProgress("Importing for decrypt…", 71)
        let failures = await DecryptInboxStore.shared.importIPAs(from: [ipaURL])
        if let first = failures.first, !first.lowercased().contains("dup") {
            throw JobError.decryptFailed(first)
        }

        // Never fall back to an unrelated inbox job (that reused wrong versions).
        guard let job = matchingJob() else {
            throw JobError.decryptFailed("import produced no matching job for \(wanted.isEmpty ? "IPA" : wanted)")
        }

        if allowReuseCompleted, job.state == .completed, let out = job.outputURL {
            await emitExistingDecryptLog(job: job, onLog: onLog)
            await onProgress("Decrypt already done (\(job.metadata.version))", 98)
            return out
        }

        await onProgress("Decrypting \(job.displayName)…", 72)
        DecryptInboxStore.shared.start(job)
        return try await waitForDecrypt(job: job, onProgress: onProgress, onLog: onLog)
    }

    private static func waitForDecrypt(
        job: DecryptJob,
        onProgress: @escaping ProgressHandler,
        onLog: LogHandler?
    ) async throws -> URL {
        var lastReported = -1
        var sentLines = 0
        let deadline = Date().addingTimeInterval(60 * 45)
        while Date() < deadline {
            try Task.checkCancellation()
            if let onLog {
                let all = job.log.lines
                if all.count > sentLines {
                    let chunk = all[sentLines..<all.count].map(\.text)
                    sentLines = all.count
                    await onLog(Array(chunk))
                }
            }
            let fraction = job.log.fraction
            let raw = max(0, min(100, Int((fraction * 100).rounded())))
            let mapped = 72 + Int((Double(raw) / 100.0 * 26.0).rounded())
            if mapped != lastReported {
                lastReported = mapped
                let phase = job.log.phase.isEmpty ? "Decrypt" : job.log.phase
                await onProgress("\(phase)… \(mapped)%", mapped)
            }
            switch job.state {
            case .completed:
                if let onLog {
                    let all = job.log.lines
                    if all.count > sentLines {
                        let chunk = all[sentLines..<all.count].map(\.text)
                        sentLines = all.count
                        await onLog(Array(chunk))
                    }
                }
                await onProgress("Decrypt finished", 98)
                if let out = job.outputURL { return out }
                throw JobError.decryptFailed("completed without output")
            case .failed, .cancelled:
                throw JobError.decryptFailed(job.message ?? job.state.title)
            case .running, .ready, .importing:
                break
            }
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        throw JobError.timeout("decrypt")
    }

    /// Push whatever FairPlay transcript we still have (in-memory or last-decrypt.log).
    private static func emitExistingDecryptLog(job: DecryptJob, onLog: LogHandler?) async {
        guard let onLog else { return }
        let live = job.log.lines.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !live.isEmpty {
            await onLog(live)
            return
        }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Decrypted", isDirectory: true)
            .appendingPathComponent("last-decrypt.log")
        guard
            let text = try? String(contentsOf: url, encoding: .utf8),
            !text.isEmpty
        else { return }
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        await onLog(Array(lines.suffix(250)))
    }

    struct FetchDecryptResult: Sendable {
        let url: URL
        var timings: DecryptStageTimings
    }

    static func fetchAndDecrypt(
        _ target: String,
        deviceFamily: DeviceFamily = .phone,
        versionId: String? = nil,
        versionLabel: String? = nil,
        forceFresh: Bool = false,
        onProgress: @escaping ProgressHandler,
        onLog: LogHandler? = nil
    ) async throws -> FetchDecryptResult {
        var timings = DecryptStageTimings()
        let app = try await resolveApp(target, deviceFamily: deviceFamily)
        let trimmedLabel = versionLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = trimmedLabel.isEmpty ? app.version : trimmedLabel
        let evid = versionId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if forceFresh, evid.isEmpty {
            throw JobError.downloadFailed("Missing App Store evid — pick a version before decrypting")
        }
        await onProgress(
            "Resolved \(app.trackName) (\(app.bundleId)) · \(deviceFamily.displayName) · \(label)"
                + (evid.isEmpty ? "" : " · evid \(evid)"),
            0
        )
        let storeStarted = Date()
        let package = try await fetch(
            app: app,
            deviceFamily: deviceFamily,
            versionId: versionId,
            versionLabel: versionLabel,
            forceRedownload: forceFresh,
            onProgress: onProgress
        )
        let storeSecs = Date().timeIntervalSince(storeStarted)
        timings.append("Store", storeSecs)
        await onLog?(["Store \(DecryptStageTimings.format(storeSecs))"])
        if deviceFamily == .mac || package.pathExtension.lowercased() == "pkg" {
            // Mac packages are unwrapped during download — nothing more to decrypt.
            await onProgress("Mac package unwrapped", 98)
            if !timings.summaryLine.isEmpty {
                await onLog?([timings.summaryLine])
            }
            return FetchDecryptResult(url: package, timings: timings)
        }
        let packageVersion = IPAMetadata.read(at: package)?
            .version
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !packageVersion.isEmpty, !versionsCompatible(packageVersion, label) {
            if evid.isEmpty {
                // Drop the bad Library row so the next attempt cannot reuse it.
                if let bad = UnifiedDownloadManager.shared.downloadRequests.first(where: {
                    $0.localFilePath == package.path
                }) {
                    UnifiedDownloadManager.shared.deleteDownload(request: bad)
                }
                throw JobError.downloadFailed("Store returned \(packageVersion) but requested \(label)")
            }
            // evid pin is authoritative — history labels are often truncated (9.49 vs 9.49.2).
            await onProgress("Store IPA \(packageVersion) · requested label \(label) · evid \(evid)", 70)
        }
        let decryptVersion = packageVersion.isEmpty ? label : packageVersion
        await onProgress("Downloaded \(decryptVersion) — starting decrypt", 70)

        // Capture FairPlay stage lines (FairPlay / Verify / Pack) while decrypt runs.
        var fairplayStages: [(String, TimeInterval)] = []
        let output = try await decrypt(
            ipaURL: package,
            expectedVersion: decryptVersion,
            allowReuseCompleted: !forceFresh,
            onProgress: onProgress,
            onLog: { lines in
                for line in lines {
                    if let parsed = Self.parseTimingLine(line) {
                        fairplayStages.append(parsed)
                    }
                }
                if let onLog { await onLog(lines) }
            }
        )
        for (label, seconds) in fairplayStages {
            // Prefer the primary buckets; skip duplicate Extract/SINF detail if FairPlay already present.
            if ["FairPlay", "Verify", "Pack", "Extract", "SINF"].contains(label) {
                timings.append(label, seconds)
            }
        }
        return FetchDecryptResult(url: output, timings: timings)
    }

    /// Parses `FairPlay 8.1s` / `Verify 400ms`, including older lines prefixed with a clock.
    private static func parseTimingLine(_ line: String) -> (String, TimeInterval)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = trimmed.hasPrefix("⏱")
            || trimmed.lowercased().hasPrefix("timing:")
            || ["Store", "Extract", "SINF", "FairPlay", "Verify", "Pack", "Upload"].contains(where: { trimmed.hasPrefix($0 + " ") })
        guard plain else { return nil }
        let body = trimmed
            .replacingOccurrences(of: "⏱", with: "")
            .replacingOccurrences(of: "timing:", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Summary lines contain " · " — skip those here.
        guard !body.contains("·") else { return nil }
        let parts = body.split(whereSeparator: { $0.isWhitespace })
        guard parts.count >= 2 else { return nil }
        let label = String(parts[0])
        let raw = String(parts[1]).lowercased()
        let seconds: TimeInterval
        if raw.hasSuffix("ms"), let ms = Double(raw.dropLast(2)) {
            seconds = ms / 1000
        } else if raw.hasSuffix("s"), let s = Double(raw.dropLast()) {
            seconds = s
        } else if let s = Double(raw) {
            seconds = s
        } else {
            return nil
        }
        return (label, seconds)
    }
}
