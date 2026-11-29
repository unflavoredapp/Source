//
// Brand: UNlicense
//  StorageCleaner.swift
//  Keeps UNlicense from slowly eating the phone: old inbox IPAs, extra signed builds,
//  leftover Downloads, and temp folders. Runs quietly at most twice a day.
//

import Foundation
import SwiftUI

nonisolated enum StorageCleaner {
    static let enabledKey = "APP.autoClean"
    static let daysKey = "APP.autoCleanDays"
    static let lastKey = "APP.autoCleanLast"
    static let freedKey = "APP.autoCleanFreed"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var keepDays: Int { max(1, UserDefaults.standard.object(forKey: daysKey) as? Int ?? 14) }

    static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0 }
        var total: Int64 = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        }
        return total
    }

    /// Everything UNlicense could clean right now, for the Settings readout.
    static func reclaimable() -> Int64 {
        var n: Int64 = 0
        n += staleIPAs(in: AppPaths.dir("inbox"), days: keepDays).reduce(0) { $0 + $1.size }
        n += staleIPAs(in: downloadsDir, days: keepDays).reduce(0) { $0 + $1.size }
        n += extraSignedBytesEstimate()
        return n
    }

    private static var downloadsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
    }

    private static func staleIPAs(in dir: URL, days: Int) -> [(url: URL, size: Int64)] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return [] }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        var out: [(URL, Int64)] = []
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where u.pathExtension.lowercased() == "ipa" {
            let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture
            if m < cutoff { out.append((u, size(of: u))) }
        }
        return out
    }

    private static var signedDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Signing/Signed", isDirectory: true)
    }

    /// Rough estimate of signed builds older than the keep window (without mutating).
    private static func extraSignedBytesEstimate() -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: signedDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return 0 }
        let cutoff = Date().addingTimeInterval(-Double(keepDays) * 86_400)
        var total: Int64 = 0
        for u in files where u.pathExtension.lowercased() == "ipa" {
            let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture
            if m < cutoff { total += size(of: u) }
        }
        return total
    }

    /// Runs the cleanup. `force` ignores the twice-a-day throttle and the on/off switch (the "Clean now" button).
    @discardableResult
    static func run(force: Bool = false) async -> Int64 {
        if !force {
            guard enabled else { return 0 }
            let last = UserDefaults.standard.double(forKey: lastKey)
            if last > 0, Date().timeIntervalSince1970 - last < 12 * 3600 { return 0 }
        }
        let fm = FileManager.default
        var freed: Int64 = 0
        let days = force ? min(keepDays, 7) : keepDays

        // 1 · old downloaded IPAs in inbox + Downloads
        for item in staleIPAs(in: AppPaths.dir("inbox"), days: days)
            + staleIPAs(in: downloadsDir, days: days) {
            try? fm.removeItem(at: item.url)
            try? fm.removeItem(at: URL(fileURLWithPath: item.url.path + ".icon"))
            freed += item.size
        }

        // 2 · extra signed builds: keep the newest two per app (the second one is what rollback uses)
        freed += await MainActor.run { () -> Int64 in
            let store = SigningHistoryStore.shared
            var seen: [String: Int] = [:]
            var n: Int64 = 0
            let ordered = store.records.sorted { $0.date > $1.date }
            for e in ordered {
                let c = (seen[e.bundleId] ?? 0) + 1
                seen[e.bundleId] = c
                if c > 2 {
                    let url = store.outputURL(for: e)
                    n += size(of: url)
                    _ = store.delete(e)
                }
            }
            return n
        }

        // 3 · leftover temp work folders from interrupted signs/unpacks/updates
        let tmp = fm.temporaryDirectory
        for u in (try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let n = u.lastPathComponent
            guard n.hasPrefix("sign-") || n.hasPrefix("Signing-") || n.hasPrefix("meta-")
                    || n.hasPrefix("appupdate-") || n.hasPrefix("native-pack-") || n.contains("-signed-") else { continue }
            let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture
            guard Date().timeIntervalSince(m) > 3600 else { continue }
            freed += size(of: u)
            try? fm.removeItem(at: u)
        }

        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
        UserDefaults.standard.set(freed, forKey: freedKey)
        return freed
    }
}

/// Settings card: auto-clean switch, how long to keep downloads, "Clean now".
struct StorageCleanCard: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @AppStorage(StorageCleaner.enabledKey) private var on = true
    @AppStorage(StorageCleaner.daysKey) private var days = 14
    @AppStorage(StorageCleaner.freedKey) private var lastFreed = 0
    @State private var working = false
    @State private var reclaimable: Int64 = 0

    private func fmt(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    private var panel: Color { Color(.secondarySystemBackground).opacity(0.85) }
    private var hairline: Color { Color.primary.opacity(0.08) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.system(size: 17, weight: .semibold)).foregroundStyle(themeManager.accentColor)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-clean storage").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                    Text(working ? "Cleaning…" : "\(fmt(reclaimable)) can be cleaned" + (lastFreed > 0 ? " · last run freed \(fmt(Int64(lastFreed)))" : ""))
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Toggle("", isOn: $on).labelsHidden().tint(themeManager.accentColor)
            }
            if on {
                Stepper(value: $days, in: 1...90) {
                    Text("Delete downloads older than \(days) day\(days == 1 ? "" : "s")")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            Button {
                working = true
                Task {
                    let n = await StorageCleaner.run(force: true)
                    reclaimable = await Task.detached { StorageCleaner.reclaimable() }.value
                    lastFreed = Int(n); working = false
                }
            } label: {
                Text(working ? "Cleaning…" : "Clean now").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8).background(themeManager.accentColor).clipShape(Capsule())
            }
            .disabled(working)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
        .task { reclaimable = await Task.detached { StorageCleaner.reclaimable() }.value }
    }
}
