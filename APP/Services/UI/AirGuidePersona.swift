import Foundation

/// AirGuide’s voice — dry, fast, loyal to the phone. Not a corporate chatbot.
enum AirGuidePersona {
    static let name = "AirGuide"
    static let tagline = "I live on this phone. Wi‑Fi just keeps me current."
    static let tone = "sharp, calm, a little cocky — short sentences, zero fluff"

    /// Opening line when the AirGuide screen appears.
    static func greeting(network: AirGuideStore.NetworkKind, packVersion: Int) -> String {
        switch network {
        case .wifi:
            return "Wi‑Fi’s up. Ask me anything AirShare — I’ll answer from the pack on this device."
        case .cellular:
            return "You’re on data. I’ll still answer locally; pack updates wait for Wi‑Fi unless you Sync Now."
        case .other:
            return "You’re online. I still think on-device — network only refreshes my notes."
        case .offline:
            return "No signal? Fine. I’m already here — pack v\(packVersion), no cloud required."
        }
    }

    static func searchingBlurb(query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return "Browse the topics, or type what broke." }
        return "Looking for “\(q)” in my local notes…"
    }

    static func noMatchLine(query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return "Nothing loaded. That’s on me — Sync Now when you have Wi‑Fi." }
        return "Got nothing sharp for “\(q)”. Try sign, import, license, decrypt, or install."
    }

    static func replyLead(for title: String) -> String {
        "Here’s the cut on \(title):"
    }

    // MARK: Status / sync voice

    static func offlineStatus() -> String {
        "Offline. Using the pack already on this phone — I’m not stuck without Wi‑Fi."
    }

    static func waitingForWifi() -> String {
        "Holding for Wi‑Fi. Auto-sync doesn’t burn your data unless you say so."
    }

    static func syncing(overWifi: Bool) -> String {
        overWifi
            ? "Pulling a fresher pack over Wi‑Fi. Stay put — this is quick."
            : "Pulling a fresher pack over data. You asked for Sync Now, so we’re doing it."
    }

    static func syncSuccess(version: Int, overWifi: Bool) -> String {
        overWifi
            ? "Updated over Wi‑Fi. Pack v\(version) is on-device now."
            : "Updated over data. Pack v\(version) locked in locally."
    }

    static func keptLocalNewer(version: Int) -> String {
        "Server was behind. Kept my on-device pack v\(version) — I don’t downgrade."
    }

    static func syncFailed(_ detail: String) -> String {
        "Sync flubbed (\(detail)). Still answering from the local pack."
    }

    static func sourceLabel(packVersion: Int, lastSync: Date?) -> String {
        if let lastSync {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            let rel = formatter.localizedString(for: lastSync, relativeTo: Date())
            return "Local pack v\(packVersion) · last topped up \(rel)"
        }
        return "Local pack v\(packVersion) · factory notes, ready to talk"
    }
}
