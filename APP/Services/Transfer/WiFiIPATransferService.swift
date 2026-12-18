import Combine
import Foundation
import MultipeerConnectivity
import UIKit

/// Bidirectional same-Wi‑Fi IPA transfer between two ipaLore phones.
@MainActor
final class WiFiIPATransferService: NSObject, ObservableObject {
    static let shared = WiFiIPATransferService()

    /// Multipeer service type — max 15 characters, lowercase + hyphens.
    static let serviceType = "ipalore-ipa"

    @Published private(set) var isAdvertising = false
    @Published private(set) var isBrowsing = false
    @Published private(set) var peers: [MCPeerID] = []
    @Published private(set) var status = "Idle"
    @Published private(set) var progress: Double = 0
    @Published private(set) var lastError: String?

    private let peerID: MCPeerID
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var receiveFile: (url: URL, handle: FileHandle, expected: UInt64, name: String)?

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

    func invite(_ peer: MCPeerID) {
        browser?.invitePeer(peer, to: session, withContext: nil, timeout: 30)
        status = "Inviting \(peer.displayName)…"
    }

    func sendIPA(at url: URL, to peer: MCPeerID) {
        lastError = nil
        progress = 0
        status = "Sending \(url.lastPathComponent)…"
        guard session.connectedPeers.contains(peer) else {
            // Auto-invite then send once connected is complex; require connected peer.
            lastError = "Not connected to \(peer.displayName) yet — tap the peer first."
            status = "Not connected"
            return
        }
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
        } catch {
            lastError = error.localizedDescription
            status = "Send failed"
        }
    }

    func disconnect() {
        session.disconnect()
        stopAdvertising()
        stopBrowsing()
        status = "Idle"
        progress = 0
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
            case .connecting:
                self.status = "Connecting to \(peerID.displayName)…"
            case .notConnected:
                self.peers.removeAll { $0.displayName == peerID.displayName }
                self.status = "Disconnected from \(peerID.displayName)"
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            self.handleIncoming(data, from: peerID)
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
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {}

    @MainActor
    private func handleIncoming(_ data: Data, from peer: MCPeerID) {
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
