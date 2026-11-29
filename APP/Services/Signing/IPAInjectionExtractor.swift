import Foundation

/// Pulls injectable `.dylib` / `.framework` payloads out of a (usually repo) IPA
/// so they can be re-injected into a freshly decrypted Store IPA.
enum IPAInjectionExtractor {
    struct Extracted: Sendable {
        let url: URL
        let name: String
        let isFramework: Bool
    }

    enum ExtractError: LocalizedError {
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Could not read IPA for dylib extraction."
            case .empty: return "No injectables found in the repo IPA."
            }
        }
    }

    /// Apple / system framework names that should never be re-injected as tweaks.
    private static let skipNames: Set<String> = [
        "foundation", "uikit", "swiftui", "combine", "corefoundation", "coregraphics",
        "coredata", "coreanimation", "quartzcore", "metal", "metalkit", "avfoundation",
        "avkit", "mapkit", "storekit", "webkit", "safariservices", "messageui",
        "contacts", "contactsuis", "photos", "photosui", "healthkit", "homekit",
        "cloudkit", "gamekit", "spritekit", "scenekit", "arkit", "realitykit",
        "accelerate", "libswiftcore", "libswiftswiftondemandresources",
        "cydia",
    ]

    /// Injectable identity keys present in an IPA (`foo.dylib` / `bar.framework`).
    /// Keeps the extension so a Store `.framework` does not hide a repo `.dylib`.
    static func injectableNames(in ipaURL: URL) throws -> Set<String> {
        let data = try Data(contentsOf: ipaURL, options: [.mappedIfSafe])
        guard let eocd = FastZipArchive.findEndOfCentralDirectory(in: data),
              let entries = try? FastZipArchive.readCentralDirectory(from: data, eocd: eocd) else {
            throw ExtractError.unreadable
        }
        guard let appPrefix = appPrefix(in: entries) else { return [] }
        var names = Set<String>()
        for entry in entries {
            guard let identity = injectableIdentity(path: entry.filename, appPrefix: appPrefix) else { continue }
            if shouldSkip(name: identity) { continue }
            names.insert(identityKey(identity))
        }
        return names
    }

    /// Extract Frameworks/*.dylib, Frameworks/*.framework, and app-root *.dylib into
    /// `SigningStore.injectionDirectory`, returning ready-to-use `SigningInjection`s.
    /// When `excluding` is set, payloads already present in the Store IPA are skipped.
    @MainActor
    static func extractInjections(
        from ipaURL: URL,
        excluding: Set<String> = []
    ) throws -> (injections: [SigningInjection], excludedCount: Int, staging: URL?) {
        let extracted = try extract(from: ipaURL, excluding: excluding)
        defer {
            try? FileManager.default.removeItem(at: extracted.staging)
        }
        if extracted.items.isEmpty {
            if extracted.excludedCount > 0 { return ([], extracted.excludedCount, nil) }
            throw ExtractError.empty
        }
        var out: [SigningInjection] = []
        for item in extracted.items {
            let staged = try SigningStore.shared.importInjection(from: item.url, isFramework: item.isFramework)
            out.append(
                SigningInjection(
                    url: staged,
                    name: item.name,
                    isFramework: item.isFramework,
                    targets: ["."],
                    weak: true
                )
            )
        }
        return (out, extracted.excludedCount, nil)
    }

    static func extract(
        from ipaURL: URL,
        excluding: Set<String> = []
    ) throws -> (items: [Extracted], excludedCount: Int, staging: URL) {
        let data = try Data(contentsOf: ipaURL, options: [.mappedIfSafe])
        guard let eocd = FastZipArchive.findEndOfCentralDirectory(in: data),
              let entries = try? FastZipArchive.readCentralDirectory(from: data, eocd: eocd) else {
            throw ExtractError.unreadable
        }

        guard let appPrefix = appPrefix(in: entries) else { throw ExtractError.empty }
        let frameworksPrefix = appPrefix + "Frameworks/"
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPAInject-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let excludeNorm = Set(excluding.map { identityKey($0) })
        // zipPath → display name for dylibs; framework folder names for .framework
        var dylibPaths: [(zipPath: String, name: String)] = []
        var frameworkRoots = Set<String>()
        var excludedCount = 0
        var seenDylibKeys = Set<String>()

        for entry in entries {
            let path = entry.filename
            guard path.hasPrefix(appPrefix), !path.hasSuffix("/") else { continue }

            if let fw = frameworkRoot(path: path, frameworksPrefix: frameworksPrefix) {
                frameworkRoots.insert(fw)
                continue
            }
            if let dylib = dylibCandidate(path: path, appPrefix: appPrefix, frameworksPrefix: frameworksPrefix) {
                let key = identityKey(dylib.name)
                guard !seenDylibKeys.contains(key) else { continue }
                seenDylibKeys.insert(key)
                dylibPaths.append(dylib)
            }
        }

        var results: [Extracted] = []

        // Prefer dylibs first so the picker surfaces tweak payloads above app frameworks.
        for item in dylibPaths.sorted(by: { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) {
            if shouldSkip(name: item.name) { continue }
            if excludeNorm.contains(identityKey(item.name)) {
                excludedCount += 1
                continue
            }
            guard let entry = entries.first(where: { $0.filename == item.zipPath }),
                  let bytes = try? FastZipArchive.extractSingleEntry(from: data, entry: entry) else { continue }
            let dest = staging.appendingPathComponent(item.name)
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: dest, options: .atomic)
            results.append(Extracted(url: dest, name: item.name, isFramework: false))
        }

        for fw in frameworkRoots.sorted() where !shouldSkip(name: fw) {
            if excludeNorm.contains(identityKey(fw)) {
                excludedCount += 1
                continue
            }
            let fwPrefix = frameworksPrefix + fw + "/"
            let fwRoot = staging.appendingPathComponent(fw, isDirectory: true)
            try FileManager.default.createDirectory(at: fwRoot, withIntermediateDirectories: true)
            var wrote = false
            for entry in entries where entry.filename.hasPrefix(fwPrefix) && !entry.filename.hasSuffix("/") {
                let relative = String(entry.filename.dropFirst(fwPrefix.count))
                guard !relative.isEmpty,
                      let bytes = try? FastZipArchive.extractSingleEntry(from: data, entry: entry) else { continue }
                let dest = fwRoot.appendingPathComponent(relative)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: dest, options: .atomic)
                wrote = true
            }
            if wrote {
                results.append(Extracted(url: fwRoot, name: fw, isFramework: true))
            }
        }

        if results.isEmpty && excludedCount == 0 {
            try? FileManager.default.removeItem(at: staging)
            throw ExtractError.empty
        }
        return (results, excludedCount, staging)
    }

    private static func appPrefix(in entries: [FastZipArchive.CentralDirectoryEntry]) -> String? {
        for entry in entries {
            let parts = entry.filename.split(separator: "/")
            guard parts.count >= 2, parts[0] == "Payload", parts[1].hasSuffix(".app") else { continue }
            return "Payload/\(parts[1])/"
        }
        return nil
    }

    /// Identity used for Store-vs-repo diffing — keeps `.dylib` / `.framework`.
    private static func identityKey(_ name: String) -> String {
        name.lowercased()
    }

    private static func normalizeName(_ name: String) -> String {
        var stem = name.lowercased()
        if stem.hasSuffix(".framework") {
            stem = String(stem.dropLast(".framework".count))
        } else if stem.hasSuffix(".dylib") {
            stem = String(stem.dropLast(".dylib".count))
        }
        return stem
    }

    private static func shouldSkip(name: String) -> Bool {
        let stem = normalizeName(name)
        if skipNames.contains(stem) { return true }
        if stem.hasPrefix("libswift") { return true }
        if stem.hasPrefix("libsystem") { return true }
        return false
    }

    /// `Foo.framework` under `Frameworks/`, ignoring nested paths inside the bundle.
    private static func frameworkRoot(path: String, frameworksPrefix: String) -> String? {
        guard path.hasPrefix(frameworksPrefix) else { return nil }
        let rest = String(path.dropFirst(frameworksPrefix.count))
        guard let fw = rest.split(separator: "/").first, fw.hasSuffix(".framework") else { return nil }
        return String(fw)
    }

    /// Standalone `.dylib` anywhere under the .app, except inside a `.framework` bundle.
    private static func dylibCandidate(
        path: String,
        appPrefix: String,
        frameworksPrefix: String
    ) -> (zipPath: String, name: String)? {
        guard path.lowercased().hasSuffix(".dylib") else { return nil }
        let rest = String(path.dropFirst(appPrefix.count))
        // Skip binaries nested inside Foo.framework/…
        if rest.contains(".framework/") { return nil }
        let name = (rest as NSString).lastPathComponent
        guard !name.isEmpty else { return nil }
        return (path, name)
    }

    private static func injectableIdentity(path: String, appPrefix: String) -> String? {
        guard path.hasPrefix(appPrefix), !path.hasSuffix("/") else { return nil }
        let frameworksPrefix = appPrefix + "Frameworks/"
        if let fw = frameworkRoot(path: path, frameworksPrefix: frameworksPrefix) {
            return fw
        }
        if let dylib = dylibCandidate(path: path, appPrefix: appPrefix, frameworksPrefix: frameworksPrefix) {
            return dylib.name
        }
        return nil
    }
}
