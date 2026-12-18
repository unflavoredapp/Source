import SwiftUI

/// Dedicated Settings controller for the website FairPlay decrypt worker.
struct WebsiteDecryptWorkerSettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    @AppStorage(BackgroundKeepAlive.enabledKey) private var keepAlive = true
    @AppStorage(RemoteDecryptWorker.enabledKey) private var webDecryptWorker = true
    @ObservedObject private var webDecrypt = RemoteDecryptWorker.shared

    private var accent: Color { themeManager.accentColor }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }
    private var hairline: Color { Color.primary.opacity(0.08) }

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
            // Refresh arming when opening this screen.
            RemoteDecryptWorker.shared.setEnabled(webDecryptWorker)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Website decrypt worker")
                .font(.system(size: 22, weight: .bold))
            Text("Arm \(AirShareBrand.displayName) so delvek.bot can hand FairPlay jobs to this phone. Keep Wi‑Fi on while armed.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }

    private var workerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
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
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private var keepAliveHintCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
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
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tips")
                .font(.system(size: 15, weight: .semibold))
            Text("· Identity \(InstallFingerprintStore.shared.code.isEmpty ? "\(AirShareBrand.licenseCodePrefix)-…" : InstallFingerprintStore.shared.code)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
            Text("· Leave \(AirShareBrand.displayName) open on Wi‑Fi while a job is claimed.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("· Store-bot downloads still work without this worker; this arms the in-app FairPlay phone.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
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
