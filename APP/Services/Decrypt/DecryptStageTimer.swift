import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Ordered wall-clock marks for decrypt pipeline stages (Store / FairPlay / verify / pack / upload).
struct DecryptStageTimings: Sendable {
    /// Ordered (label, seconds) pairs — labels match log/`meta.stageDurations` keys.
    var stages: [(label: String, seconds: TimeInterval)] = []

    var total: TimeInterval { stages.reduce(0) { $0 + $1.seconds } }

    mutating func append(_ label: String, _ seconds: TimeInterval) {
        let s = max(0, seconds)
        let keepTiny = label == "Upload" || label.hasPrefix("VPS")
        guard s >= 0.0005 || keepTiny else { return }
        stages.append((label, s))
    }

    func seconds(for label: String) -> TimeInterval? {
        stages.first(where: { $0.label.caseInsensitiveCompare(label) == .orderedSame })?.seconds
    }

    /// Collapse Extract/SINF into FairPlay so logs match the five E2E buckets.
    var pipelineBuckets: DecryptStageTimings {
        var out = DecryptStageTimings()
        if let store = seconds(for: "Store") { out.append("Store", store) }
        let fairplay = (seconds(for: "Extract") ?? 0)
            + (seconds(for: "SINF") ?? 0)
            + (seconds(for: "FairPlay") ?? 0)
        if fairplay > 0 { out.append("FairPlay", fairplay) }
        if let verify = seconds(for: "Verify") { out.append("Verify", verify) }
        if let pack = seconds(for: "Pack") { out.append("Pack", pack) }
        if let upload = seconds(for: "Upload") { out.append("Upload", upload) }
        return out
    }

    /// FairPlay + Verify + Pack (excludes Store / Upload) for E2E “Decrypt” share.
    var decryptPipelineSeconds: TimeInterval {
        let buckets = pipelineBuckets
        return (buckets.seconds(for: "FairPlay") ?? 0)
            + (buckets.seconds(for: "Verify") ?? 0)
            + (buckets.seconds(for: "Pack") ?? 0)
    }

    /// `⏱ Store 45.2s · FairPlay 8.1s · Verify 0.4s · Pack 2.1s · Upload 60.3s · Total 116.1s`
    var summaryLine: String {
        let buckets = pipelineBuckets
        guard !buckets.stages.isEmpty else { return "" }
        let parts = buckets.stages.map { "\($0.label) \(Self.format($0.seconds))" }
        return "⏱ " + (parts + ["Total \(Self.format(buckets.total))"]).joined(separator: " · ")
    }

    /// Same denominator for every share % — bucket wall times / `pipelineBuckets.total`.
    /// Labels whether upload is in that denominator (web jobs) or excluded (on-device decrypt).
    var shareLine: String {
        let buckets = pipelineBuckets
        let totalSecs = buckets.total
        guard totalSecs > 0.0005, !buckets.stages.isEmpty else { return "" }

        let hasUpload = (buckets.seconds(for: "Upload") ?? 0) > 0
        let hasStore = (buckets.seconds(for: "Store") ?? 0) > 0
        let denomLabel: String
        if hasUpload {
            denomLabel = "of job total (incl. upload)"
        } else if hasStore {
            denomLabel = "of job total (upload excluded)"
        } else {
            denomLabel = "of decrypt total (upload excluded)"
        }

        // Always percentage against the same `totalSecs` (sum of the parts we show).
        let parts: [String]
        if hasStore || hasUpload {
            var e2e: [String] = []
            if let store = buckets.seconds(for: "Store"), store > 0 {
                e2e.append("Store \(Self.percent(store, of: totalSecs))")
            }
            let decrypt = decryptPipelineSeconds
            if decrypt > 0 {
                e2e.append("Decrypt \(Self.percent(decrypt, of: totalSecs))")
            }
            if let upload = buckets.seconds(for: "Upload"), upload > 0 {
                e2e.append("Upload \(Self.percent(upload, of: totalSecs))")
            }
            parts = e2e
        } else {
            parts = buckets.stages.map { "\($0.label) \(Self.percent($0.seconds, of: totalSecs))" }
        }
        guard !parts.isEmpty else { return "" }
        return "📐 " + parts.joined(separator: " · ") + " · \(denomLabel)"
    }

    /// Compact performance block: user-facing summary first, then diagnostics.
    /// Does not replace `summaryLine` or per-stage `⏱` detail.
    func performanceLines(_ snap: DecryptPerfSnapshot) -> [String] {
        var lines: [String] = []

        // —— User-facing ——
        var counts = "\(max(0, snap.decrypted)) decrypted"
        if snap.failed > 0 { counts += " · \(snap.failed) failed" }
        if snap.heuristicRejected > 0 {
            counts += " · \(snap.heuristicRejected) heuristic rejected"
        }
        let binaryPart = snap.binaries == 1
            ? "1 binary"
            : "\(max(0, snap.binaries)) binaries"
        lines.append("📊 \(counts) · \(binaryPart)")

        if snap.sourceBytes > 0 || snap.outputBytes > 0 {
            lines.append(
                "📦 \(Self.formatBytes(snap.sourceBytes)) → \(Self.formatBytes(snap.outputBytes))"
            )
        }

        let share = shareLine
        if !share.isEmpty {
            lines.append(share)
        }

        // —— Diagnostics ——
        var diag: [String] = []
        let fairplaySecs = seconds(for: "FairPlay")
            ?? pipelineBuckets.seconds(for: "FairPlay")
            ?? (total > 0 ? total : 0)
        var throughputBits: [String] = []
        if snap.bytes > 0, fairplaySecs > 0.0005 {
            let avg = (Double(snap.bytes) / 1_048_576.0) / fairplaySecs
            throughputBits.append(String(format: "%.1f MB/s avg", avg))
        }
        if let peak = snap.peakMbps, peak > 0 {
            throughputBits.append(String(format: "peak %.1f MB/s", peak))
        }
        if !throughputBits.isEmpty {
            diag.append("📈 " + throughputBits.joined(separator: " · "))
        }
        if let path = snap.slowestPath, let secs = snap.slowestSeconds, secs > 0.0005 {
            let short = (path as NSString).lastPathComponent
            let label = short.isEmpty ? path : short
            diag.append("🐢 slowest: \(label) \(Self.format(secs))")
        }
        if snap.pagesTotal > 0 {
            diag.append("📄 pages \(snap.pagesOk)/\(snap.pagesTotal) remapped")
        }
        if !snap.modeWins.isEmpty || snap.ledgerSliceCount > 0 {
            let ranked = snap.modeWins.sorted {
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.key < $1.key
            }
            let parts = ranked.map { "\($0.key) ×\($0.value)" }
            var path = "🧬 won: " + (parts.isEmpty ? "—" : parts.joined(separator: " · "))
            if snap.ledgerSliceCount > 0 {
                path += " · \(snap.ledgerSliceCount) slice(s)"
            }
            // mode-fallbacks = prior attempts before a win (not failed slices).
            path += " · mode-fallbacks \(max(0, snap.modeFallbacks))"
            path += " · skipped \(max(0, snap.modeSkipped)) (not failures)"
            diag.append(path)
            diag.append("🧾 expand a binary → slice for raw attempt history")
        }
        if let device = snap.deviceLine, !device.isEmpty {
            diag.append("📱 \(device)")
        }
        if !diag.isEmpty {
            lines.append("— diagnostics —")
            lines.append(contentsOf: diag)
        }

        return lines
    }

    /// Back-compat single-line helper (first 📊 line only).
    func performanceSummary(bytes: Int64, binaries: Int, decrypted: Int) -> String {
        performanceLines(
            DecryptPerfSnapshot(bytes: bytes, binaries: binaries, decrypted: decrypted)
        ).first ?? ""
    }

    /// JSON-friendly map for job meta (`stageDurations`).
    var metaDictionary: [String: Double] {
        let buckets = pipelineBuckets
        var out: [String: Double] = [:]
        for stage in buckets.stages {
            out[stage.label.lowercased()] = (stage.seconds * 1000).rounded() / 1000
        }
        out["total"] = (buckets.total * 1000).rounded() / 1000
        return out
    }

    static func format(_ t: TimeInterval) -> String {
        if t < 1 { return String(format: "%.0fms", t * 1000) }
        if t < 60 { return String(format: "%.1fs", t) }
        let m = Int(t) / 60
        let s = Int(t) % 60
        return String(format: "%dm %02ds", m, s)
    }

    static func percent(_ part: TimeInterval, of total: TimeInterval) -> String {
        guard total > 0 else { return "0%" }
        let pct = Int(((part / total) * 100).rounded())
        return "\(pct)%"
    }

    static func formatBytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useKB, .useGB]
        return formatter.string(fromByteCount: max(0, value))
    }

    /// Compact device context for decrypt logs.
    static func deviceContextLine() -> String {
        var model = "device"
        var uts = utsname()
        uname(&uts)
        withUnsafePointer(to: &uts.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                let id = String(cString: $0)
                if !id.isEmpty { model = id }
            }
        }
        #if canImport(UIKit)
        let os = "iOS \(UIDevice.current.systemVersion)"
        #else
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        #endif
        let memGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
        let mem = String(format: "%.0f GB", memGB.rounded())
        let cores = ProcessInfo.processInfo.activeProcessorCount
        return "\(model) · \(os) · \(mem) · \(cores) cores"
    }
}

/// Inputs for the compact post-DONE performance block.
struct DecryptPerfSnapshot: Sendable {
    var bytes: Int64 = 0
    var binaries: Int = 0
    var decrypted: Int = 0
    var failed: Int = 0
    var plain: Int = 0
    var heuristicRejected: Int = 0
    var sourceBytes: Int64 = 0
    var outputBytes: Int64 = 0
    var slowestPath: String? = nil
    var slowestSeconds: TimeInterval? = nil
    var peakMbps: Double? = nil
    var pagesOk: UInt64 = 0
    var pagesTotal: UInt64 = 0
    /// Aggregated winning FairPlay modes: `"R/cryptid2": 34`.
    var modeWins: [String: Int] = [:]
    /// Sum of this-slice fallback attempts (modes run before the winning one). Not failed slices.
    var modeFallbacks: Int = 0
    /// Modes never run because a cid was already doomed (not failures).
    var modeSkipped: Int = 0
    var ledgerSliceCount: Int = 0
    var deviceLine: String? = DecryptStageTimings.deviceContextLine()
}

/// Sequential stage stopwatch — `enter` closes the previous mark.
final class DecryptStageTimer: @unchecked Sendable {
    private let lock = NSLock()
    private var current: (label: String, at: Date)?
    private var timings = DecryptStageTimings()

    func enter(_ label: String) {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        if let cur = current {
            timings.append(cur.label, now.timeIntervalSince(cur.at))
        }
        current = (label, now)
    }

    @discardableResult
    func finish() -> DecryptStageTimings {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        if let cur = current {
            timings.append(cur.label, now.timeIntervalSince(cur.at))
            current = nil
        }
        return timings
    }

    var snapshot: DecryptStageTimings {
        lock.lock()
        defer { lock.unlock() }
        return timings
    }
}
