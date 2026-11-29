import SwiftUI

/// AirShare `dylibInjection` block.
struct SigningExtensionCard: SwiftUI.View {
    let injections: [SigningInjection]
    let accent: Color
    let colorScheme: ColorScheme
    let onAdd: () -> Void
    let onEditTargets: (SigningInjection) -> Void
    let onRemove: (UUID) -> Void
    let onToggleWeak: (UUID, Bool) -> Void

    var body: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 6) {
            AirShareSectionLabel(title: "DYLIB INJECTION")
            VStack(alignment: .leading, spacing: 10.5) {
                ForEach(injections) { injection in
                    row(for: injection)
                }

                Button(action: onAdd) {
                    VStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 19.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.35))
                        Text("Add library (.dylib, .framework)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Includes GitHub Actions-built dylibs")
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 19.5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [6]))
                    )
                }
                .buttonStyle(.plain)

                if !injections.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 8))
                        Text("sign_injection_weak_hint".localized)
                            .font(.system(size: 8.5))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(12)
            .background(Color(white: 0.08))
            .clipShape(RoundedRectangle(cornerRadius: 13.5))
        }
    }

    private func row(for injection: SigningInjection) -> some SwiftUI.View {
        HStack(spacing: 9) {
            Button {
                onRemove(injection.id)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 19.5))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(injection.name)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if injection.name == "InAppPurchase.dylib" {
                        Text("sign_injection_builtin".localized)
                            .font(.system(size: 6.5, weight: .bold))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.cyan.opacity(0.12)))
                    }
                }
                Button {
                    onEditTargets(injection)
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "scope")
                            .font(.system(size: 7, weight: .bold))
                        Text(targetSummary(injection))
                            .font(.system(size: 8, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 6, weight: .bold))
                    }
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            Toggle("weak", isOn: Binding(
                get: { injection.weak },
                set: { onToggleWeak(injection.id, $0) }
            ))
            .labelsHidden()
            .tint(accent)
        }
        .padding(9)
        .background(Color(white: 0.10))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func targetSummary(_ injection: SigningInjection) -> String {
        let extensionCount = injection.targets.filter { $0 != "." }.count
        let mainSelected = injection.targets.contains(".")
        if extensionCount == 0 {
            return mainSelected ? "sign_target_main".localized : "sign_target_none".localized
        }
        if mainSelected {
            return String(format: "sign_target_summary".localized, extensionCount)
        }
        return String(format: "sign_target_summary_extensions".localized, extensionCount)
    }
}
