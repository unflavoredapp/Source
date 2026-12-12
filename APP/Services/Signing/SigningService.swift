import Foundation
import UIKit
import uNSwift

enum SigningPhase: String, Sendable {
    case idle
    case preparing
    case unpacking
    case signing
    case packing
    case completed

    var stepIndex: Int {
        switch self {
        case .idle, .preparing: return 0
        case .unpacking: return 1
        case .signing: return 2
        case .packing: return 3
        case .completed: return 4
        }
    }

    var title: String {
        switch self {
        case .idle, .preparing: return "sign_phase_prepare".localized
        case .unpacking: return "sign_phase_unpack".localized
        case .signing: return "sign_phase_sign".localized
        case .packing: return "sign_phase_pack".localized
        case .completed: return "sign_phase_done".localized
        }
    }
}

enum SigningOutcome: Equatable {
    case idle
    case running
    case completed
    case failed
    case cancelled
}

struct SigningUpdate: Sendable {
    let phase: SigningPhase?
    let progress: Double?
    let text: String?
    let level: DecryptLogLevel

    init(phase: SigningPhase? = nil, progress: Double? = nil, text: String? = nil, level: DecryptLogLevel = .info) {
        self.phase = phase
        self.progress = progress
        self.text = text
        self.level = level
    }
}

struct SigningInjection: Identifiable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let isFramework: Bool
    var targets: Set<String>
    var weak: Bool

    init(id: UUID = UUID(), url: URL, name: String, isFramework: Bool, targets: Set<String> = ["."], weak: Bool = true) {
        self.id = id
        self.url = url
        self.name = name
        self.isFramework = isFramework
        self.targets = targets
        self.weak = weak
    }
}

struct SigningTargetCredentials: Sendable {
    let targetID: String
    let bundlePath: String
    let originalBundleIdentifier: String
    let bundleIdentifier: String
    let certificate: SigningCertificate
    let certificateURL: URL
    let password: String
    let profile: SigningProfile
    let profileURL: URL
    let entitlementsPlist: Data?
}

/// AirShare-style strip / plist / scrubber flags (applied during unpack → sign).
struct SigningAirShareOptions: Sendable, Equatable {
    var randomizeBundleID = false
    var disableATS = false
    var stripSCInfo = false
    var stripPrivacyManifests = false
    var stripBitcode = false
    var stripDebugSymbols = false
    var removeURLSchemes = false
    var forceMinIOS12 = false
    var disableFileSharing = false
    var forcePortrait = false
    var skipIPad = false
    var disablePush = false
    var disableAppGroups = false
    var disableSiri = false
    var disableBackgroundModes = false

    var generalActiveCount: Int { [randomizeBundleID, disableATS].filter(\.self).count }
    var stripActiveCount: Int {
        [stripSCInfo, stripPrivacyManifests, stripBitcode, stripDebugSymbols].filter(\.self).count
    }
    var scrubActiveCount: Int {
        [disablePush, disableAppGroups, disableSiri, disableBackgroundModes].filter(\.self).count
    }
    var plistActiveCount: Int {
        [forceMinIOS12, removeURLSchemes, disableFileSharing, forcePortrait, skipIPad].filter(\.self).count
    }
}

struct SigningIPTask: Sendable {
    let ipa: SigningIPAInfo
    let certificate: SigningCertificate
    let certificateURL: URL
    let profile: SigningProfile
    let profileURL: URL
    let password: String
    let bundleIdentifier: String
    let displayName: String
    let version: String
    let removeProvision: Bool
    let entitlementsPlist: Data?
    let injections: [SigningInjection]
    let removeWatchApp: Bool
    let removeTargetPaths: [String]
    let targetCredentials: [SigningTargetCredentials]
    let outputDirectory: URL
    var airShare: SigningAirShareOptions = SigningAirShareOptions()
    var binaryPatches: [BinaryPatch] = []
    var injectDataBlob: Data? = nil
}

/// Unsigned repackage: apply identity/AirShare/injection edits and zip a new IPA (no cert).
struct SigningRepackageTask: Sendable {
    let ipa: SigningIPAInfo
    let bundleIdentifier: String
    let displayName: String
    let version: String
    let iconPNG: Data?
    let injections: [SigningInjection]
    let removeWatchApp: Bool
    let removeTargetPaths: [String]
    let outputDirectory: URL
    var airShare: SigningAirShareOptions = SigningAirShareOptions()
    var binaryPatches: [BinaryPatch] = []
    var injectDataBlob: Data? = nil
}

enum SigningEngineError: LocalizedError {
    case missingInput(String)
    case unpackFailed(String)
    case noPayload
    case signFailed(String)
    case packFailed(String)
    case injectionFailed(String)
    case outputMissing
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingInput(let detail): return "sign_err_missing_input".localized(detail)
        case .unpackFailed(let detail): return "sign_err_unpack".localized(detail)
        case .noPayload: return "sign_err_no_payload".localized
        case .signFailed(let detail): return "sign_err_sign".localized(detail)
        case .packFailed(let detail): return "sign_err_pack".localized(detail)
        case .injectionFailed(let detail): return "sign_err_inject".localized(detail)
        case .outputMissing: return "sign_err_output".localized
        case .cancelled: return "dc_err_cancelled".localized
        }
    }
}

private final class uNErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var error: Error?

    func set(_ value: Error?) {
        lock.lock()
        error = value
        lock.unlock()
    }

    func get() -> Error? {
        lock.lock()
        defer { lock.unlock() }
        return error
    }
}

final class SigningCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    func throwIfCancelled() throws {
        if isCancelled { throw SigningEngineError.cancelled }
    }
}

enum SigningEngine {
    private static let engineMutex = NSLock()

    static func sign(
        _ task: SigningIPTask,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) async throws -> URL {
        let cancelFlag = SigningCancelFlag()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try signSync(task, cancelFlag: cancelFlag, onUpdate: onUpdate)
            }.value
        } onCancel: {
            cancelFlag.cancel()
        }
    }

    /// Applies the same edits as a sign (name, bundle ID, version, icon, library
    /// removal/injection, plist tweaks) and zips an UNSIGNED .ipa. Old signatures
    /// are stripped because the edits invalidate them.
    static func repackUnsigned(
        _ task: SigningRepackageTask,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void = { _ in }
    ) async throws -> URL {
        let cancelFlag = SigningCancelFlag()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try repackUnsignedSync(task, cancelFlag: cancelFlag, onUpdate: onUpdate)
            }.value
        } onCancel: {
            cancelFlag.cancel()
        }
    }

    private static func signSync(
        _ task: SigningIPTask,
        cancelFlag: SigningCancelFlag,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) throws -> URL {
        engineMutex.lock()
        defer { engineMutex.unlock() }
        let fileManager = FileManager.default
        for url in [task.ipa.url, task.certificateURL, task.profileURL] where !fileManager.fileExists(atPath: url.path) {
            throw SigningEngineError.missingInput(url.lastPathComponent)
        }
        try? fileManager.createDirectory(at: task.outputDirectory, withIntermediateDirectories: true)

        let tempRoot = fileManager.temporaryDirectory.appendingPathComponent("Signing-\(UUID().uuidString)", isDirectory: true)
        let workRoot = tempRoot.appendingPathComponent("work", isDirectory: true)
        let outputTemp = tempRoot.appendingPathComponent("signed.ipa")
        try fileManager.createDirectory(at: workRoot, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempRoot) }

        onUpdate(SigningUpdate(phase: .preparing, progress: 0.04, text: "prepare  \(task.ipa.fileName)", level: .phase))
        onUpdate(SigningUpdate(progress: 0.08, text: "workdir  \(workRoot.lastPathComponent)", level: .detail))

        try cancelFlag.throwIfCancelled()
        onUpdate(SigningUpdate(phase: .unpacking, progress: 0.14, text: "Extracting IPA", level: .phase))
        try unpack(task.ipa.url, to: workRoot)
        onUpdate(SigningUpdate(progress: 0.28, text: "unpacked  Payload + metadata", level: .success))

        let payload = workRoot.appendingPathComponent("Payload", isDirectory: true)
        let contents = (try? fileManager.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
        guard let appURL = contents.first(where: { $0.pathExtension == "app" }) else {
            throw SigningEngineError.noPayload
        }
        onUpdate(SigningUpdate(progress: 0.32, text: "Signing: \(appURL.lastPathComponent)", level: .info))

        if !task.removeTargetPaths.isEmpty {
            for path in task.removeTargetPaths where !path.isEmpty {
                let target = appURL.appendingPathComponent(path).standardizedFileURL
                guard target.path.hasPrefix(appURL.standardizedFileURL.path + "/") else { continue }
                if FileManager.default.fileExists(atPath: target.path) {
                    try? FileManager.default.removeItem(at: target)
                    onUpdate(SigningUpdate(progress: 0.33, text: "remove uncovered target  \(path)", level: .warning))
                }
            }
        }
        if task.removeWatchApp {
            removeWatchAppBundle(from: appURL, onUpdate: onUpdate)
        }

        applyAirShareMutations(task.airShare, to: appURL, onUpdate: onUpdate)

        if !task.binaryPatches.isEmpty || task.injectDataBlob != nil {
            try applyDeveloperMutations(
                binaryPatches: task.binaryPatches,
                injectDataBlob: task.injectDataBlob,
                to: appURL,
                onUpdate: onUpdate
            )
        }

        let targetCredentials = Self.normalizedTargetCredentials(task.targetCredentials)
        if !task.removeProvision {
            embedNestedProvisioningProfiles(in: appURL, credentials: targetCredentials, task: task, onUpdate: onUpdate)
        }

        var entitlementsPath = ""
        if let entitlementsPlist = scrubEntitlementsData(task.entitlementsPlist, with: task.airShare) {
            let entitlementsURL = tempRoot.appendingPathComponent("entitlements.plist")
            try entitlementsPlist.write(to: entitlementsURL, options: .atomic)
            entitlementsPath = entitlementsURL.path
            onUpdate(SigningUpdate(progress: 0.34, text: "entitlements  custom selection", level: .info))
        }

        if !task.injections.isEmpty {
            try applyInjections(task.injections, to: appURL, removeTargetPaths: task.removeTargetPaths, onUpdate: onUpdate)
        }

        defer { uN.setSkipSignPaths([]) }

        // Deepest-first sequential pass: sign nested PlugIns before parents so
        // parent SignFolder can skip already-signed children via relative skip paths.
        var signedTargetPaths: [String] = []
        let targetCount = max(targetCredentials.count, 1)
        for (index, credentials) in targetCredentials.enumerated() {
            try cancelFlag.throwIfCancelled()
            let targetURL = appURL.appendingPathComponent(credentials.bundlePath, isDirectory: true)
            guard fileManager.fileExists(atPath: targetURL.path) else {
                throw SigningEngineError.signFailed("missing target \(credentials.bundlePath)")
            }
            var targetEntitlementsPath = ""
            if let data = credentials.entitlementsPlist {
                let safeName = credentials.bundlePath.replacingOccurrences(of: "/", with: "_")
                let entitlementsURL = tempRoot.appendingPathComponent("entitlements-\(safeName).plist")
                try data.write(to: entitlementsURL, options: .atomic)
                targetEntitlementsPath = entitlementsURL.path
            }
            if credentials.bundleIdentifier != credentials.originalBundleIdentifier
                || task.bundleIdentifier != task.ipa.bundleIdentifier {
                try rewriteTargetReferences(
                    at: targetURL,
                    credentials: credentials,
                    allCredentials: targetCredentials,
                    oldMainID: task.ipa.bundleIdentifier,
                    newMainID: task.bundleIdentifier,
                    onUpdate: onUpdate
                )
            }

            // Skip nested targets already signed under this bundle (paths relative to it).
            let nestedSkips = signedTargetPaths.compactMap { signed -> String? in
                let prefix = credentials.bundlePath + "/"
                guard signed.hasPrefix(prefix) else { return nil }
                return String(signed.dropFirst(prefix.count))
            }
            uN.setSkipSignPaths(nestedSkips)

            let progress = 0.38 + (0.04 * Double(index + 1) / Double(targetCount))
            onUpdate(SigningUpdate(
                progress: progress,
                text: "target sign  \(index + 1)/\(targetCredentials.count)  \(credentials.bundlePath)  \(credentials.profile.displayName)",
                level: .info
            ))
            try signTargetBundle(
                targetURL,
                profileURL: credentials.profileURL,
                certificateURL: credentials.certificateURL,
                password: credentials.password,
                entitlementsPath: targetEntitlementsPath,
                targetLabel: credentials.bundlePath,
                customIdentifier: credentials.bundleIdentifier == credentials.originalBundleIdentifier ? "" : credentials.bundleIdentifier,
                removeProvision: task.removeProvision,
                cancelFlag: cancelFlag
            )
            signedTargetPaths.append(credentials.bundlePath)
            onUpdate(SigningUpdate(
                progress: progress,
                text: "target signed  \(credentials.bundlePath)",
                level: .success
            ))
        }

        try cancelFlag.throwIfCancelled()
        // Final main pass must skip every independently signed target (main-relative paths).
        uN.setSkipSignPaths(targetCredentials.map(\.bundlePath))
        onUpdate(SigningUpdate(phase: .signing, progress: 0.42, text: "sign  uN + \(task.certificate.commonName)", level: .phase))
        try runUN(task: task, cancelFlag: cancelFlag, appPath: appURL.path, entitlementsPath: entitlementsPath, onUpdate: onUpdate)
        try cancelFlag.throwIfCancelled()

        // embedded.mobileprovision is hashed into CodeResources. Missing after a
        // seal means installd will reject integrity — fail instead of packaging.
        if !task.removeProvision {
            let embeddedProv = appURL.appendingPathComponent("embedded.mobileprovision")
            guard fileManager.fileExists(atPath: embeddedProv.path) else {
                throw SigningEngineError.signFailed("embedded.mobileprovision was not sealed into the app")
            }
        }

        onUpdate(SigningUpdate(progress: 0.74, text: "Signed OK", level: .success))
        onUpdate(SigningUpdate(progress: 0.75, text: "signed  \(task.bundleIdentifier)", level: .detail))

        onUpdate(SigningUpdate(phase: .packing, progress: 0.82, text: "Packaging signed IPA", level: .phase))
        try pack(workRoot, to: outputTemp)
        guard fileManager.fileExists(atPath: outputTemp.path) else {
            throw SigningEngineError.outputMissing
        }

        let stem = task.ipa.url.deletingPathExtension().lastPathComponent
        var outputURL = task.outputDirectory.appendingPathComponent("\(stem)-signed.ipa")
        if fileManager.fileExists(atPath: outputURL.path) {
            outputURL = task.outputDirectory.appendingPathComponent("\(stem)-signed-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).ipa")
        }
        try? fileManager.removeItem(at: outputURL)
        try fileManager.moveItem(at: outputTemp, to: outputURL)
        // Keep the unsigned IPA handy so native install can ZipDelta-repack without recompressing everything.
        NativeInstaller.registerOriginal(task.ipa.url, forSigned: outputURL)
        let size = (try? fileManager.attributesOfItem(atPath: outputURL.path)[.size] as? Int64) ?? 0

        onUpdate(SigningUpdate(phase: .completed, progress: 1.0, text: "output  \(outputURL.lastPathComponent)  \(formatBytes(size))", level: .success))
        return outputURL
    }

    private static func repackUnsignedSync(
        _ task: SigningRepackageTask,
        cancelFlag: SigningCancelFlag,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) throws -> URL {
        engineMutex.lock()
        defer { engineMutex.unlock() }
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: task.ipa.url.path) else {
            throw SigningEngineError.missingInput(task.ipa.fileName)
        }
        try? fileManager.createDirectory(at: task.outputDirectory, withIntermediateDirectories: true)

        let tempRoot = fileManager.temporaryDirectory.appendingPathComponent("Repack-\(UUID().uuidString)", isDirectory: true)
        let workRoot = tempRoot.appendingPathComponent("work", isDirectory: true)
        let outputTemp = tempRoot.appendingPathComponent("repackaged.ipa")
        try fileManager.createDirectory(at: workRoot, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempRoot) }

        onUpdate(SigningUpdate(phase: .preparing, progress: 0.04, text: "repack  \(task.ipa.fileName)", level: .phase))
        try cancelFlag.throwIfCancelled()
        onUpdate(SigningUpdate(phase: .unpacking, progress: 0.14, text: "Extracting IPA", level: .phase))
        try unpack(task.ipa.url, to: workRoot)
        onUpdate(SigningUpdate(progress: 0.28, text: "unpacked  Payload + metadata", level: .success))

        let payload = workRoot.appendingPathComponent("Payload", isDirectory: true)
        let contents = (try? fileManager.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
        guard let appURL = contents.first(where: { $0.pathExtension == "app" }) else {
            throw SigningEngineError.noPayload
        }
        onUpdate(SigningUpdate(progress: 0.32, text: "repack  \(appURL.lastPathComponent)", level: .info))

        if !task.removeTargetPaths.isEmpty {
            for path in task.removeTargetPaths where !path.isEmpty {
                let target = appURL.appendingPathComponent(path).standardizedFileURL
                guard target.path.hasPrefix(appURL.standardizedFileURL.path + "/") else { continue }
                if fileManager.fileExists(atPath: target.path) {
                    try? fileManager.removeItem(at: target)
                    onUpdate(SigningUpdate(progress: 0.33, text: "remove uncovered target  \(path)", level: .warning))
                }
            }
        }
        if task.removeWatchApp {
            removeWatchAppBundle(from: appURL, onUpdate: onUpdate)
        }

        applyAirShareMutations(task.airShare, to: appURL, onUpdate: onUpdate)

        if !task.binaryPatches.isEmpty || task.injectDataBlob != nil {
            try applyDeveloperMutations(
                binaryPatches: task.binaryPatches,
                injectDataBlob: task.injectDataBlob,
                to: appURL,
                onUpdate: onUpdate
            )
        }

        if !task.injections.isEmpty {
            try applyInjections(task.injections, to: appURL, removeTargetPaths: task.removeTargetPaths, onUpdate: onUpdate)
        }

        // Identity edits zsign/uN would apply while signing.
        let infoURL = appURL.appendingPathComponent("Info.plist")
        if let data = try? Data(contentsOf: infoURL),
           var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            var changed = false
            if !task.displayName.isEmpty {
                plist["CFBundleDisplayName"] = task.displayName
                plist["CFBundleName"] = task.displayName
                changed = true
            }
            if !task.bundleIdentifier.isEmpty {
                plist["CFBundleIdentifier"] = task.bundleIdentifier
                changed = true
            }
            if !task.version.isEmpty {
                plist["CFBundleShortVersionString"] = task.version
                plist["CFBundleVersion"] = task.version
                changed = true
            }
            if changed, let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? out.write(to: infoURL, options: .atomic)
                onUpdate(SigningUpdate(progress: 0.40, text: "plist  identity applied", level: .info))
            }
        }

        if let png = task.iconPNG, !png.isEmpty {
            for name in ["AppIcon60x60@2x.png", "AppIcon60x60@3x.png", "AppIcon76x76@2x~ipad.png", "AppIcon.png"] {
                try? png.write(to: appURL.appendingPathComponent(name), options: .atomic)
            }
            if let data = try? Data(contentsOf: infoURL),
               var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                plist["CFBundleIconFile"] = "AppIcon"
                plist["CFBundleIcons"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["AppIcon60x60"]]]
                if let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                    try? out.write(to: infoURL, options: .atomic)
                }
            }
            onUpdate(SigningUpdate(progress: 0.42, text: "icon  replaced", level: .info))
        }

        // Edits invalidate any existing seal — strip signatures and profiles.
        if let walker = fileManager.enumerator(at: appURL, includingPropertiesForKeys: nil) {
            var stale: [URL] = []
            for case let url as URL in walker
                where url.lastPathComponent == "_CodeSignature" || url.lastPathComponent == "embedded.mobileprovision" {
                stale.append(url)
            }
            for url in stale {
                try? fileManager.removeItem(at: url)
            }
            if !stale.isEmpty {
                onUpdate(SigningUpdate(progress: 0.50, text: "strip  signatures + provisions", level: .warning))
            }
        }

        try cancelFlag.throwIfCancelled()
        onUpdate(SigningUpdate(phase: .packing, progress: 0.82, text: "Packaging unsigned IPA", level: .phase))
        try pack(workRoot, to: outputTemp)
        guard fileManager.fileExists(atPath: outputTemp.path) else {
            throw SigningEngineError.outputMissing
        }

        let stem = task.ipa.url.deletingPathExtension().lastPathComponent
        var outputURL = task.outputDirectory.appendingPathComponent("\(stem)-repackaged.ipa")
        if fileManager.fileExists(atPath: outputURL.path) {
            outputURL = task.outputDirectory.appendingPathComponent(
                "\(stem)-repackaged-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).ipa"
            )
        }
        try? fileManager.removeItem(at: outputURL)
        try fileManager.moveItem(at: outputTemp, to: outputURL)
        let size = (try? fileManager.attributesOfItem(atPath: outputURL.path)[.size] as? Int64) ?? 0
        onUpdate(SigningUpdate(phase: .completed, progress: 1.0, text: "output  \(outputURL.lastPathComponent)  \(formatBytes(size))", level: .success))
        return outputURL
    }

    private static func scrubEntitlementsData(
        _ data: Data?,
        with options: SigningAirShareOptions
    ) -> Data? {
        guard let data else { return nil }
        guard options.disablePush || options.disableAppGroups || options.disableSiri else { return data }
        guard var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return data
        }
        if options.disablePush { plist.removeValue(forKey: "aps-environment") }
        if options.disableAppGroups { plist.removeValue(forKey: "com.apple.security.application-groups") }
        if options.disableSiri { plist.removeValue(forKey: "com.apple.developer.siri") }
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? data
    }

    private static func applyDeveloperMutations(
        binaryPatches: [BinaryPatch],
        injectDataBlob: Data?,
        to appURL: URL,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) throws {
        let fm = FileManager.default
        let infoURL = appURL.appendingPathComponent("Info.plist")
        guard let infoData = try? Data(contentsOf: infoURL),
              let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              let executable = info["CFBundleExecutable"] as? String,
              !executable.isEmpty else {
            throw SigningEngineError.signFailed("CFBundleExecutable missing for developer mutations")
        }
        let binURL = appURL.appendingPathComponent(executable)
        if !binaryPatches.isEmpty, fm.fileExists(atPath: binURL.path) {
            let applied = LocalBinaryScanner.applyPatches(binaryPatches, toBinaryAt: binURL.path)
            onUpdate(SigningUpdate(
                progress: 0.337,
                text: "binary patches  \(applied)/\(binaryPatches.count)",
                level: .success
            ))
        }
        if let blob = injectDataBlob {
            let dat = appURL.appendingPathComponent("mcrypted.dat")
            try? blob.write(to: dat, options: .atomic)
            onUpdate(SigningUpdate(
                progress: 0.338,
                text: "inject data  \(blob.count) bytes → mcrypted.dat",
                level: .success
            ))
            if fm.fileExists(atPath: binURL.path), let handle = try? FileHandle(forWritingTo: binURL) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: blob)
                try? handle.close()
            }
        }
    }

    private static func applyAirShareMutations(
        _ options: SigningAirShareOptions,
        to appURL: URL,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) {
        let fm = FileManager.default
        if options.stripSCInfo || options.stripPrivacyManifests || options.stripBitcode || options.stripDebugSymbols {
            if let enumerator = fm.enumerator(at: appURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                var doomed: [URL] = []
                for case let url as URL in enumerator {
                    let name = url.lastPathComponent
                    if options.stripSCInfo, name == "SC_Info" { doomed.append(url) }
                    if options.stripPrivacyManifests, name == "PrivacyInfo.xcprivacy" { doomed.append(url) }
                    if options.stripDebugSymbols, url.pathExtension == "dSYM" { doomed.append(url) }
                    if options.stripBitcode, name == "__LLVM" || name.hasPrefix("bitcode") { doomed.append(url) }
                }
                for url in doomed.reversed() {
                    try? fm.removeItem(at: url)
                    onUpdate(SigningUpdate(progress: 0.335, text: "strip  \(url.lastPathComponent)", level: .warning))
                }
            }
        }

        // Always drop UISupportedDevices — App Store thinning lists block sideload
        // installs (DeviceNotSupportedByThinning). Match AirShare SignEngine.
        let infoURL = appURL.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return
        }

        var changed = false
        if plist.removeValue(forKey: "UISupportedDevices") != nil {
            changed = true
            onUpdate(SigningUpdate(progress: 0.336, text: "plist  removed UISupportedDevices", level: .warning))
        }

        if options.disableATS {
            var ats = (plist["NSAppTransportSecurity"] as? [String: Any]) ?? [:]
            ats["NSAllowsArbitraryLoads"] = true
            plist["NSAppTransportSecurity"] = ats
            changed = true
        }
        if options.forceMinIOS12 {
            plist["MinimumOSVersion"] = "12.0"
            plist["LSRequiresIPhoneOS"] = true
            changed = true
        }
        if options.disableFileSharing {
            plist["UIFileSharingEnabled"] = false
            plist["UISupportsDocumentBrowser"] = false
            changed = true
        }
        if options.forcePortrait {
            plist["UISupportedInterfaceOrientations"] = ["UIInterfaceOrientationPortrait"]
            plist["UISupportedInterfaceOrientations~ipad"] = ["UIInterfaceOrientationPortrait"]
            changed = true
        }
        if options.skipIPad {
            plist["UIDeviceFamily"] = [1]
            changed = true
        }
        if options.removeURLSchemes {
            plist.removeValue(forKey: "CFBundleURLTypes")
            changed = true
        }
        if options.disableBackgroundModes {
            plist.removeValue(forKey: "UIBackgroundModes")
            changed = true
        }

        guard changed else { return }
        if let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? out.write(to: infoURL, options: .atomic)
            onUpdate(SigningUpdate(progress: 0.336, text: "plist  AirShare tweaks applied", level: .info))
        }
    }

    private static func removeWatchAppBundle(
        from appURL: URL,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) {
        let watchURL = appURL.appendingPathComponent("Watch", isDirectory: true)
        guard FileManager.default.fileExists(atPath: watchURL.path) else {
            onUpdate(SigningUpdate(progress: 0.33, text: "watch  not present", level: .info))
            return
        }
        try? FileManager.default.removeItem(at: watchURL)
        onUpdate(SigningUpdate(progress: 0.33, text: "watch  removed", level: .success))
    }

    private static func embedNestedProvisioningProfiles(
        in appURL: URL,
        credentials: [SigningTargetCredentials],
        task: SigningIPTask,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) {
        let fileManager = FileManager.default
        let root = appURL.standardizedFileURL
        let rootPrefix = root.path + "/"
        var embedded = 0

        for credentials in credentials {
            let target = appURL.appendingPathComponent(credentials.bundlePath).standardizedFileURL
            guard target.path.hasPrefix(rootPrefix),
                  target.pathExtension.lowercased() == "appex",
                  fileManager.fileExists(atPath: target.path) else { continue }
            write(profile: credentials.profileURL, into: target, fileManager: fileManager)
            embedded += 1
            onUpdate(SigningUpdate(progress: 0.335, text: "profile  \(credentials.bundlePath) / \(credentials.profile.displayName)", level: .info))
        }

        guard let enumerator = fileManager.enumerator(
            at: appURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            guard url.pathExtension.lowercased() == "appex" else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(rootPrefix.count))
            if credentials.contains(where: { $0.bundlePath == relative }) {
                continue
            }
            guard !task.removeTargetPaths.contains(where: { relative == $0 || relative.hasPrefix($0 + "/") }) else { continue }
            if let containing = credentials.last(where: { relative.hasPrefix($0.bundlePath + "/") }) {
                write(profile: containing.profileURL, into: url, fileManager: fileManager)
                embedded += 1
                onUpdate(SigningUpdate(progress: 0.335, text: "profile  \(relative) / \(containing.profile.displayName)", level: .info))
                continue
            }
            write(profile: task.profileURL, into: url, fileManager: fileManager)
            embedded += 1
            onUpdate(SigningUpdate(progress: 0.335, text: "profile  \(relative) / main", level: .info))
        }

        if embedded > 0 {
            onUpdate(SigningUpdate(progress: 0.336, text: "embedded.mobileprovision  \(embedded) appex", level: .success))
        }
    }

    /// Deepest-first order so nested extensions sign before their parents.
    /// Keeps every independent credential (no longer drops nested under a parent).
    private static func normalizedTargetCredentials(_ credentials: [SigningTargetCredentials]) -> [SigningTargetCredentials] {
        let unique = Dictionary(credentials.map { ($0.bundlePath, $0) }, uniquingKeysWith: { _, latest in latest })
        return unique.values.sorted {
            let depthL = $0.bundlePath.components(separatedBy: "/").count
            let depthR = $1.bundlePath.components(separatedBy: "/").count
            if depthL != depthR { return depthL > depthR }
            return $0.bundlePath < $1.bundlePath
        }
    }

    private static func write(profile profileURL: URL, into bundleURL: URL, fileManager: FileManager) {
        guard fileManager.fileExists(atPath: profileURL.path) else { return }
        let destination = bundleURL.appendingPathComponent("embedded.mobileprovision")
        try? fileManager.removeItem(at: destination)
        try? fileManager.copyItem(at: profileURL, to: destination)
    }

    private static func applyInjections(
        _ injections: [SigningInjection],
        to appURL: URL,
        removeTargetPaths: [String],
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) throws {
        let fileManager = FileManager.default

        for injection in injections {
            let targetIDs = injection.targets.isEmpty ? ["."] : injection.targets.sorted()
            for targetID in targetIDs {
                let targetBundle = targetID == "." ? appURL : appURL.appendingPathComponent(targetID, isDirectory: true)
                guard fileManager.fileExists(atPath: targetBundle.path) else {
                    let explicitlyRemoved = removeTargetPaths.contains { $0 == targetID || targetID.hasPrefix($0 + "/") }
                    if explicitlyRemoved {
                        onUpdate(SigningUpdate(progress: 0.36, text: "inject skip  \(injection.name) · \(targetID) (target removed)", level: .warning))
                        continue
                    }
                    throw SigningEngineError.injectionFailed("\(injection.name) · \(targetID)")
                }

                let infoURL = targetBundle.appendingPathComponent("Info.plist")
                guard let infoData = try? Data(contentsOf: infoURL),
                      let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
                      let executableName = info["CFBundleExecutable"] as? String,
                      !executableName.isEmpty else {
                    throw SigningEngineError.injectionFailed("\(injection.name) · CFBundleExecutable")
                }
                let executable = targetBundle.appendingPathComponent(executableName)

                let frameworks = targetBundle.appendingPathComponent("Frameworks", isDirectory: true)
                try? fileManager.createDirectory(at: frameworks, withIntermediateDirectories: true)

                let destinationName = injection.url.lastPathComponent
                let destination = frameworks.appendingPathComponent(destinationName)
                try? fileManager.removeItem(at: destination)
                do {
                    try fileManager.copyItem(at: injection.url, to: destination)
                } catch {
                    throw SigningEngineError.injectionFailed("\(injection.name) · \(targetID)")
                }

                let loadPath: String
                if injection.isFramework {
                    let frameworkInfoURL = destination.appendingPathComponent("Info.plist")
                    let frameworkInfo = (try? Data(contentsOf: frameworkInfoURL)).flatMap {
                        try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
                    }
                    let binaryName = (frameworkInfo?["CFBundleExecutable"] as? String)
                        ?? destination.deletingPathExtension().lastPathComponent
                    loadPath = "@executable_path/Frameworks/\(destinationName)/\(binaryName)"
                } else {
                    loadPath = "@executable_path/Frameworks/\(destinationName)"
                }

                let injected = uN.injectDyLib(appExecutable: executable.path, with: loadPath, weak: injection.weak)
                guard injected else {
                    throw SigningEngineError.injectionFailed("\(injection.name) · \(targetID)")
                }
                let targetLabel = targetID == "." ? "main" : targetID
                onUpdate(SigningUpdate(progress: 0.36, text: "inject  \(targetLabel)  \(loadPath)", level: .success))
            }
        }
    }

    private static func signTargetBundle(
        _ targetURL: URL,
        profileURL: URL,
        certificateURL: URL,
        password: String,
        entitlementsPath: String,
        targetLabel: String,
        customIdentifier: String = "",
        removeProvision: Bool = false,
        cancelFlag: SigningCancelFlag,
        retryOnce: Bool = true
    ) throws {
        try cancelFlag.throwIfCancelled()
        let box = uNErrorBox()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = uN.sign(
                appPath: targetURL.path,
                provisionPath: profileURL.path,
                p12Path: certificateURL.path,
                p12Password: password,
                entitlementsPath: entitlementsPath,
                customIdentifier: customIdentifier,
                customName: "",
                customVersion: "",
                adhoc: false,
                removeProvision: !removeProvision,
                completion: { success, error in
                    if let error {
                        box.set(error)
                    } else if !success {
                        box.set(SigningEngineError.signFailed("uN returned false"))
                    }
                }
            )
            if !ok, box.get() == nil {
                box.set(SigningEngineError.signFailed("uN returned false"))
            }
            semaphore.signal()
        }
        semaphore.wait()
        try cancelFlag.throwIfCancelled()
        if let error = box.get() {
            if retryOnce {
                // One retry for transient OpenSSL/CMS hiccups before aborting the IPA.
                try signTargetBundle(
                    targetURL,
                    profileURL: profileURL,
                    certificateURL: certificateURL,
                    password: password,
                    entitlementsPath: entitlementsPath,
                    targetLabel: targetLabel,
                    customIdentifier: customIdentifier,
                    removeProvision: removeProvision,
                    cancelFlag: cancelFlag,
                    retryOnce: false
                )
                return
            }
            throw SigningEngineError.signFailed("\(targetLabel): \(error.localizedDescription)")
        }
    }


    private static func rewriteTargetReferences(
        at targetURL: URL,
        credentials: SigningTargetCredentials,
        allCredentials: [SigningTargetCredentials],
        oldMainID: String,
        newMainID: String,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) throws {
        let infoURL = targetURL.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              var plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return
        }

        var replacements: [String: String] = [:]
        if !oldMainID.isEmpty, !newMainID.isEmpty {
            replacements[oldMainID] = newMainID
        }
        for credential in allCredentials where !credential.originalBundleIdentifier.isEmpty {
            replacements[credential.originalBundleIdentifier] = credential.bundleIdentifier
        }

        func mapped(_ value: String) -> String {
            if let direct = replacements[value] {
                return direct
            }
            if !oldMainID.isEmpty,
               !newMainID.isEmpty,
               value.hasPrefix(oldMainID + ".") {
                return newMainID + String(value.dropFirst(oldMainID.count))
            }
            return value
        }

        var changed = false

        if let companion = plist["WKCompanionAppBundleIdentifier"] as? String {
            let updated = mapped(companion)
            if updated != companion {
                plist["WKCompanionAppBundleIdentifier"] = updated
                changed = true
                onUpdate(SigningUpdate(progress: 0.37, text: "bundle id  \(companion) -> \(updated)", level: .detail))
            }
        }

        if var extensionDict = plist["NSExtension"] as? [String: Any],
           var attributes = extensionDict["NSExtensionAttributes"] as? [String: Any],
           let appBundleID = attributes["WKAppBundleIdentifier"] as? String {
            let updated = mapped(appBundleID)
            if updated != appBundleID {
                attributes["WKAppBundleIdentifier"] = updated
                extensionDict["NSExtensionAttributes"] = attributes
                plist["NSExtension"] = extensionDict
                changed = true
                onUpdate(SigningUpdate(progress: 0.37, text: "bundle id  \(appBundleID) -> \(updated)", level: .detail))
            }
        }

        guard changed else { return }
        let updatedData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try updatedData.write(to: infoURL, options: .atomic)
    }

    private static func runUN(
        task: SigningIPTask,
        cancelFlag: SigningCancelFlag,
        appPath: String,
        entitlementsPath: String,
        onUpdate: @escaping @Sendable (SigningUpdate) -> Void
    ) throws {
        try cancelFlag.throwIfCancelled()
        let box = uNErrorBox()
        let semaphore = DispatchSemaphore(value: 0)
        // uN's `removeProvision` / SignFolder `excludeProvisioning` is inverted:
        // true → write embedded.mobileprovision; false → leave it stripped.
        // Passing `!task.removeProvision` keeps installable IPAs when the UI
        // toggle is off (default). Do not "simplify" this away.
        let unEmbedsProfile = !task.removeProvision
        // Capture zsign/uN stdout so the terminal shows SignFolder / realloc lines
        // like AirShare (Can't Find CodeSignature Segment → Success / realloc).
        let capture = SigningConsoleCapture { line in
            let cleaned = SigningConsoleCapture.stripANSI(line)
            guard !cleaned.isEmpty else { return }
            onUpdate(SigningUpdate(progress: nil, text: cleaned, level: .detail))
        }
        capture.start()
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = uN.sign(
                appPath: appPath,
                provisionPath: task.profileURL.path,
                p12Path: task.certificateURL.path,
                p12Password: task.password,
                entitlementsPath: entitlementsPath,
                customIdentifier: task.bundleIdentifier,
                customName: task.displayName,
                customVersion: task.version,
                adhoc: false,
                removeProvision: unEmbedsProfile,
                completion: { success, error in
                    if let error {
                        box.set(error)
                    } else if !success {
                        box.set(SigningEngineError.signFailed("uN returned false"))
                    }
                }
            )
            if !ok, box.get() == nil {
                box.set(SigningEngineError.signFailed("uN returned false"))
            }
            semaphore.signal()
        }
        semaphore.wait()
        capture.stop()
        try cancelFlag.throwIfCancelled()
        if let error = box.get() {
            throw SigningEngineError.signFailed(error.localizedDescription)
        }
        onUpdate(SigningUpdate(progress: 0.70, text: "uN  completed", level: .detail))
    }

    private static func unpack(_ source: URL, to destination: URL) throws {
        do {
            try IPAUnpack.unpack(source: source, to: destination)
        } catch {
            throw SigningEngineError.unpackFailed(error.localizedDescription)
        }
    }

    private static func pack(_ source: URL, to destination: URL) throws {
        var errorBuffer = [CChar](repeating: 0, count: 1024)
        let status = source.path.withCString { sourcePath in
            destination.path.withCString { destinationPath in
                fp_zip_pack(sourcePath, destinationPath, &errorBuffer, Int32(errorBuffer.count))
            }
        }
        guard status == 0 else {
            throw SigningEngineError.packFailed(String(cString: errorBuffer))
        }
    }

    private static func formatBytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: value)
    }
}

/// AirShare-style stdout capture for uN/zsign `ZLog` lines during SignFolder.
nonisolated final class SigningConsoleCapture: @unchecked Sendable {
    private let onLine: @Sendable (String) -> Void
    private let pipe = Pipe()
    private var savedOut: Int32 = -1
    private var savedErr: Int32 = -1
    private var buffer = Data()
    private let lock = NSLock()

    init(_ onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }

    func start() {
        savedOut = dup(fileno(stdout))
        savedErr = dup(fileno(stderr))
        setvbuf(stdout, nil, _IONBF, 0)
        dup2(pipe.fileHandleForWriting.fileDescriptor, fileno(stdout))
        dup2(pipe.fileHandleForWriting.fileDescriptor, fileno(stderr))

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else { return }
            self.lock.lock(); self.buffer.append(data); self.drain(); self.lock.unlock()
        }
    }

    func stop() {
        fflush(stdout); fflush(stderr)
        if savedOut >= 0 { dup2(savedOut, fileno(stdout)); close(savedOut); savedOut = -1 }
        if savedErr >= 0 { dup2(savedErr, fileno(stderr)); close(savedErr); savedErr = -1 }
        pipe.fileHandleForReading.readabilityHandler = nil
        lock.lock()
        if !buffer.isEmpty {
            emit(String(decoding: buffer, as: UTF8.self))
            buffer.removeAll()
        }
        lock.unlock()
    }

    private func drain() {
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            emit(String(decoding: line, as: UTF8.self))
        }
    }

    private func emit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else { return }
        onLine(trimmed)
    }

    static func stripANSI(_ text: String) -> String {
        // ZLog wraps Warn/Success with ESC[…m color codes.
        text.replacingOccurrences(
            of: "\u{001B}\\[[0-9;]*m",
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class SigningSession: ObservableObject {
    @Published private(set) var phase: SigningPhase = .idle
    @Published private(set) var outcome: SigningOutcome = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var lines: [DecryptLogLine] = []
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var isRunning = false
    @Published var isExpanded = true
    @Published private(set) var outputURL: URL?
    @Published private(set) var errorMessage: String?

    private let tasks = TaskBag()
    private let signingTaskKey = "signing"
    private var ticker: Timer?
    private var startedAt: Date?
    private var cancelled = false
    private var islandKey: String?
    private var islandTitle = ""
    private var islandPercent = -1
    private var islandPhase = ""

    var isActive: Bool {
        phase != .idle || !lines.isEmpty
    }

    /// Full dump for activity / support — every sign line, nothing omitted.
    var transcriptText: String {
        lines.map { line in
            let stamp = ISO8601DateFormatter.string(
                from: line.time,
                timeZone: .current,
                formatOptions: [.withTime, .withColonSeparatorInTime]
            )
            return "\(stamp) [\(String(describing: line.level))] \(line.text)"
        }.joined(separator: "\n")
    }

    func start(_ taskRequest: SigningIPTask) {
        SoundEffects.play(.press)
        reset()
        isRunning = true
        isExpanded = true
        outcome = .running
        phase = .preparing
        startedAt = Date()
        startTicker()
        let signTitle = taskRequest.displayName.isEmpty ? taskRequest.ipa.displayName : taskRequest.displayName
        append("Signing \(signTitle) with \(taskRequest.certificate.commonName)", level: .phase)
        append("cert  \(taskRequest.certificate.commonName)  \(taskRequest.certificate.teamID)", level: .info)
        append("profile  \(taskRequest.profile.displayName)  \(taskRequest.profile.applicationIdentifier)", level: .info)
        append("bundle  \(taskRequest.bundleIdentifier)", level: .detail)
        ActivityLogStore.shared.signEvent(
            name: signTitle,
            success: true,
            detail: "Sign started with \(taskRequest.certificate.commonName)",
            meta: [
                "bundle": taskRequest.bundleIdentifier,
                "cert": taskRequest.certificate.commonName,
                "team": taskRequest.certificate.teamID,
                "profile": taskRequest.profile.displayName,
                "profile_app_id": taskRequest.profile.applicationIdentifier,
                "ipa": taskRequest.ipa.url.lastPathComponent,
                "ipa_path": taskRequest.ipa.url.path,
                "phase": "started"
            ]
        )

        let key = IslandTaskKey.sign(UUID())
        islandKey = key
        islandTitle = taskRequest.displayName.isEmpty ? taskRequest.ipa.displayName : taskRequest.displayName
        SigningCancelCenter.shared.register(key) { [weak self] in
            self?.cancel()
        }
        reportIsland(progress: 0.04, phase: SigningPhase.preparing.title, detail: taskRequest.certificate.commonName)

        tasks.replace(key: signingTaskKey) { [weak self] token in
            guard let self else { return }
            do {
                let output = try await SigningEngine.sign(taskRequest) { [weak self] update in
                    Task { @MainActor [weak self] in
                        guard let self, self.tasks.isCurrent(token, for: self.signingTaskKey) else { return }
                        self.apply(update)
                    }
                }
                guard self.tasks.isCurrent(token, for: self.signingTaskKey) else { return }
                self.finish(output: output, error: nil)
            } catch {
                guard self.tasks.isCurrent(token, for: self.signingTaskKey) else { return }
                self.finish(output: nil, error: error)
            }
        }
    }

    func cancel() {
        guard isRunning else { return }
        cancelled = true
        tasks.cancel(key: signingTaskKey)
        append("cancelling…", level: .warning)
    }

    private func apply(_ update: SigningUpdate) {
        if let phase = update.phase { self.phase = phase }
        if let progress = update.progress {
            self.progress = max(self.progress, min(1, progress))
        }
        if let text = update.text {
            append(text, level: update.level)
        }
        reportIsland(progress: progress, phase: phase.title, detail: update.text ?? "")
    }

    private func reportIsland(progress: Double, phase: String, detail: String) {
        guard let key = islandKey else { return }
        let percent = Int((min(max(progress, 0), 1) * 100).rounded())
        guard percent != islandPercent || phase != islandPhase else { return }
        islandPercent = percent
        islandPhase = phase
        IslandActivityManager.shared.start(
            key: key,
            kind: IslandTaskKind.sign,
            title: islandTitle,
            phase: phase,
            detail: String(detail.prefix(80)),
            progress: min(max(progress, 0), 1)
        )
    }

    private func finish(output: URL?, error: Error?) {
        isRunning = false
        ticker?.invalidate()
        ticker = nil
        if let startedAt {
            elapsed = Date().timeIntervalSince(startedAt)
        }
        let key = islandKey
        let name = islandTitle.isEmpty ? (output?.deletingPathExtension().lastPathComponent ?? "IPA") : islandTitle
        if let output, !cancelled {
            SoundEffects.play(.success)
            phase = .completed
            progress = 1
            outcome = .completed
            outputURL = output
            append("done  \(output.lastPathComponent)", level: .success)
            ActivityLogStore.shared.signEvent(
                name: name,
                success: true,
                detail: "Signed IPA ready · \(output.path)",
                meta: [
                    "output": output.lastPathComponent,
                    "path": output.path,
                    "elapsed": String(format: "%.3fs", elapsed),
                    "phase": "\(phase)"
                ],
                transcript: transcriptText
            )
            if let key {
                IslandActivityManager.shared.finish(key: key, detail: output.lastPathComponent)
            }
        } else {
            let message = error?.localizedDescription ?? "sign_err_unknown".localized
            errorMessage = message
            if cancelled {
                outcome = .cancelled
            } else if let engineError = error as? SigningEngineError, case .cancelled = engineError {
                outcome = .cancelled
            } else {
                outcome = .failed
            }
            SoundEffects.play(cancelled ? .fall : .error)
            append("failed  \(message)", level: .failure)
            ActivityLogStore.shared.signEvent(
                name: name,
                success: false,
                detail: message,
                meta: [
                    "cancelled": cancelled ? "yes" : "no",
                    "elapsed": String(format: "%.3fs", elapsed),
                    "error": message
                ],
                transcript: transcriptText
            )
            if let key {
                IslandActivityManager.shared.fail(
                    key: key,
                    reason: message,
                    cancelled: outcome == .cancelled
                )
            }
        }
        SigningCancelCenter.shared.unregister(key)
        islandKey = nil
    }

    private func append(_ text: String, level: DecryptLogLevel) {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else { return }
        lines.append(DecryptLogLine(text: trimmed, level: level, time: Date()))
        if lines.count > 800 {
            lines.removeFirst(lines.count - 800)
        }
    }

    /// Clears prior session UI (result / install) without starting a new sign.
    func clearResults() {
        guard !isRunning else { return }
        reset()
    }

    private func reset() {
        tasks.cancel(key: signingTaskKey)
        ticker?.invalidate()
        ticker = nil
        SigningCancelCenter.shared.unregister(islandKey)
        islandKey = nil
        islandTitle = ""
        islandPercent = -1
        islandPhase = ""
        phase = .idle
        outcome = .idle
        progress = 0
        lines.removeAll()
        elapsed = 0
        isRunning = false
        outputURL = nil
        errorMessage = nil
        cancelled = false
        startedAt = nil
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let startedAt = self.startedAt else { return }
                self.elapsed = Date().timeIntervalSince(startedAt)
            }
        }
    }

    deinit {
        ticker?.invalidate()
    }
}

struct SigningIPAInfo: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let fileSize: Int64
    let bundleIdentifier: String
    let version: String
    let build: String
    let displayName: String
    let name: String
    let isEncrypted: Bool
    let requiredEntitlementKeys: Set<String>
    let hasOriginalProfile: Bool
    let iconPNG: Data?

    var fileName: String { url.lastPathComponent }

    var sizeText: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: fileSize)
    }

    private static func mainExecutableIsEncrypted(
        data: Data,
        entries: [FastZipArchive.CentralDirectoryEntry],
        appInfoEntry: FastZipArchive.CentralDirectoryEntry,
        executableName: String?
    ) -> Bool {
        guard let executableName, !executableName.isEmpty else { return false }
        let prefix = String(appInfoEntry.filename.dropLast("Info.plist".count))
        let executablePath = prefix + executableName
        guard let entry = entries.first(where: { $0.filename == executablePath }),
              let executableData = try? FastZipArchive.extractSingleEntry(from: data, entry: entry) else {
            return false
        }
        return machOIsEncrypted(executableData)
    }

    private static func machOIsEncrypted(_ data: Data) -> Bool {
        guard data.count >= 32 else { return false }
        // FastZip store extracts return slices with startIndex != 0. Data[Int] is
        // absolute (not relative to count) and traps with EXC_BREAKPOINT on those.
        func readUInt32(_ offset: Int) -> UInt32 {
            guard offset >= 0, offset + 4 <= data.count else { return 0 }
            let i = data.index(data.startIndex, offsetBy: offset)
            return UInt32(data[i])
                | (UInt32(data[data.index(i, offsetBy: 1)]) << 8)
                | (UInt32(data[data.index(i, offsetBy: 2)]) << 16)
                | (UInt32(data[data.index(i, offsetBy: 3)]) << 24)
        }
        let magic = readUInt32(0)
        let is64 = magic == 0xfeedfacf
        let is32 = magic == 0xfeedface
        guard is64 || is32 else { return false }
        let headerSize = is64 ? 32 : 28
        let commandCount = readUInt32(16)
        var offset = headerSize
        for _ in 0..<commandCount {
            guard offset + 8 <= data.count else { break }
            let command = readUInt32(offset)
            let commandSize = readUInt32(offset + 4)
            guard commandSize >= 8, offset + Int(commandSize) <= data.count else { break }
            if command == 0x21 || command == 0x2c, offset + 20 <= data.count {
                if readUInt32(offset + 16) != 0 { return true }
            }
            offset += Int(commandSize)
        }
        return false
    }

    static func read(url: URL) throws -> SigningIPAInfo {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        guard let eocd = FastZipArchive.findEndOfCentralDirectory(in: data),
              let entries = try? FastZipArchive.readCentralDirectory(from: data, eocd: eocd),
              let infoEntry = entries.first(where: {
                  let parts = $0.filename.split(separator: "/").map(String.init)
                  return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
              }),
              let infoData = try? FastZipArchive.extractSingleEntry(from: data, entry: infoEntry),
              let plist = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              let bundleIdentifier = plist["CFBundleIdentifier"] as? String,
              !bundleIdentifier.isEmpty else {
            throw SigningEngineError.missingInput(url.lastPathComponent)
        }
        let version = (plist["CFBundleShortVersionString"] as? String) ?? "1.0"
        let build = (plist["CFBundleVersion"] as? String) ?? ""
        let displayName = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? bundleIdentifier
        let name = (plist["CFBundleName"] as? String) ?? displayName
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        let encrypted = mainExecutableIsEncrypted(
            data: data,
            entries: entries,
            appInfoEntry: infoEntry,
            executableName: plist["CFBundleExecutable"] as? String
        )
        let appPrefix = String(infoEntry.filename.dropLast("Info.plist".count))
        let originalProfilePath = appPrefix + "embedded.mobileprovision"
        var requiredEntitlementKeys: Set<String> = []
        var hasOriginalProfile = false
        if let profileEntry = entries.first(where: { $0.filename == originalProfilePath }),
           let profileData = try? FastZipArchive.extractSingleEntry(from: data, entry: profileEntry),
           let metadata = try? SigningParser.profile(data: profileData) {
            requiredEntitlementKeys = Set(metadata.entitlementKeys)
            hasOriginalProfile = true
        }
        let iconPNG = IPAIconExtractor.iconPNG(
            from: data,
            entries: entries,
            infoPlist: plist,
            appPrefix: appPrefix
        )
        return SigningIPAInfo(
            url: url,
            fileSize: size,
            bundleIdentifier: bundleIdentifier,
            version: version,
            build: build,
            displayName: displayName,
            name: name,
            isEncrypted: encrypted,
            requiredEntitlementKeys: requiredEntitlementKeys,
            hasOriginalProfile: hasOriginalProfile,
            iconPNG: iconPNG
        )
    }
}

enum SigningInstallerError: LocalizedError {
    case serverUnavailable
    case manifestUnavailable
    case openFailed

    var errorDescription: String? {
        switch self {
        case .serverUnavailable: return "sign_install_server_unavailable".localized
        case .manifestUnavailable: return "sign_install_manifest_unavailable".localized
        case .openFailed: return "sign_install_open_failed".localized
        }
    }
}

enum SigningInstallPhase: Equatable {
    case idle
    case preparing
    case connecting
    case transferring(Double)
    case awaitingSystem
    case delivered
    case failed(String)

    var isTerminalFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

@MainActor
enum SigningInstaller {
    static func install(
        ipaURL: URL,
        onPhase: (@MainActor (SigningInstallPhase) -> Void)? = nil
    ) async throws {
        let info = try SigningIPAInfo.read(url: ipaURL)
        if NativeInstaller.isSelected {
            do {
                try await NativeInstaller.install(
                    ipaURL: ipaURL,
                    bundleID: info.bundleIdentifier,
                    name: info.displayName,
                    version: info.version,
                    onPhase: onPhase
                )
                return
            } catch {
                print("[SignInstall] Native install unavailable, falling back to local HTTPS: \(error.localizedDescription)")
            }
        }
        // Prefer on-device HTTPS plist (localhost.flarestore.vip — works offline).
        // Forge OTA is a secondary path: local IPA server + HTTPS genPlist wrapper
        // for itms-services (plain http:// manifests are rejected by iOS).
        do {
            try await installViaLocalHTTPS(ipaURL: ipaURL, onPhase: onPhase)
        } catch {
            print("[SignInstall] Local HTTPS install failed, trying Forge OTA: \(error.localizedDescription)")
            try await SigningOTAInstaller.install(ipaURL: ipaURL, info: info, onPhase: onPhase)
        }
    }

    static func installViaLocalHTTPS(
        ipaURL: URL,
        onPhase: (@MainActor (SigningInstallPhase) -> Void)? = nil
    ) async throws {
        onPhase?(.preparing)
        let info = try SigningIPAInfo.read(url: ipaURL)
        let requestID = UUID()
        var backgroundTask: UIBackgroundTaskIdentifier = .invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "signing.install") {
            DispatchQueue.main.async {
                guard backgroundTask != .invalid else { return }
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
        InstallKeepAlive.shared.start()
        let port = HTTPServerManager.shared.allocatePort()
        let host = currentLocalIPv4() ?? "127.0.0.1"
        let appInfo = AppInfo(
            name: info.displayName.isEmpty ? info.name : info.displayName,
            version: info.version,
            bundleIdentifier: info.bundleIdentifier,
            path: ipaURL.path,
            localPath: ipaURL.path
        )
        HTTPServerManager.shared.startServer(
            for: requestID,
            port: port,
            host: host,
            ipaPath: ipaURL.path,
            appInfo: appInfo
        )

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 15
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)

        let healthURLString = "https://\(installServerHost):\(port)/health"
        var healthy = false
        for _ in 1...20 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let url = URL(string: healthURLString) else { break }
            if let (_, response) = try? await session.data(from: url),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                healthy = true
                break
            }
        }
        guard healthy else {
            HTTPServerManager.shared.stopServer(for: requestID)
            InstallKeepAlive.shared.stop()
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
            onPhase?(.failed(SigningInstallerError.serverUnavailable.localizedDescription))
            throw SigningInstallerError.serverUnavailable
        }
        onPhase?(.connecting)

        let manifestString = "https://\(installServerHost):\(port)/plist/\(info.bundleIdentifier)"
        guard let manifestURL = URL(string: manifestString),
              let (data, response) = try? await session.data(from: manifestURL),
              (response as? HTTPURLResponse)?.statusCode == 200,
              String(data: data, encoding: .utf8)?.contains("<plist") == true else {
            HTTPServerManager.shared.stopServer(for: requestID)
            InstallKeepAlive.shared.stop()
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
            throw SigningInstallerError.manifestUnavailable
        }

        let itmsString = "itms-services://?action=download-manifest&url=" + queryEncodedForInstall(manifestString)
        guard let itmsURL = URL(string: itmsString), UIApplication.shared.canOpenURL(itmsURL) else {
            HTTPServerManager.shared.stopServer(for: requestID)
            InstallKeepAlive.shared.stop()
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
            throw SigningInstallerError.openFailed
        }

        let opened = await withCheckedContinuation { continuation in
            UIApplication.shared.open(itmsURL, options: [:]) { success in
                continuation.resume(returning: success)
            }
        }
        guard opened else {
            HTTPServerManager.shared.stopServer(for: requestID)
            InstallKeepAlive.shared.stop()
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
            onPhase?(.failed(SigningInstallerError.openFailed.localizedDescription))
            throw SigningInstallerError.openFailed
        }
        // Match Forge OTA UX: handoff succeeded; iOS finishes the install.
        onPhase?(.awaitingSystem)
        onPhase?(.delivered)

        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 600) {
            Task { @MainActor in
                HTTPServerManager.shared.stopServer(for: requestID)
                InstallKeepAlive.shared.stop()
                if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
            }
        }
    }
}

private func queryEncodedForInstall(_ value: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}
