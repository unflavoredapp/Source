import Foundation
import SwiftUI

struct IPASource: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var subtitle: String
    /// Asset catalog name when present (e.g. `DelvekIcon`).
    var iconAsset: String?
    /// Fallback monogram when no asset (e.g. TubeVault).
    var monogram: String?
    /// Accent for monogram tile, `#RRGGBB`.
    var accentHex: String
    var catalogCount: Int
    var handle: String
    var seedTerms: [String]

    var accentColor: Color {
        Color(hex: accentHex.hasPrefix("#") ? accentHex : "#\(accentHex)")
    }

    static let defaults: [IPASource] = [
        IPASource(
            id: UUID(uuidString: "A1B2C3D4-0001-4000-8000-000000000001")!,
            name: "ipaLore",
            subtitle: "IPA lore · trusted daily uploads",
            iconAsset: "DelvekIcon",
            monogram: nil,
            accentHex: "34C759",
            catalogCount: 1776,
            handle: "ipaLore",
            seedTerms: ["Netflix", "YouTube", "Spotify", "Instagram", "TikTok", "Disney", "Prime Video", "Hulu"]
        ),
        IPASource(
            id: UUID(uuidString: "A1B2C3D4-0001-4000-8000-000000000002")!,
            name: "TubeVault",
            subtitle: "This repository is dedicated to premium streaming tools and utilities.",
            iconAsset: nil,
            monogram: "TubeVault",
            accentHex: "C41E3A",
            catalogCount: 420,
            handle: "TubeVault",
            seedTerms: ["Twitch", "YouTube", "VLC", "Plex", "Tubi", "Hulu", "Disney+", "Max"]
        )
    ]
}

@MainActor
final class IPASourceStore: ObservableObject {
    static let shared = IPASourceStore()

    @Published private(set) var sources: [IPASource]

    private let storageKey = "ipa_sources_v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           var decoded = try? JSONDecoder().decode([IPASource].self, from: data),
           !decoded.isEmpty {
            var changed = false
            for i in decoded.indices where decoded[i].name == "DELvEK"
                || decoded[i].name == "Delvek"
                || decoded[i].name == "DELvEK.bot"
                || decoded[i].name == "DELvEK.net" {
                decoded[i].name = "ipaLore"
                decoded[i].iconAsset = "DelvekIcon"
                decoded[i].handle = "ipaLore"
                changed = true
            }
            sources = decoded
            if changed { persist() }
        } else {
            sources = IPASource.defaults
            persist()
        }
    }

    func add(_ source: IPASource) {
        sources.append(source)
        persist()
    }

    func update(_ source: IPASource) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[index] = source
        persist()
    }

    func remove(at offsets: IndexSet) {
        sources.remove(atOffsets: offsets)
        persist()
    }

    func remove(id: UUID) {
        sources.removeAll { $0.id == id }
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        sources.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func reset() {
        sources = IPASource.defaults
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(sources) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
