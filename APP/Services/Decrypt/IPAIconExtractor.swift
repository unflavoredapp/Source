import Foundation
import UIKit

/// Pulls the best app icon out of an IPA zip without unpacking the whole archive.
/// Handles loose AppIcon / iTunesArtwork PNGs, CFBundleIconFiles names, and
/// Assets.car-only apps (carve embedded PNG/JPEG renditions).
enum IPAIconExtractor {
    private static let maxIconBytes = 4 * 1024 * 1024

    static func iconPNG(
        from data: Data,
        entries: [FastZipArchive.CentralDirectoryEntry],
        infoPlist: [String: Any],
        appPrefix: String
    ) -> Data? {
        let appEntries = entries.filter { $0.filename.hasPrefix(appPrefix) }
        let imageEntries = appEntries.filter { entry in
            let lower = entry.filename.lowercased()
            return lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg")
        }

        let declared = declaredIconBases(from: infoPlist)

        // 1) Declared CFBundleIconFiles / CFBundleIconFile names (usually largest last).
        for base in declared {
            let hits = imageEntries.filter { entry in
                let file = (entry.filename as NSString).lastPathComponent
                let stem = (file as NSString).deletingPathExtension
                return stem == base
                    || stem.hasPrefix(base + "@")
                    || stem.hasPrefix(base + "~")
                    || file.hasPrefix(base)
            }
            if let best = pickLargest(hits),
               let png = extractImage(from: data, entry: best) {
                return png
            }
        }

        // 2) Loose AppIcon* / iTunesArtwork* / Icon* under the .app (any depth).
        let named = imageEntries.filter { entry in
            let file = ((entry.filename as NSString).lastPathComponent).lowercased()
            return file.hasPrefix("appicon")
                || file.hasPrefix("itunesartwork")
                || file.contains("appicon")
                || (file.hasPrefix("icon") && (file.hasSuffix(".png") || file.hasSuffix(".jpg") || file.hasSuffix(".jpeg")))
        }
        if let best = pickLargest(named),
           let png = extractImage(from: data, entry: best) {
            return png
        }

        // 3) Assets.car — modern apps often keep icons only in the catalog.
        if let carEntry = appEntries.first(where: {
            ($0.filename as NSString).lastPathComponent == "Assets.car"
        }),
           carEntry.uncompressedSize > 0,
           carEntry.uncompressedSize < 80 * 1024 * 1024,
           let carData = try? FastZipArchive.extractSingleEntry(from: data, entry: carEntry),
           let carved = bestIconFromAssetCatalog(carData, preferredNames: declared + ["AppIcon", "AppIcon60x60", "Icon"]) {
            return carved
        }

        // 4) Last resort: largest square-ish image sitting at the .app root.
        let rootImages = imageEntries.filter { entry in
            let rest = String(entry.filename.dropFirst(appPrefix.count))
            return !rest.contains("/")
        }
        if let best = pickLargest(rootImages),
           let png = extractImage(from: data, entry: best) {
            return png
        }

        return nil
    }

    // MARK: - Plist names

    private static func declaredIconBases(from info: [String: Any]) -> [String] {
        var bases: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            guard let icons = info[key] as? [String: Any],
                  let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] else { continue }
            if let files = primary["CFBundleIconFiles"] as? [String] {
                bases.append(contentsOf: files.reversed())
            }
            if let name = primary["CFBundleIconName"] as? String, !name.isEmpty {
                bases.append(name)
            }
        }
        if let files = info["CFBundleIconFiles"] as? [String] {
            bases.append(contentsOf: files.reversed())
        }
        if let file = info["CFBundleIconFile"] as? String, !file.isEmpty {
            bases.append((file as NSString).deletingPathExtension)
        }
        // Prefer unique order, keep first occurrence (already reversed = largest first).
        var seen = Set<String>()
        return bases.filter { seen.insert($0).inserted }
    }

    // MARK: - Zip helpers

    private static func pickLargest(_ entries: [FastZipArchive.CentralDirectoryEntry]) -> FastZipArchive.CentralDirectoryEntry? {
        entries
            .filter { $0.uncompressedSize > 0 && $0.uncompressedSize < maxIconBytes }
            .max(by: { $0.uncompressedSize < $1.uncompressedSize })
    }

    private static func extractImage(from data: Data, entry: FastZipArchive.CentralDirectoryEntry) -> Data? {
        guard let raw = try? FastZipArchive.extractSingleEntry(from: data, entry: entry),
              !raw.isEmpty,
              UIImage(data: raw) != nil else { return nil }
        // Normalize to PNG so callers can always treat iconPNG as PNG bytes.
        if raw.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return raw }
        return UIImage(data: raw)?.pngData() ?? raw
    }

    // MARK: - Assets.car carving

    private static func bestIconFromAssetCatalog(_ car: Data, preferredNames: [String]) -> Data? {
        let images = carveImages(from: car)
        guard !images.isEmpty else { return nil }

        // Prefer images whose nearby catalog name looks like an app icon.
        let namedHits = images.filter { candidate in
            preferredNames.contains { name in
                nameRangeNear(name, in: car, around: candidate.offset)
            }
        }
        let pool = namedHits.isEmpty ? images : namedHits

        // Score: square, typical icon pixel sizes, prefer larger but not huge.
        let scored = pool.compactMap { candidate -> (score: Int, png: Data)? in
            guard let image = UIImage(data: candidate.data) else { return nil }
            let w = Int(image.size.width * image.scale)
            let h = Int(image.size.height * image.scale)
            guard w > 20, h > 20 else { return nil }
            let squareBonus = abs(w - h) <= max(2, w / 20) ? 5000 : 0
            let sizeBonus: Int
            switch max(w, h) {
            case 120, 180, 152, 167, 1024: sizeBonus = 3000
            case 76, 80, 87, 40, 60, 29: sizeBonus = 1500
            case 100...512: sizeBonus = 2000
            case 513...2048: sizeBonus = 1000
            default: sizeBonus = 100
            }
            let area = min(w * h, 2_000_000)
            return (squareBonus + sizeBonus + area / 100, candidate.data)
        }
        .sorted { $0.score > $1.score }

        guard let best = scored.first else { return nil }
        if best.png.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return best.png }
        return UIImage(data: best.png)?.pngData() ?? best.png
    }

    private static func nameRangeNear(_ name: String, in data: Data, around offset: Int) -> Bool {
        guard !name.isEmpty, let needle = name.data(using: .utf8) else { return false }
        let window = 4096
        let start = max(0, offset - window)
        let end = min(data.count, offset + window)
        return data.range(of: needle, options: [], in: start..<end) != nil
    }

    private struct CarvedImage {
        let offset: Int
        let data: Data
    }

    private static func carveImages(from data: Data) -> [CarvedImage] {
        var results: [CarvedImage] = []
        results.append(contentsOf: carvePNGs(from: data))
        results.append(contentsOf: carveJPEGs(from: data))
        // Cap work for huge catalogs.
        if results.count > 64 {
            results = Array(results.sorted { $0.data.count > $1.data.count }.prefix(64))
        }
        return results
    }

    private static func carvePNGs(from data: Data) -> [CarvedImage] {
        let sig = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var results: [CarvedImage] = []
        var searchStart = 0
        while searchStart + 8 < data.count, results.count < 48 {
            guard let range = data.range(of: sig, options: [], in: searchStart..<data.count) else { break }
            let start = range.lowerBound
            guard let end = pngEndOffset(in: data, from: start), end > start else {
                searchStart = start + 8
                continue
            }
            let slice = data.subdata(in: start..<end)
            if slice.count >= 100, slice.count < maxIconBytes, UIImage(data: slice) != nil {
                results.append(CarvedImage(offset: start, data: slice))
            }
            searchStart = end
        }
        return results
    }

    /// Walk PNG chunks from signature until IEND.
    private static func pngEndOffset(in data: Data, from start: Int) -> Int? {
        var offset = start + 8
        while offset + 8 <= data.count {
            // PNG chunk lengths are big-endian.
            let beLength = Int(
                (UInt32(data[offset]) << 24)
                    | (UInt32(data[offset + 1]) << 16)
                    | (UInt32(data[offset + 2]) << 8)
                    | UInt32(data[offset + 3])
            )
            let typeStart = offset + 4
            guard typeStart + 4 <= data.count else { return nil }
            let type = String(data: data.subdata(in: typeStart..<typeStart + 4), encoding: .ascii) ?? ""
            let chunkTotal = 4 + 4 + beLength + 4 // len + type + data + crc
            guard beLength >= 0, offset + chunkTotal <= data.count, chunkTotal < maxIconBytes else { return nil }
            // Defensive: absurd lengths mean we didn't find a real PNG.
            if beLength > 16 * 1024 * 1024 { return nil }
            offset += chunkTotal
            if type == "IEND" { return offset }
        }
        return nil
    }

    private static func carveJPEGs(from data: Data) -> [CarvedImage] {
        let soi = Data([0xFF, 0xD8, 0xFF])
        var results: [CarvedImage] = []
        var searchStart = 0
        while searchStart + 4 < data.count, results.count < 24 {
            guard let range = data.range(of: soi, options: [], in: searchStart..<data.count) else { break }
            let start = range.lowerBound
            // Find EOI 0xFFD9 within a reasonable window.
            let maxScan = min(data.count, start + maxIconBytes)
            var end: Int?
            var i = start + 3
            while i + 1 < maxScan {
                if data[i] == 0xFF, data[i + 1] == 0xD9 {
                    end = i + 2
                    break
                }
                i += 1
            }
            if let end, end - start >= 200 {
                let slice = data.subdata(in: start..<end)
                if UIImage(data: slice) != nil {
                    results.append(CarvedImage(offset: start, data: slice))
                }
                searchStart = end
            } else {
                searchStart = start + 3
            }
        }
        return results
    }
}
