import MultipeerConnectivity
import SwiftUI

/// Peer picker for Library → Send to nearby phone.
struct WiFiSendPeerSheet: View {
    let ipaURL: URL
    var appName: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var transfer = WiFiIPATransferService.shared

    private var accent: Color { themeManager.accentColor }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }
    private var title: String { appName ?? ipaURL.deletingPathExtension().lastPathComponent }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(.system(size: 17, weight: .bold))
                        Text(ipaURL.lastPathComponent)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Text(transfer.status)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                            .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(panel))

                    if transfer.progress > 0, transfer.progress < 1 {
                        ProgressView(value: transfer.progress)
                            .tint(accent)
                    }

                    peersCard

                    if let err = transfer.lastError, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
            .background(themeManager.backgroundColor.ignoresSafeArea())
            .navigationTitle("Send Nearby")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear {
                transfer.pendingSendURL = ipaURL
                transfer.ensureReadyForSend()
            }
            .onDisappear {
                if transfer.progress >= 1 || transfer.pendingSendURL == nil {
                    transfer.pendingSendURL = nil
                }
            }
        }
    }

    private var peersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Peers")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)
            if transfer.peers.isEmpty {
                Text("No peers yet — open Wi‑Fi Transfer on the other phone and make it discoverable.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(transfer.peers, id: \.displayName) { peer in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(peer.displayName)
                                .font(.system(size: 15, weight: .semibold))
                            Text(transfer.connectedPeers.contains(where: { $0.displayName == peer.displayName })
                                 ? "Connected · ready to send"
                                 : "Tap Invite, then Send")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Invite") { transfer.invite(peer) }
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(accent)
                        Button("Send") { transfer.sendIPA(at: ipaURL, to: peer) }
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
}
