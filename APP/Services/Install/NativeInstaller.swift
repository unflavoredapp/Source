import Combine
import Foundation
import ZIPFoundation
#if canImport(IDeviceSwift)
import IDeviceSwift
#endif

/// On-device installation through UNlicense's built-in local VPN + pairing (idevice),
/// matching AppAssassin / TetherLess NativeInstaller call shape.
@MainActor
final class NativeInstaller: ObservableObject {
    static let shared = NativeInstaller()

    static var isSelected: Bool { InstallMethod.current == .native }

    static var isStackReady: Bool {
        #if canImport(IDeviceSwift)
        return LocalDeviceVPN.extensionBundleIdentifier != nil
            && LocalDeviceVPN.hasPacketTunnelEntitlement
        #else
        return false
        #endif
    }

    static var readinessMessage: String {
        if isStackReady { return "install_native_ready".localized }
        if LocalDeviceVPN.extensionBundleIdentifier == nil {
            return "install_native_missing_tunnel".localized
        }
        if !LocalDeviceVPN.hasPacketTunnelEntitlement {
            return "install_native_missing_entitlement".localized
        }
        return "install_native_missing_idevice".localized
    }

    /// Original (compressed) IPA each signed IPA was made from, so the upload can reuse its compressed bytes.
    /// Set by whoever signs, keyed by the signed IPA's path. In memory only.
    private nonisolated(unsafe) static var originals: [String: URL] = [:]
    private static let originalsLock = NSLock()

    nonisolated static func original(forSigned url: URL) -> URL? {
        originalsLock.lock()
        defer { originalsLock.unlock() }
        return originals[url.path]
    }

    nonisolated static func registerOriginal(_ original: URL, forSigned signed: URL) {
        originalsLock.lock()
        originals[signed.path] = original
        originalsLock.unlock()
    }

    /// A re-signed copy keeps the same unsigned original for the fast repack.
    nonisolated static func carryOriginal(from old: URL, to new: URL) {
        originalsLock.lock()
        defer { originalsLock.unlock() }
        if let o = originals[old.path] { originals[new.path] = o }
    }

    struct Job: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let bundleID: String
    }

    enum Stage: Equatable, Hashable {
        case idle, packing, connecting, uploading, installing, done, failed(String)

        var label: String {
            switch self {
            case .idle: return ""
            case .packing: return "Compressing for a faster upload…"
            case .connecting: return "Connecting to this device…"
            case .uploading: return "Sending IPA…"
            case .installing: return "Installing…"
            case .done: return "Installed"
            case .failed(let m): return m
            }
        }
    }

    @Published private(set) var job: Job?
    @Published private(set) var stage: Stage = .idle
    @Published private(set) var progress: Double = 0
    /// Per-stage seconds of the last finished install, e.g. [("Connect", 1.2), ("Upload", 4.0), ("Install", 6.1)].
    @Published private(set) var timings: [(label: String, seconds: Double)] = []
    private var marks: [(stage: Stage, at: Date)] = []

    /// "Connect 1.2s · Upload 4.0s · Install 6.1s · Total 11.3s"
    var timingSummary: String {
        guard !timings.isEmpty else { return "" }
        let total = timings.reduce(0) { $0 + $1.seconds }
        return (timings.map { String(format: "%@ %.1fs", $0.label, $0.seconds) } + [String(format: "Total %.1fs", total)])
            .joined(separator: " · ")
    }

    private func enter(_ new: Stage) {
        guard stage != new else { return }
        stage = new
        if !marks.contains(where: { $0.stage == new }) { marks.append((new, Date())) }
    }

    private func finishTimings() {
        let end = Date()
        let labels: [Stage: String] = [
            .packing: "Pack",
            .connecting: "Connect",
            .uploading: "Upload",
            .installing: "Install"
        ]
        let ordered = marks.compactMap { m in labels[m.stage].map { (label: $0, at: m.at) } }
        var out: [(label: String, seconds: Double)] = []
        for (idx, e) in ordered.enumerated() {
            let next = idx + 1 < ordered.count ? ordered[idx + 1].at : end
            out.append((e.label, max(0, next.timeIntervalSince(e.at))))
        }
        timings = out
    }

    var isActive: Bool {
        switch stage {
        case .packing, .connecting, .uploading, .installing: return true
        default: return false
        }
    }

    private var observer: AnyCancellable?
    private var workflowID: UUID?
    private init() {}

    enum InstallError: LocalizedError {
        case notReady(String)
        case ipaMissing
        case busy
        case message(String)

        var errorDescription: String? {
            switch self {
            case .notReady(let message): return message
            case .ipaMissing: return "sign_install_ipa_missing".localized
            case .busy: return "A native install is already running."
            case .message(let message): return message
            }
        }
    }

    /// Entry point used by `SigningInstaller` (same signature as the previous stub).
    static func install(
        ipaURL: URL,
        bundleID: String,
        name: String,
        version: String,
        onPhase: (@MainActor (SigningInstallPhase) -> Void)? = nil
    ) async throws {
        try await shared.install(
            ipaURL: ipaURL,
            bundleID: bundleID,
            name: name,
            version: version,
            onPhase: onPhase
        )
    }

    func install(
        ipaURL: URL,
        bundleID: String,
        name: String,
        version: String,
        onPhase: (@MainActor (SigningInstallPhase) -> Void)? = nil
    ) async throws {
        guard FileManager.default.fileExists(atPath: ipaURL.path) else {
            throw InstallError.ipaMissing
        }
        guard Self.isStackReady else {
            throw InstallError.notReady(Self.readinessMessage)
        }
        guard !isActive else { throw InstallError.busy }

        #if canImport(IDeviceSwift)
        let manager = DeviceInstallationManager.shared
        let viewModel = InstallerStatusViewModel(isIdevice: true)
        let id = UUID()
        workflowID = id
        job = Job(name: name, bundleID: bundleID)
        timings = []
        marks = []
        enter(.packing)
        progress = 0
        onPhase?(.preparing)

        observer = viewModel.objectWillChange.sink { [weak self, weak viewModel] _ in
            DispatchQueue.main.async {
                guard let self, let viewModel, self.workflowID == id else { return }
                self.progress = viewModel.overallProgress
                switch viewModel.status {
                case .sendingManifest, .sendingPayload:
                    self.enter(.uploading)
                    onPhase?(.transferring(viewModel.overallProgress))
                case .installing:
                    self.enter(.installing)
                    onPhase?(.awaitingSystem)
                default:
                    break
                }
            }
        }

        manager.retainWorkflow(id)
        BackgroundKeepAlive.shared.begin(id.uuidString)
        defer {
            manager.releaseWorkflow(id)
            BackgroundKeepAlive.shared.end(id.uuidString)
            observer = nil
            workflowID = nil
            if case .done = stage {
                // keep job briefly for status UI; cleared on next install
            } else {
                job = nil
            }
        }

        var packedDir: URL?
        defer { if let packedDir { try? FileManager.default.removeItem(at: packedDir) } }

        do {
            // Prefer ZipDelta when the unsigned original is registered; otherwise
            // fall back to a full recompress, then the signed IPA as-is.
            var sendURL = ipaURL
            if let packed = try await Self.packedCopy(of: ipaURL, original: Self.original(forSigned: ipaURL)) {
                sendURL = packed
                packedDir = packed.deletingLastPathComponent()
            }
            try Task.checkCancellation()
            enter(.connecting)
            onPhase?(.connecting)
            try await manager.install(
                at: sendURL,
                viewModel: viewModel,
                suspend: bundleID == Bundle.main.bundleIdentifier,
                mode: manager.mode,
                bundleIdentifier: bundleID,
                isCurrent: { true }
            )
            progress = 1
            finishTimings()
            stage = .done
            AppAutoUpdater.shared.recordInstalled(bundleID: bundleID, name: name, version: version)
            onPhase?(.delivered)
        } catch is CancellationError {
            stage = .idle
            job = nil
            throw CancellationError()
        } catch {
            stage = .failed(error.localizedDescription)
            job = nil
            onPhase?(.failed(error.localizedDescription))
            throw error
        }
        #else
        throw InstallError.notReady(Self.readinessMessage)
        #endif
    }

    /// Smaller copy of a signed IPA in a temp folder, or nil if it's small / not worth it.
    /// Fast path: copy the original's compressed bytes for unchanged files (ZipDelta).
    /// Fallback: unpack and deflate everything.
    nonisolated static func packedCopy(of ipa: URL, original: URL?) async throws -> URL? {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let size = (try? fm.attributesOfItem(atPath: ipa.path)[.size] as? Int64) ?? 0
            guard size > 8_000_000 else { return nil }
            // Already compressed (the signer's fast packer): nothing to gain.
            if let list = try? ZipDelta.entries(of: ipa) {
                let u = list.reduce(UInt64(0)) { $0 + UInt64($1.uncomp) }
                let c = list.reduce(UInt64(0)) { $0 + UInt64($1.comp) }
                if u > 0, c * 10 < u * 9 { return nil }
            }
            if let original, fm.fileExists(atPath: original.path) {
                let root = fm.temporaryDirectory.appendingPathComponent(
                    "native-pack-\(UUID().uuidString)",
                    isDirectory: true
                )
                try? fm.createDirectory(at: root, withIntermediateDirectories: true)
                let out = root.appendingPathComponent("app.ipa")
                do {
                    try ZipDelta.repack(signed: ipa, original: original, to: out)
                    let newSize = (try? fm.attributesOfItem(atPath: out.path)[.size] as? Int64) ?? size
                    if newSize < size * 9 / 10 { return out }
                } catch {
                    // Fall through to the full recompress.
                }
                try? fm.removeItem(at: root)
            }
            let root = fm.temporaryDirectory.appendingPathComponent(
                "native-pack-\(UUID().uuidString)",
                isDirectory: true
            )
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            do {
                let src = root.appendingPathComponent("src", isDirectory: true)
                try fm.unzipItem(at: ipa, to: src)
                let out = root.appendingPathComponent("app.ipa")
                try fm.zipItem(
                    at: src.appendingPathComponent("Payload", isDirectory: true),
                    to: out,
                    shouldKeepParent: true,
                    compressionMethod: .deflate
                )
                try? fm.removeItem(at: src)
                let newSize = (try? fm.attributesOfItem(atPath: out.path)[.size] as? Int64) ?? size
                guard newSize < size * 9 / 10 else {
                    try? fm.removeItem(at: root)
                    return nil
                }
                return out
            } catch {
                try? fm.removeItem(at: root)
                return nil
            }
        }.value
    }
}
