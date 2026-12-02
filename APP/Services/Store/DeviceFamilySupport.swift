import Foundation

// MARK: - Persistence

extension DeviceFamily {
    /// Stable persistence / Codable token (not the UI display name).
    var persistenceToken: String { rawValue }

    /// Decode stable tokens and legacy display-string values written before token migration.
    /// Returns `nil` for unknown non-empty strings so callers can fail closed.
    static func decode(_ raw: String?) -> DeviceFamily? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if let family = DeviceFamily(rawValue: trimmed) {
            return family
        }
        // Legacy display-string raw values from #172 / #173 era.
        switch trimmed {
        case "iPhone": return .phone
        case "iPad": return .pad
        case "Mac": return .mac
        case "Apple TV": return .tv
        case "Apple Watch": return .watch
        case "Vision", "Apple Vision": return .vision
        default: return nil
        }
    }

    /// Persist restore helper: missing/empty → legacy phone; unknown token → `nil` (fail closed).
    static func decodePersisted(_ raw: String?) -> DeviceFamily? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .phone
        }
        return decode(raw)
    }
}

// MARK: - Search hygiene

enum SearchHitSource: Sendable {
    /// Results from the family's own iTunes entity / lookup.
    case familyCatalog
    /// Curated / legacy / third-party dumps that are typically iPhone-oriented.
    case curatedOrLegacy
}

extension DeviceFamily {
    /// Whether a search hit should be shown for this family.
    /// Family-catalog hits are trusted; curated/legacy rows must look device-compatible.
    func allowsSearchHit(_ result: iTunesSearchResult, source: SearchHitSource) -> Bool {
        switch self {
        case .phone, .pad:
            return true
        case .mac, .tv, .watch, .vision:
            switch source {
            case .familyCatalog:
                return true
            case .curatedOrLegacy:
                return Self.devicesLookCompatible(result.supportedDevices, with: self)
            }
        }
    }

    static func devicesLookCompatible(_ devices: [String]?, with family: DeviceFamily) -> Bool {
        guard let devices, !devices.isEmpty else { return false }
        switch family {
        case .phone:
            return devices.contains { $0.lowercased().hasPrefix("iphone") }
        case .pad:
            return devices.contains { $0.lowercased().hasPrefix("ipad") }
        case .mac:
            return devices.contains {
                let d = $0.lowercased()
                return d.contains("mac") || d.hasPrefix("imac") || d.hasPrefix("macbook")
            }
        case .tv:
            return devices.contains {
                let d = $0.lowercased()
                return d.contains("appletv") || d.hasPrefix("appletv")
            }
        case .watch:
            return devices.contains { $0.lowercased().hasPrefix("watch") }
        case .vision:
            return devices.contains {
                let d = $0.lowercased()
                return d.contains("reality") || d.contains("xros") || d.contains("vision")
            }
        }
    }

    func filterSearchHits(_ results: [iTunesSearchResult], source: SearchHitSource) -> [iTunesSearchResult] {
        results.filter { allowsSearchHit($0, source: source) }
    }
}

// MARK: - Store asset gate (pre-download)

enum StoreAssetPlatformGate {
    /// Fail before CDN download when the Store bag clearly describes the wrong platform
    /// (or Mac is missing dpInfo required for unwrap).
    static func rejectionReason(
        family: DeviceFamily,
        metadata: [String: Any]?,
        hasDPInfo: Bool
    ) -> String? {
        let platform = normalizedSoftwarePlatform(from: metadata)

        if family == .mac {
            if !hasDPInfo {
                return "Mac download is missing dpInfo (cannot unwrap .pkg)"
            }
            if isIOSPlatformToken(platform) {
                return "Store returned an iOS asset for a Mac download"
            }
            return nil
        }

        if family.requiresPlatformVersionPin, isIOSPlatformToken(platform) {
            return "Store returned an iOS asset for a \(family.displayName) download"
        }
        return nil
    }

    static func normalizedSoftwarePlatform(from metadata: [String: Any]?) -> String {
        guard let metadata else { return "" }
        for key in ["software-platform", "softwarePlatform", "platform", "softwarePlatformId"] {
            if let value = stringValue(metadata[key]), !value.isEmpty {
                return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
        }
        return ""
    }

    static func isIOSPlatformToken(_ platform: String) -> Bool {
        guard !platform.isEmpty else { return false }
        let p = platform.replacingOccurrences(of: " ", with: "")
        return p == "ios"
            || p == "iphoneos"
            || p == "iphone"
            || p == "ipad"
            || p == "ipados"
    }

    private static func stringValue(_ raw: Any?) -> String? {
        switch raw {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }
}

// MARK: - Product-page evid selection

enum ProductPageEvidSelection {
    enum SelectionError: LocalizedError, Equatable {
        case notFound(String)
        case ambiguous(String, Int)

        var errorDescription: String? {
            switch self {
            case .notFound(let platform):
                return "\(platform) purchase configuration has no external version id"
            case .ambiguous(let platform, let count):
                return "\(platform) product page returned \(count) conflicting external version ids"
            }
        }
    }

    /// ipatool parity: exactly one evid, otherwise error (never pick arbitrarily).
    static func select(_ evids: Set<String>, platform: String) throws -> String {
        guard !evids.isEmpty else { throw SelectionError.notFound(platform) }
        guard evids.count == 1, let evid = evids.first else {
            throw SelectionError.ambiguous(platform, evids.count)
        }
        return evid
    }
}

// MARK: - Track id helpers

enum TrackIdentifier {
    /// Returns the identifier when it is already a numeric adam/track id.
    static func numericIfAlreadyResolved(_ appIdentifier: String) -> String? {
        let trimmed = appIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Int(trimmed) != nil else { return nil }
        return trimmed
    }
}

// MARK: - Package platform validation (pure path selection)

enum PackagePlatformValidation {
    enum Outcome: Equatable {
        case valid
        case mismatch(String)
        case impossible(String)
    }

    /// Ordered Info.plist paths to inspect for `expected` (WatchOS prefers nested Watch apps).
    static func infoPlistCandidatePaths(filenames: [String], expected: String) -> [String] {
        let allInfo = filenames.filter { name in
            guard name.hasSuffix("Info.plist") else { return false }
            guard name.contains(".app/") else { return false }
            if name.contains(".appex/") || name.contains("AppClips/") { return false }
            return true
        }

        let isTopLevel: (String) -> Bool = { name in
            let parts = name.split(separator: "/")
            return parts.count == 3
                && parts[0] == "Payload"
                && parts[1].hasSuffix(".app")
                && parts[2] == "Info.plist"
        }

        if expected == "WatchOS" {
            let nestedWatch = allInfo.filter {
                $0.contains("/Watch/") && $0.contains(".app/Info.plist")
            }
            if !nestedWatch.isEmpty {
                return nestedWatch + allInfo.filter(isTopLevel)
            }
            let topLevel = allInfo.filter(isTopLevel)
            if !topLevel.isEmpty { return topLevel }
            return allInfo
        }

        let withoutWatch = allInfo.filter { !$0.contains("/Watch/") }
        let topLevel = withoutWatch.filter(isTopLevel)
        if !topLevel.isEmpty { return topLevel }
        if !withoutWatch.isEmpty { return withoutWatch }
        return []
    }

    static func platformsMatch(_ platforms: [String], expected: String) -> Bool {
        let normalized = Set(
            platforms.map {
                $0.replacingOccurrences(of: " ", with: "").lowercased()
            }
        )
        guard !normalized.isEmpty else { return false }
        let aliases: [String: [String]] = [
            "iPhoneOS": ["iphoneos", "ios"],
            "AppleTVOS": ["appletvos", "tvos"],
            "WatchOS": ["watchos"],
            "XROS": ["xros", "visionos"]
        ]
        let accepted = Set((aliases[expected] ?? [expected]).map { $0.lowercased() })
        return !normalized.isDisjoint(with: accepted)
    }

    /// Evaluate platforms found at candidate paths (in order).
    static func evaluate(
        platformsByPath: [String: [String]],
        candidatePaths: [String],
        expected: String
    ) -> Outcome {
        guard !candidatePaths.isEmpty else {
            return .impossible("Package is missing a readable Info.plist for \(expected) validation")
        }
        var lastPlatforms: [String] = []
        var readAny = false
        for path in candidatePaths {
            guard let platforms = platformsByPath[path] else { continue }
            readAny = true
            lastPlatforms = platforms
            if platformsMatch(platforms, expected: expected) {
                return .valid
            }
        }
        guard readAny else {
            return .impossible("Package is missing a readable Info.plist for \(expected) validation")
        }
        if lastPlatforms.isEmpty {
            return .mismatch("Downloaded package does not declare \(expected) support")
        }
        return .mismatch(
            "Downloaded package does not declare \(expected) support (got \(lastPlatforms.joined(separator: ", ")))"
        )
    }
}
