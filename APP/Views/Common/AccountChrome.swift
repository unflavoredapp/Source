import SwiftUI

/// Toggles the UnL account dropdown from any chrome chip (AirShare `ZefvAccount.panelShown`).
@MainActor
final class AccountChromeController: ObservableObject {
    static let shared = AccountChromeController()
    @Published var panelShown = false
    @Published var presentInstallLog = false
    private init() {}
}

/// Compact UnL / MDID account dropdown — replaces jumping straight to Install Log.
struct AccountDropdownPanel: View {
    @ObservedObject private var fingerprint = InstallFingerprintStore.shared
    @ObservedObject private var history = SigningHistoryStore.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var accountChrome = AccountChromeController.shared

    @State private var refreshing = false
    @State private var copied = false

    private var signsToday: Int {
        let cal = Calendar.current
        return history.records.filter { cal.isDateInToday($0.date) }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(themeManager.accentColor)
                .frame(height: 2)

            header
            Divider().overlay(Color.white.opacity(0.12))
            deviceBlock
            Divider().overlay(Color.white.opacity(0.12))
            statsRow
            Divider().overlay(Color.white.opacity(0.12))
            actions
        }
        .frame(width: 280)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color(white: 0.10).opacity(0.94))
                )
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LOCAL ACCOUNT")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .kerning(1)
                        .foregroundStyle(.secondary)
                    Text(fingerprint.code)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(themeManager.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 8)
                if fingerprint.privilege != .standard {
                    Text(fingerprint.privilege.title.uppercased())
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundStyle(fingerprint.privilege.titleColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(fingerprint.privilege.titleColor.opacity(0.14))
                        .overlay(Capsule().stroke(fingerprint.privilege.titleColor.opacity(0.55), lineWidth: 1))
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                Button {
                    fingerprint.copyCode()
                    flashCopied()
                } label: {
                    Label(copied ? "unl_copied".localized : "unl_copy_code".localized, systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(themeManager.accentColor)

                Button {
                    Task {
                        refreshing = true
                        await fingerprint.refreshPrivilegeFromServer()
                        refreshing = false
                    }
                } label: {
                    if refreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(refreshing)
            }
        }
        .padding(14)
    }

    private var deviceBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("DEVICE", fingerprint.log.deviceModel)
            row("iOS", fingerprint.log.systemVersion)
            row("BUNDLE", fingerprint.log.bundleID)
        }
        .padding(14)
    }

    private var statsRow: some View {
        HStack {
            stat("\(signsToday)", "today")
            Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 30)
            stat("\(history.records.count)", "total")
        }
        .padding(12)
    }

    private var actions: some View {
        VStack(spacing: 0) {
            Button {
                accountChrome.panelShown = false
                accountChrome.presentInstallLog = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "list.bullet.rectangle")
                        .foregroundStyle(themeManager.accentColor)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("INSTALL LOG")
                            .font(.system(size: 13, weight: .heavy, design: .monospaced))
                            .foregroundStyle(.white)
                        Text("Full UnL fingerprint details")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.12))

            Button {
                accountChrome.panelShown = false
                TabRouter.shared.select(.settings)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape.fill")
                        .foregroundStyle(themeManager.accentColor)
                        .frame(width: 22)
                    Text("SETTINGS")
                        .font(.system(size: 13, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            }
            .buttonStyle(.plain)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundStyle(themeManager.accentColor)
            Text(title.uppercased())
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func flashCopied() {
        withAnimation { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation { copied = false }
        }
    }
}
