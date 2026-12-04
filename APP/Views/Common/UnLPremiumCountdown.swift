//
// Brand: UNlicense
//  UnLPremiumCountdown.swift
//  Live premium remaining time (down to the second) under Role.
//

import SwiftUI

/// Compact “Premium · …” line that ticks every second while timed premium is active.
struct UnLPremiumCountdown: View {
    @ObservedObject private var store = InstallFingerprintStore.shared
    /// Compact = account dropdown / chip; regular = Privileges detail list.
    var compact: Bool = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            if let line = Self.line(store: store, now: now) {
                Text(line)
                    .font(.system(
                        size: compact ? 9 : 13,
                        weight: compact ? .bold : .semibold,
                        design: .monospaced
                    ))
                    .foregroundStyle(Self.isActive(store: store, now: now) ? Color.green : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel(line)
            }
        }
    }

    /// Public so Privileges / admin UIs can reuse the same string.
    static func line(store: InstallFingerprintStore, now: Date = Date()) -> String? {
        guard store.premiumEnabled || store.premiumExpiresAt != nil else { return nil }
        if let expires = store.premiumExpiresAt {
            let remaining = Int(expires.timeIntervalSince(now))
            if remaining <= 0 {
                return "unl_premium_expired".localized
            }
            return "unl_premium_prefix".localized + " · " + formatCountdown(remaining)
        }
        // Lifetime / role-gated premium with no expiry.
        if store.premiumEnabled {
            return "unl_premium_prefix".localized + " · " + "unl_premium_lifetime".localized
        }
        return nil
    }

    static func isActive(store: InstallFingerprintStore, now: Date = Date()) -> Bool {
        if let expires = store.premiumExpiresAt {
            return expires > now
        }
        return store.premiumEnabled
    }

    /// `3d 14:32:05` or `14:32:05` — always includes seconds.
    static func formatCountdown(_ totalSeconds: Int) -> String {
        let sec = max(0, totalSeconds)
        let days = sec / 86_400
        let hours = (sec % 86_400) / 3_600
        let minutes = (sec % 3_600) / 60
        let seconds = sec % 60
        let hms = String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        if days > 0 {
            return "\(days)d \(hms)"
        }
        return hms
    }
}
