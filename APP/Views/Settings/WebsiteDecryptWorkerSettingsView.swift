import SwiftUI
import UserNotifications

/// Dedicated Settings controller for the website FairPlay decrypt worker.
struct WebsiteDecryptWorkerSettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    @AppStorage(BackgroundKeepAlive.enabledKey) private var keepAlive = true
    @AppStorage(RemoteDecryptWorker.enabledKey) private var webDecryptWorker = true
    @AppStorage(RemoteDecryptWorker.Prefs.autoClaimKey) private var autoClaim = true
    @AppStorage(RemoteDecryptWorker.Prefs.wifiOnlyKey) private var wifiOnly = false
    @AppStorage(RemoteDecryptWorker.Prefs.notifyClaimKey) private var notifyClaim = true
    @AppStorage(RemoteDecryptWorker.Prefs.notifyFailKey) private var notifyFail = true
    @AppStorage(RemoteDecryptWorker.Prefs.notifyDoneKey) private var notifyDone = true
    @AppStorage(RemoteDecryptWorker.Prefs.maxJobMBKey) private var maxJobMB = 2048
    @AppStorage(RemoteDecryptWorker.Prefs.timeoutSecKey) private var timeoutSec = 600
    @AppStorage(StoreBagProxy.enabledKey) private var storeBagProxy = true
    @AppStorage(StoreBagProxy.preferFirstKey) private var storeBagPreferFirst = false

    @ObservedObject private var webDecrypt = RemoteDecryptWorker.shared
    @State private var copiedLore = false

    private var accent: Color { themeManager.accentColor }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }
    private var hairline: Color { Color.primary.opacity(0.08) }

    private var loreCode: String {
        InstallFingerprintStore.shared.code
    }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 28
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                workerCard
                claimCard
                proxyCard
                notifyCard
                limitsCard
                telegramCard
                keepAliveHintCard
                tipsCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, tabBottomClearance)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("Website decrypt")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            RemoteDecryptWorker.shared.setEnabled(webDecryptWorker)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Website decrypt worker")
                .font(.system(size: 22, weight: .bold))
            Text("Arm \(AirShareBrand.displayName) so fairdump.com can hand FairPlay jobs to this phone. Keep Wi‑Fi on while armed.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }

    private var workerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                iconBadge("globe")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Worker armed")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Poll decrypt jobs without staying on the decrypt tab.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Toggle("", isOn: $webDecryptWorker)
                    .labelsHidden()
                    .tint(accent)
                    .onChange(of: webDecryptWorker) { on in
                        RemoteDecryptWorker.shared.setEnabled(on)
                    }
            }

            if webDecryptWorker {
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(statusDot)
                        .frame(width: 8, height: 8)
                        .padding(.top, 4)
                    Text(statusLine)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 50)
            }
        }
        .modifier(SettingsPanel(panel: panel, hairline: hairline))
    }

    private var claimCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Claiming")
            toggleRow(
                title: "Auto-claim",
                subtitle: "Claim pending jobs as soon as they appear.",
                isOn: $autoClaim
            )
            Divider().opacity(0.35)
            toggleRow(
                title: "Prefer Wi‑Fi only",
                subtitle: "Skip claiming while on cellular.",
                isOn: $wifiOnly
            )
        }
        .modifier(SettingsPanel(panel: panel, hairline: hairline))
    }

    private var notifyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Notifications")
            toggleRow(
                title: "On claim",
                subtitle: "Banner when a job is claimed in background.",
                isOn: $notifyClaim
            )
            .onChange(of: notifyClaim) { on in
                if on { requestNotifyPermission() }
            }
            Divider().opacity(0.35)
            toggleRow(
                title: "On fail",
                subtitle: "Banner when claim, decrypt, or upload fails.",
                isOn: $notifyFail
            )
            .onChange(of: notifyFail) { on in
                if on { requestNotifyPermission() }
            }
            Divider().opacity(0.35)
            toggleRow(
                title: "On done",
                subtitle: "Banner when the decrypted IPA is ready.",
                isOn: $notifyDone
            )
            .onChange(of: notifyDone) { on in
                if on { requestNotifyPermission() }
            }
        }
        .modifier(SettingsPanel(panel: panel, hairline: hairline))
    }

    private var limitsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Limits")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Max job size")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(maxJobMB <= 0 ? "Unlimited" : "\(maxJobMB) MB")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { Double(maxJobMB) },
                        set: { maxJobMB = Int($0.rounded()) }
                    ),
                    in: 0...4096,
                    step: 128
                )
                .tint(accent)
                Text("0 = no size cap. Oversized VPS downloads are rejected.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Divider().opacity(0.35)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Download timeout")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("\(timeoutSec)s")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { Double(timeoutSec) },
                        set: { timeoutSec = Int($0.rounded()) }
                    ),
                    in: 60...3600,
                    step: 30
                )
                .tint(accent)
                Text("HTTP timeout for the encrypted IPA download from the VPS.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .modifier(SettingsPanel(panel: panel, hairline: hairline))
    }

    private var proxyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("VPS Store proxy")
            toggleRow(
                title: "Bag proxy on HTTP 403",
                subtitle: "Retry DownloadDispatch / buyProduct (403/421/timeouts) via \(AirShareBrand.domain) — phone still signs; VPS egress + redirect hops.",
                isOn: $storeBagProxy
            )
            if storeBagProxy {
                Divider().opacity(0.35)
                toggleRow(
                    title: "Prefer VPS first",
                    subtitle: "Skip the burned phone IP and send bag/buy through the VPS immediately. Cooldown engages after repeated proxy failures.",
                    isOn: $storeBagPreferFirst
                )
            }
        }
        .modifier(SettingsPanel(panel: panel, hairline: hairline))
    }

    private var telegramCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Telegram bot")
            HStack(spacing: 12) {
                iconBadge("link")
                VStack(alignment: .leading, spacing: 2) {
                    Text("loreID")
                        .font(.system(size: 15, weight: .semibold))
                    Text(loreCode.isEmpty ? "\(AirShareBrand.licenseCodePrefix)-…" : loreCode)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    guard !loreCode.isEmpty else { return }
                    UIPasteboard.general.string = loreCode
                    copiedLore = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        copiedLore = false
                    }
                } label: {
                    Text(copiedLore ? "Copied" : "Copy")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(loreCode.isEmpty)
            }

            Text("Open @FairDumpBot with your loreID so store downloads decrypt on this phone.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                if let url = RemoteDecryptWorker.Prefs.telegramLinkURL(for: loreCode) {
                    Link(destination: url) {
                        labelChip(title: "Open bot", systemImage: "paperplane.fill")
                    }
                }
                Button {
                    guard let url = RemoteDecryptWorker.Prefs.telegramLinkURL(for: loreCode) else { return }
                    UIPasteboard.general.string = url.absoluteString
                } label: {
                    labelChip(title: "Copy link", systemImage: "doc.on.doc")
                }
                .buttonStyle(.plain)
                .disabled(loreCode.isEmpty)
            }
        }
        .modifier(SettingsPanel(panel: panel, hairline: hairline))
    }

    private var keepAliveHintCard: some View {
        HStack(spacing: 12) {
            iconBadge("moon.stars.fill")
            VStack(alignment: .leading, spacing: 2) {
                Text("Background keep-alive")
                    .font(.system(size: 15, weight: .semibold))
                Text(
                    keepAlive
                        ? "Finish installs in background is on — the worker can stay alive."
                        : "Turn on Finish installs in background (Install method) so the worker can stay alive."
                )
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }
        .modifier(SettingsPanel(panel: panel, hairline: hairline))
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tips")
                .font(.system(size: 15, weight: .semibold))
            Text("· Leave \(AirShareBrand.displayName) open on Wi‑Fi while a job is claimed.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("· Store-bot downloads still work without this worker; this arms the in-app FairPlay phone.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("· After linking in Telegram, /worker shows this loreID’s armed state.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(accent)
        }
    }

    private func iconBadge(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(accent)
            .frame(width: 38, height: 38)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
    }

    private func labelChip(title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(accent.opacity(0.12))
            )
    }

    private func requestNotifyPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private var statusDot: Color {
        if webDecrypt.isBusy { return .orange }
        if webDecrypt.isSynced && keepAlive { return .green }
        if webDecrypt.isArmed { return .yellow }
        return .secondary
    }

    private var statusLine: String {
        if !keepAlive {
            return "Turn on “Finish installs in background” in Install method so the worker can stay alive."
        }
        if webDecrypt.isBusy {
            return webDecrypt.lastStatus ?? "Working…"
        }
        if webDecrypt.isSynced {
            return webDecrypt.lastStatus ?? "Synced with \(AirShareBrand.domain)"
        }
        if webDecrypt.isArmed {
            return webDecrypt.lastStatus ?? "Armed · waiting for \(AirShareBrand.domain) sync…"
        }
        return "Off"
    }
}

private struct SettingsPanel: ViewModifier {
    let panel: Color
    let hairline: Color

    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }
}
