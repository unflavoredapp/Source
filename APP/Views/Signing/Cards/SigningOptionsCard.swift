import SwiftUI

/// Build options for the Signed tab / AirShare sheet — grouped into
/// **UNlicense** and **AirShare** collapsible dropdowns.
struct SigningOptionsCard: SwiftUI.View {
    @Binding var bundleID: String
    @Binding var displayName: String
    @Binding var version: String
    @Binding var removeProvision: Bool
    @Binding var removeWatchApp: Bool
    @Binding var removeUncoveredExtensions: Bool
    @Binding var useTargetProfiles: Bool
    @Binding var autoInstallAfterSign: Bool
    @Binding var isolateKeychain: Bool
    @Binding var dropUnsignableEntitlements: Bool
    @Binding var removeICloudEntitlements: Bool
    @Binding var keepGetTaskAllow: Bool
    @Binding var increasedMemoryLimit: Bool
    @Binding var airShare: SigningAirShareOptions

    let targets: [SigningTarget]
    let hasProfile: Bool
    let extensionIDOverrideActive: Bool
    let hasExtensionTargets: Bool
    let autoMatchedTargetCount: Int
    let extensionChoicesCount: Int
    let entitlementsMode: SigningEntitlementsMode
    let validationIssues: [SigningIssue]
    let deviceUDID: String
    let accent: Color
    let colorScheme: ColorScheme
    let effectiveExtensionID: (SigningTarget) -> String
    let onFillCertificateID: () -> Void
    let onShowExtensionCredentials: () -> Void
    let onShowDeviceSheet: () -> Void
    let onShowEntitlements: () -> Void

    @State private var expanded: Set<String> = ["unlicense", "identity"]

    var body: some SwiftUI.View {
        SigningSectionCard(title: "sign_options_section".localized, icon: "slider.horizontal.3", accent: accent) {
            VStack(spacing: 10) {
                identityFields

                optionGroup(
                    id: "unlicense",
                    icon: "checkmark.seal.fill",
                    title: "UNlicense",
                    badge: unlicenseActiveCount > 0 ? "\(unlicenseActiveCount) on" : nil
                ) {
                    optionToggle("sign_remove_provision".localized, "sign_remove_provision_hint".localized, isOn: $removeProvision)
                    optionToggle("sign_remove_watch".localized, "sign_remove_watch_hint".localized, isOn: $removeWatchApp)
                    optionToggle("sign_remove_uncovered_extensions".localized, "sign_remove_uncovered_extensions_hint".localized, isOn: $removeUncoveredExtensions)
                        .disabled(!hasProfile)
                    optionToggle(
                        "sign_use_target_profiles".localized,
                        String(format: "sign_use_target_profiles_hint".localized, autoMatchedTargetCount),
                        isOn: $useTargetProfiles
                    )
                    .disabled(!hasProfile || !hasExtensionTargets)
                    optionToggle("sign_auto_install".localized, "sign_auto_install_hint".localized, isOn: $autoInstallAfterSign)

                    extensionCredentialsRow
                    deviceRow
                    entitlementsModeRow

                    optionToggle("sign_ent_isolate_keychain".localized, "sign_ent_isolate_keychain_hint".localized, isOn: $isolateKeychain, compact: true)
                    optionToggle("sign_ent_drop_unsignable".localized, "sign_ent_drop_unsignable_hint".localized, isOn: $dropUnsignableEntitlements, compact: true)
                    optionToggle("sign_ent_remove_icloud".localized, "sign_ent_remove_icloud_hint".localized, isOn: $removeICloudEntitlements, compact: true)
                    optionToggle("sign_ent_keep_get_task_allow".localized, "sign_ent_keep_get_task_allow_hint".localized, isOn: $keepGetTaskAllow, compact: true)
                    optionToggle("sign_ent_increased_memory".localized, "sign_ent_increased_memory_hint".localized, isOn: $increasedMemoryLimit, compact: true)
                }

                optionGroup(
                    id: "airshare-general",
                    icon: "airplane",
                    title: "AirShare · General",
                    badge: airShare.generalActiveCount > 0 ? "\(airShare.generalActiveCount) on" : nil
                ) {
                    optionToggle("Randomize Bundle ID", "Append a short suffix so each sign is unique", isOn: $airShare.randomizeBundleID, compact: true)
                    optionToggle("Disable ATS", "NSAllowsArbitraryLoads — allows cleartext HTTP", isOn: $airShare.disableATS, compact: true)
                    optionToggle("Remove Watch apps", "Strip embedded watchOS bundles", isOn: $removeWatchApp, compact: true)
                }

                optionGroup(
                    id: "airshare-strip",
                    icon: "scissors",
                    title: "AirShare · Strip Content",
                    badge: airShare.stripActiveCount > 0 ? "\(airShare.stripActiveCount)" : nil
                ) {
                    optionToggle("Strip PlugIns", "Remove app extensions (widgets, share sheets)", isOn: $removeUncoveredExtensions, compact: true)
                        .disabled(!hasProfile)
                    optionToggle("Strip SC_Info", "Remove App Store DRM metadata folders", isOn: $airShare.stripSCInfo, compact: true)
                    optionToggle("Strip privacy declarations", "Delete PrivacyInfo.xcprivacy files", isOn: $airShare.stripPrivacyManifests, compact: true)
                    optionToggle("Strip Bitcode", "Remove __LLVM / bitcode leftovers", isOn: $airShare.stripBitcode, compact: true)
                    optionToggle("Strip debug symbols", "Drop .dSYM bundles from the IPA", isOn: $airShare.stripDebugSymbols, compact: true)
                }

                optionGroup(
                    id: "airshare-scrub",
                    icon: "key.fill",
                    title: "AirShare · Entitlement Scrubbers",
                    badge: airShare.scrubActiveCount > 0 ? "\(airShare.scrubActiveCount)" : nil
                ) {
                    optionToggle("Disable Push Notifications", "Strip aps-environment", isOn: $airShare.disablePush, compact: true)
                    optionToggle("Disable App Groups", "Strip application-groups", isOn: $airShare.disableAppGroups, compact: true)
                    optionToggle("Disable iCloud", "Strip iCloud / ubiquity entitlements", isOn: $removeICloudEntitlements, compact: true)
                    optionToggle("Disable Siri", "Strip com.apple.developer.siri", isOn: $airShare.disableSiri, compact: true)
                    optionToggle("Disable Background Modes", "Clear UIBackgroundModes in Info.plist", isOn: $airShare.disableBackgroundModes, compact: true)
                }

                optionGroup(
                    id: "airshare-plist",
                    icon: "doc.text.fill",
                    title: "AirShare · Info.plist Tweaks",
                    badge: airShare.plistActiveCount > 0 ? "\(airShare.plistActiveCount)" : nil
                ) {
                    optionToggle("Force min iOS 12.0", "Override MinimumOSVersion", isOn: $airShare.forceMinIOS12, compact: true)
                    optionToggle("Hide URL schemes", "Strip CFBundleURLTypes", isOn: $airShare.removeURLSchemes, compact: true)
                    optionToggle("Disable file sharing", "UIFileSharingEnabled = false", isOn: $airShare.disableFileSharing, compact: true)
                    optionToggle("Force portrait", "Lock interface orientations to portrait", isOn: $airShare.forcePortrait, compact: true)
                    optionToggle("Skip iPad", "UIDeviceFamily = iPhone only", isOn: $airShare.skipIPad, compact: true)
                }

                if !validationIssues.isEmpty {
                    validationBlock
                }
            }
        }
    }

    // MARK: - Identity

    private var identityFields: some SwiftUI.View {
        VStack(spacing: 10) {
            SigningLabeledField(title: "sign_bundle_id".localized, text: $bundleID, mono: true, colorScheme: colorScheme)
            SigningLabeledField(title: "sign_certificate_id".localized, text: $bundleID, mono: true, colorScheme: colorScheme)

            HStack(spacing: 6) {
                Text("sign_certificate_id_hint".localized)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(action: onFillCertificateID) {
                    Text("sign_fill_from_profile".localized)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(!hasProfile)
                .opacity(hasProfile ? 1 : 0.45)
            }

            if extensionIDOverrideActive {
                extensionIDOverride
            }

            SigningLabeledField(title: "sign_display_name".localized, text: $displayName, mono: false, colorScheme: colorScheme)
            SigningLabeledField(title: "sign_version".localized, text: $version, mono: true, colorScheme: colorScheme)
        }
    }

    // MARK: - Rows

    private var extensionCredentialsRow: some SwiftUI.View {
        Button(action: onShowExtensionCredentials) {
            HStack(spacing: 10) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text("sign_extension_credentials".localized)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Text("sign_extension_credentials_hint".localized)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if extensionChoicesCount > 0 {
                    Text("\(extensionChoicesCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.12)))
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasExtensionTargets)
    }

    private var deviceRow: some SwiftUI.View {
        Button(action: onShowDeviceSheet) {
            HStack(spacing: 9) {
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("sign_device_title".localized)
                        .font(.system(size: 12, weight: .medium))
                    Text(deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "sign_device_not_set".localized
                         : deviceUDID)
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private var entitlementsModeRow: some SwiftUI.View {
        Button(action: onShowEntitlements) {
            HStack(spacing: 9) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("sign_ent_mode".localized)
                        .font(.system(size: 12, weight: .medium))
                    Text(entitlementsMode.title + " · " + entitlementsMode.hint)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private var extensionIDOverride: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 5) {
            Text("sign_extension_follow_hint".localized)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("sign_extension_ids".localized)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)

            ForEach(targets.filter { target in
                target.kind != .main
                    && !(removeWatchApp && target.kind == .watchApp)
            }.prefix(4)) { target in
                HStack(spacing: 6) {
                    Image(systemName: target.kind.icon)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(target.kind.title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(effectiveExtensionID(target))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03))
        )
    }

    private var validationBlock: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(validationIssues) { issue in
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: issue.isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(issue.isError ? .red : .orange)
                        .padding(.top, 1)
                    Text(issue.text)
                        .font(.system(size: 10))
                        .foregroundStyle(issue.isError ? .red : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.red.opacity(0.05))
        )
    }

    // MARK: - Group chrome

    private var unlicenseActiveCount: Int {
        [
            removeProvision, removeWatchApp, removeUncoveredExtensions, useTargetProfiles,
            autoInstallAfterSign, isolateKeychain, dropUnsignableEntitlements,
            removeICloudEntitlements, keepGetTaskAllow, increasedMemoryLimit
        ].filter(\.self).count
    }

    @ViewBuilder
    private func optionGroup<Content: View>(
        id: String,
        icon: String,
        title: String,
        badge: String?,
        @ViewBuilder content: () -> Content
    ) -> some SwiftUI.View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
                }
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded.contains(id) ? 180 : 0))
                }
                .padding(10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded.contains(id) {
                VStack(spacing: 8) {
                    content()
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03))
        )
    }

    private func optionToggle(_ title: String, _ hint: String? = nil, isOn: Binding<Bool>, compact: Bool = false) -> some SwiftUI.View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
                if let hint {
                    Text(hint)
                        .font(.system(size: compact ? 8.5 : 9))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(accent)
    }
}
