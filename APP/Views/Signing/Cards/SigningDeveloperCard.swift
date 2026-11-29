import SwiftUI

/// AirShare DEVELOPER section — Capstone CFG and binary tools for the selected IPA.
struct SigningDeveloperCard: View {
    let macho: MachOReport?
    let injectReady: Bool
    let accent: Color
    let onPatchFunctions: () -> Void
    let onDependencies: () -> Void
    let onBinaryAnalysis: () -> Void
    let onProtectionAnalysis: () -> Void
    let onCFGViewer: () -> Void
    let onInjectData: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AirShareSectionLabel(title: "DEVELOPER")
            VStack(spacing: 0) {
                row("Patch Functions", "scissors", "View", action: onPatchFunctions)
                divider
                row(
                    "Mach-O Dependencies",
                    "point.3.connected.trianglepath.dotted",
                    macho.map { "\($0.arm64?.dylibs.count ?? 0)" } ?? "—",
                    action: onDependencies
                )
                divider
                row("Real Binary Analysis", "waveform.path.ecg", "Open", action: onBinaryAnalysis)
                divider
                row("Protection Analysis", "shield.lefthalf.filled", "Scan", action: onProtectionAnalysis)
                divider
                row("CFG Viewer", "point.3.connected.trianglepath.dotted", "Capstone", action: onCFGViewer)
                divider
                row("Inject Data", "lock.doc.fill", injectReady ? "Ready" : "Hide", action: onInjectData)
            }
            .background(Color(white: 0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var divider: some View {
        Divider().overlay(Theme.stroke).padding(.leading, 39)
    }

    private func row(_ title: String, _ icon: String, _ trailing: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(trailing)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.subtle)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(Theme.subtle)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
