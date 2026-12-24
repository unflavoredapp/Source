import MultipeerConnectivity
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Bidirectional Wi‑Fi IPA send/receive between nearby FairDump phones.
struct WiFiTransferSettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var transfer = WiFiIPATransferService.shared

    @State private var showPicker = false
    @State private var pendingSendPeer: MCPeerIDBox?

    private var accent: Color { themeManager.accentColor }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                headerCard
                controlsCard
                peersCard
                if transfer.progress > 0 {
                    ProgressView(value: transfer.progress)
                        .tint(accent)
                        .padding(.horizontal, 4)
                }
                if let err = transfer.lastError, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
            .padding(.bottom, 80)
        }
        .background(themeManager.backgroundColor.ignoresSafeArea())
        .navigationTitle("Wi‑Fi Transfer")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showPicker,
            allowedContentTypes: IncomingIPAImporter.packageContentTypes,
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let peer = pendingSendPeer?.peer {
                transfer.sendIPA(at: url, to: peer)
            }
            pendingSendPeer = nil
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Bidirectional Wi‑Fi IPA")
                .font(.system(size: 17, weight: .bold))
            Text("Same network · encrypted Multipeer · lands in Library")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Text(transfer.status)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(panel))
    }

    private var controlsCard: some View {
        VStack(spacing: 0) {
            toggleRow(
                title: "Make this phone discoverable",
                subtitle: "Others can find you as \(UIDevice.current.name)",
                isOn: Binding(
                    get: { transfer.isAdvertising },
                    set: { $0 ? transfer.startAdvertising() : transfer.stopAdvertising() }
                )
            )
            Divider().opacity(0.35)
            toggleRow(
                title: "Find nearby phones",
                subtitle: "Browse for other FairDump devices",
                isOn: Binding(
                    get: { transfer.isBrowsing },
                    set: { $0 ? transfer.startBrowsing() : transfer.stopBrowsing() }
                )
            )
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(panel))
    }

    private var peersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Peers")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)
            if transfer.peers.isEmpty {
                Text("No peers yet — enable discoverable on both phones.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(transfer.peers, id: \.displayName) { peer in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(peer.displayName)
                                .font(.system(size: 15, weight: .semibold))
                            Text("Tap Invite, then Send IPA")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Invite") {
                            transfer.invite(peer)
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(accent)
                        Button("Send") {
                            pendingSendPeer = MCPeerIDBox(peer: peer)
                            showPicker = true
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(accent)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(panel))
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().tint(accent)
        }
        .padding(14)
    }
}

/// Hashable wrapper so fileImporter can retain the selected peer.
private struct MCPeerIDBox: Hashable {
    let peer: MCPeerID
    static func == (lhs: MCPeerIDBox, rhs: MCPeerIDBox) -> Bool {
        lhs.peer.displayName == rhs.peer.displayName
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(peer.displayName)
    }
}
