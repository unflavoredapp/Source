import Foundation

/// Ordered wall-clock marks for decrypt pipeline stages (Store / FairPlay / verify / pack / upload).
struct DecryptStageTimings: Sendable, Equatable {
    /// Ordered (label, seconds) pairs — labels match log/`meta.stageDurations` keys.
    var stages: [(label: String, seconds: TimeInterval)] = []

    var total: TimeInterval { stages.reduce(0) { $0 + $1.seconds } }

    mutating func append(_ label: String, _ seconds: TimeInterval) {
        let s = max(0, seconds)
        guard s >= 0.0005 || label == "Upload" else { return }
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

    /// `⏱ Store 45.2s · FairPlay 8.1s · Verify 0.4s · Pack 2.1s · Upload 60.3s · Total 116.1s`
    var summaryLine: String {
        let buckets = pipelineBuckets
        guard !buckets.stages.isEmpty else { return "" }
        let parts = buckets.stages.map { "\($0.label) \(Self.format($0.seconds))" }
        return "⏱ " + (parts + ["Total \(Self.format(buckets.total))"]).joined(separator: " · ")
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
