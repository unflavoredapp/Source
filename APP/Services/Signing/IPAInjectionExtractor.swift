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
        "cydia", // leave substrate-like hosts out unless explicitly present as .dylib tweak
    ]

    /// Extract Frameworks/*.dylib, Frameworks/*.framework, and app-root *.dylib into
    /// `SigningStore.injectionDirectory`, returning ready-to-use `SigningInjection`s.
    @MainActor
    static func extractInjections(from ipaURL: URL) throws -> [SigningInjection] {
        let extracted = try extract(from: ipaURL)
        guard !extracted.isEmpty else { throw ExtractError.empty }
        var out: [SigningInjection] = []
        for item in extracted {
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
        return out
    }

    static func extract(from ipaURL: URL) throws -> [Extracted] {
        let data = try Data(contentsOf: ipaURL, options: [.mappedIfSafe])
        guard let eocd = FastZipArchive.findEndOfCentralDirectory(in: data),
              let entries = try? FastZipArchive.readCentralDirectory(from: data, eocd: eocd) else {
            throw ExtractError.unreadable
        }

        let appPrefix: String? = {
            for entry in entries {
                let parts = entry.filename.split(separator: "/")
                guard parts.count >= 2, parts[0] == "Payload", parts[1].hasSuffix(".app") else { continue }
                return "Payload/\(parts[1])/"
            }
            return nil
        }()

        guard let appPrefix else { throw ExtractError.empty }

        let frameworksPrefix = appPrefix + "Frameworks/"
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPAInject-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        var dylibNames = Set<String>()
        var frameworkRoots = Set<String>()

        for entry in entries {
            let path = entry.filename
            guard path.hasPrefix(appPrefix), !path.hasSuffix("/") else { continue }

            if path.hasPrefix(frameworksPrefix) {
                let rest = String(path.dropFirst(frameworksPrefix.count))
                if rest.lowercased().hasSuffix(".dylib"), !rest.contains("/") {
                    dylibNames.insert(rest)
                } else if let fw = rest.split(separator: "/").first, fw.hasSuffix(".framework") {
                    frameworkRoots.insert(String(fw))
                }
            } else {
                let rest = String(path.dropFirst(appPrefix.count))
                if rest.lowercased().hasSuffix(".dylib"), !rest.contains("/") {
                    dylibNames.insert(rest)
                }
            }
        }

        var results: [Extracted] = []

        for name in dylibNames.sorted() where !shouldSkip(name: name) {
            let zipPath: String
            if entries.contains(where: { $0.filename == frameworksPrefix + name }) {
                zipPath = frameworksPrefix + name
            } else {
                zipPath = appPrefix + name
            }
            guard let entry = entries.first(where: { $0.filename == zipPath }),
                  let bytes = try? FastZipArchive.extractSingleEntry(from: data, entry: entry) else { continue }
            let dest = staging.appendingPathComponent(name)
            try bytes.write(to: dest, options: .atomic)
            results.append(Extracted(url: dest, name: name, isFramework: false))
        }

        for fw in frameworkRoots.sorted() where !shouldSkip(name: fw) {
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

        if results.isEmpty { throw ExtractError.empty }
        return results
    }

    private static func shouldSkip(name: String) -> Bool {
        let stem = name
            .replacingOccurrences(of: ".framework", with: "")
            .replacingOccurrences(of: ".dylib", with: "")
            .lowercased()
        if skipNames.contains(stem) { return true }
        if stem.hasPrefix("libswift") { return true }
        if stem.hasPrefix("libsystem") { return true }
        return false
    }
}
