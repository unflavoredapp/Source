import Combine
import Foundation
import MultipeerConnectivity
import UIKit

/// Bidirectional same-Wi‑Fi IPA transfer between two FairDump phones.
/// Large packages use Multipeer resource APIs (streamed + progress); tiny
/// payloads can still use the legacy IPA1 data frame as a fallback.
@MainActor
final class WiFiIPATransferService: NSObject, ObservableObject {
    static let shared = WiFiIPATransferService()

    /// Multipeer service type — max 15 characters, lowercase + hyphens.
    static let serviceType = "ipalore-ipa"
    /// Prefer resource transfer above this size (MCSession data is unreliable for big IPAs).
    private static let resourceThreshold: Int64 = 256 * 1024

    @Published private(set) var isAdvertising = false
    @Published private(set) var isBrowsing = false
    @Published private(set) var peers: [MCPeerID] = []
    @Published private(set) var connectedPeers: [MCPeerID] = []
    @Published private(set) var status = "Idle"
    @Published private(set) var progress: Double = 0
    @Published private(set) var lastError: String?
    /// Library “Send to nearby phone” can stash a file here for the peer picker.
    @Published var pendingSendURL: URL?

    private let peerID: MCPeerID
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var sendProgressObserver: NSKeyValueObservation?
    private var receiveProgressObserver: NSKeyValueObservation?

    private override init() {
        let name = UIDevice.current.name
        peerID = MCPeerID(displayName: String(name.prefix(40)))
        super.init()
        session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
    }

    func startAdvertising() {
        stopAdvertising()
        let adv = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: ["app": AirShareBrand.displayName],
            serviceType: Self.serviceType
        )
        adv.delegate = self
        adv.startAdvertisingPeer()
        advertiser = adv
        isAdvertising = true
        status = "Discoverable as \(peerID.displayName)"
    }

    func stopAdvertising() {
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        isAdvertising = false
    }

    func startBrowsing() {
        stopBrowsing()
        let br = MCNearbyServiceBrowser(peer: peerID, serviceType: Self.serviceType)
        br.delegate = self
        br.startBrowsingForPeers()
        browser = br
        isBrowsing = true
        status = "Looking for nearby phones…"
    }

    func stopBrowsing() {
        browser?.stopBrowsingForPeers()
        browser = nil
        isBrowsing = false
        peers = []
    }

    func ensureReadyForSend() {
        if !isAdvertising { startAdvertising() }
        if !isBrowsing { startBrowsing() }
    }

    func invite(_ peer: MCPeerID) {
        browser?.invitePeer(peer, to: session, withContext: nil, timeout: 30)
        status = "Inviting \(peer.displayName)…"
    }

    func sendIPA(at url: URL, to peer: MCPeerID) {
        lastError = nil
        progress = 0
        status = "Sending \(url.lastPathComponent)…"
        guard session.connectedPeers.contains(peer) else {
            lastError = "Not connected to \(peer.displayName) yet — tap Invite first."
            status = "Not connected"
            return
        }

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        if size > 0, size < Self.resourceThreshold {
            sendAsDataFrame(url: url, to: peer)
            return
        }
        sendAsResource(url: url, to: peer)
    }

    private func sendAsResource(url: URL, to peer: MCPeerID) {
        let name = url.lastPathComponent
        let progress = session.sendResource(at: url, withName: name, toPeer: peer) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.sendProgressObserver = nil
                if let error {
                    self.lastError = error.localizedDescription
                    self.status = "Send failed"
                    self.progress = 0
                } else {
                    self.progress = 1
                    self.status = "Sent \(name)"
                    self.pendingSendURL = nil
                }
            }
        }
        sendProgressObserver = progress?.observe(\.fractionCompleted, options: [.new]) { [weak self] prog, _ in
            Task { @MainActor in
                self?.progress = prog.fractionCompleted
                self?.status = String(format: "Sending \(name) · %.0f%%", prog.fractionCompleted * 100)
            }
        }
    }

    private func sendAsDataFrame(url: URL, to peer: MCPeerID) {
        do {
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            let name = url.lastPathComponent
            var header = Data()
            var magic = UInt32(0x49504131).bigEndian // "IPA1"
            var nameLen = UInt32(name.utf8.count).bigEndian
            var bodyLen = UInt64(data.count).bigEndian
            header.append(Data(bytes: &magic, count: 4))
            header.append(Data(bytes: &nameLen, count: 4))
            header.append(Data(name.utf8))
            header.append(Data(bytes: &bodyLen, count: 8))
            try session.send(header + data, toPeers: [peer], with: .reliable)
            progress = 1
            status = "Sent \(name)"
            pendingSendURL = nil
        } catch {
            lastError = error.localizedDescription
            status = "Send failed"
        }
    }

    func disconnect() {
        sendProgressObserver = nil
        receiveProgressObserver = nil
        session.disconnect()
        stopAdvertising()
        stopBrowsing()
        connectedPeers = []
        status = "Idle"
        progress = 0
    }

    private func importReceivedFile(at url: URL, named name: String) {
        let dest = AppPaths.dir("wifi-inbox").appendingPathComponent(name)
        do {
            if url.standardizedFileURL != dest.standardizedFileURL {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: url, to: dest)
            }
            progress = 1
            status = "Received \(name)"
            let failures = IncomingIPAImporter.importURLs([dest])
            if failures.isEmpty {
                status = "Imported \(name) into Library"
                TabRouter.shared.select(.downloads)
            } else {
                lastError = "Saved but import failed: \(failures.joined(separator: ", "))"
            }
        } catch {
            lastError = error.localizedDescription
            status = "Receive failed"
        }
    }
}

extension WiFiIPATransferService: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            switch state {
            case .connected:
                self.status = "Connected to \(peerID.displayName)"
                if !self.peers.contains(where: { $0.displayName == peerID.displayName }) {
                    self.peers.append(peerID)
                }
                if !self.connectedPeers.contains(where: { $0.displayName == peerID.displayName }) {
                    self.connectedPeers.append(peerID)
                }
            case .connecting:
                self.status = "Connecting to \(peerID.displayName)…"
            case .notConnected:
                self.peers.removeAll { $0.displayName == peerID.displayName }
                self.connectedPeers.removeAll { $0.displayName == peerID.displayName }
                self.status = "Disconnected from \(peerID.displayName)"
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            self.handleIncomingData(data, from: peerID)
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didReceive stream: InputStream,
        withName streamName: String,
        fromPeer peerID: MCPeerID
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {
        Task { @MainActor in
            self.status = "Receiving \(resourceName)…"
            self.progress = 0
            self.receiveProgressObserver = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] prog, _ in
                Task { @MainActor in
                    self?.progress = prog.fractionCompleted
                    self?.status = String(format: "Receiving \(resourceName) · %.0f%%", prog.fractionCompleted * 100)
                }
            }
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {
        Task { @MainActor in
            self.receiveProgressObserver = nil
            if let error {
                self.lastError = error.localizedDescription
                self.status = "Receive failed"
                self.progress = 0
                return
            }
            guard let localURL else {
                self.lastError = "Missing received file"
                self.status = "Receive failed"
                return
            }
            self.importReceivedFile(at: localURL, named: resourceName)
        }
    }

    @MainActor
    private func handleIncomingData(_ data: Data, from peer: MCPeerID) {
        guard data.count > 16 else {
            lastError = "Truncated transfer from \(peer.displayName)"
            return
        }
        var offset = 0
        let magic: UInt32 = data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        offset += 4
        guard magic == 0x49504131 else {
            lastError = "Unknown transfer format"
            return
        }
        let nameLen = Int(data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
        offset += 4
        guard nameLen > 0, nameLen < 512, data.count >= offset + nameLen + 8 else {
            lastError = "Bad filename header"
            return
        }
        let nameData = data.subdata(in: offset..<(offset + nameLen))
        offset += nameLen
        let name = String(data: nameData, encoding: .utf8) ?? "transfer.ipa"
        let bodyLen = Int(data.subdata(in: offset..<(offset + 8)).withUnsafeBytes { $0.load(as: UInt64.self).bigEndian })
        offset += 8
        guard bodyLen > 0, data.count >= offset + bodyLen else {
            lastError = "Incomplete IPA body"
            return
        }
        let body = data.subdata(in: offset..<(offset + bodyLen))
        let dest = AppPaths.dir("wifi-inbox").appendingPathComponent(name)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try body.write(to: dest, options: .atomic)
            importReceivedFile(at: dest, named: name)
        } catch {
            lastError = error.localizedDescription
            status = "Receive failed"
        }
    }
}

extension WiFiIPATransferService: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        Task { @MainActor in
            invitationHandler(true, self.session)
            self.status = "Accepted \(peerID.displayName)"
        }
    }

    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didNotStartAdvertisingPeer error: Error
    ) {
        Task { @MainActor in
            self.lastError = error.localizedDescription
            self.isAdvertising = false
            self.status = "Advertise failed"
        }
    }
}

extension WiFiIPATransferService: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        Task { @MainActor in
            if !self.peers.contains(where: { $0.displayName == peerID.displayName }) {
                self.peers.append(peerID)
            }
            self.status = "Found \(peerID.displayName)"
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in
            self.peers.removeAll { $0.displayName == peerID.displayName }
        }
    }

    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        didNotStartBrowsingForPeers error: Error
    ) {
        Task { @MainActor in
            self.lastError = error.localizedDescription
            self.isBrowsing = false
            self.status = "Browse failed"
        }
    }
}
