import SwiftUI

/// AirShare `buildOptions`: BUILD OPTIONS with General / Strip / Scrubbers / Plist + UNlicense.
struct SigningOptionsCard: SwiftUI.View {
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
    let onShowExtensionCredentials: () -> Void
    let onShowDeviceSheet: () -> Void
    let onShowEntitlements: () -> Void

    @State private var expanded: Set<String> = ["general"]

    var body: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 6) {
            AirShareSectionLabel(title: "BUILD OPTIONS")

            group("general", "slider.horizontal.3", "General", badge: generalBadge) {
                optionToggle("Randomize Bundle ID", "Append a short suffix so each sign is unique", isOn: $airShare.randomizeBundleID)
                optionToggle("Disable ATS", "NSAllowsArbitraryLoads — allows cleartext HTTP", isOn: $airShare.disableATS)
                optionToggle("Remove Watch apps", "Strip embedded watchOS bundles", isOn: $removeWatchApp)
                optionToggle("Remove embedded provision", "Strip existing embedded.mobileprovision", isOn: $removeProvision)
                optionToggle("Auto-install after sign", "Prompt install when signing finishes", isOn: $autoInstallAfterSign)
                optionToggle("Use per-extension profiles", String(format: "sign_use_target_profiles_hint".localized, autoMatchedTargetCount), isOn: $useTargetProfiles)
                    .disabled(!hasProfile || !hasExtensionTargets)

                extensionCredentialsRow
                deviceRow
                entitlementsModeRow
            }

            group("strip", "scissors", "Strip Content", badge: stripBadge) {
                optionToggle("Strip PlugIns", "Remove app extensions (widgets, share sheets)", isOn: $removeUncoveredExtensions)
                    .disabled(!hasProfile)
                optionToggle("Strip SC_Info", "Remove App Store DRM metadata folders", isOn: $airShare.stripSCInfo)
                optionToggle("Strip privacy declarations", "Delete PrivacyInfo.xcprivacy files", isOn: $airShare.stripPrivacyManifests)
                optionToggle("Strip Bitcode", "Remove __LLVM / bitcode leftovers", isOn: $airShare.stripBitcode)
                optionToggle("Strip debug symbols", "Drop .dSYM bundles from the IPA", isOn: $airShare.stripDebugSymbols)
            }

            group("scrub", "key.fill", "Entitlement Scrubbers", badge: scrubBadge) {
                optionToggle("Disable Push Notifications", "Strip aps-environment", isOn: $airShare.disablePush)
                optionToggle("Disable App Groups", "Strip application-groups", isOn: $airShare.disableAppGroups)
                optionToggle("Disable iCloud", "Strip iCloud / ubiquity entitlements", isOn: $removeICloudEntitlements)
                optionToggle("Disable Siri", "Strip com.apple.developer.siri", isOn: $airShare.disableSiri)
                optionToggle("Disable Background Modes", "Clear UIBackgroundModes in Info.plist", isOn: $airShare.disableBackgroundModes)
                optionToggle("Isolate keychain", "sign_ent_isolate_keychain_hint".localized, isOn: $isolateKeychain)
                optionToggle("Drop unsignable entitlements", "sign_ent_drop_unsignable_hint".localized, isOn: $dropUnsignableEntitlements)
                optionToggle("Keep get-task-allow", "sign_ent_keep_get_task_allow_hint".localized, isOn: $keepGetTaskAllow)
                optionToggle("Increased memory limit", "sign_ent_increased_memory_hint".localized, isOn: $increasedMemoryLimit)
            }

            group("plist", "doc.text.fill", "Info.plist Tweaks", badge: plistBadge) {
                optionToggle("Force min iOS 12.0", "Override MinimumOSVersion", isOn: $airShare.forceMinIOS12)
                optionToggle("Hide URL schemes", "Strip CFBundleURLTypes", isOn: $airShare.removeURLSchemes)
                optionToggle("Disable file sharing", "UIFileSharingEnabled = false", isOn: $airShare.disableFileSharing)
                optionToggle("Force portrait", "Lock interface orientations to portrait", isOn: $airShare.forcePortrait)
                optionToggle("Skip iPad", "UIDeviceFamily = iPhone only", isOn: $airShare.skipIPad)
            }

            if extensionIDOverrideActive {
                extensionIDOverride
            }

            // Soft provisioning / profile warnings stay hidden on the sheet;
            // only blocking errors remain visible.
            if validationIssues.contains(where: \.isError) {
                validationBlock
            }
        }
    }

    // MARK: - Counts

    private var generalBadge: String? {
        let n = [
            airShare.randomizeBundleID, airShare.disableATS, removeWatchApp,
            removeProvision, autoInstallAfterSign, useTargetProfiles
        ].filter(\.self).count
        return n > 0 ? "\(n) active" : nil
    }

    private var stripBadge: String? {
        let n = airShare.stripActiveCount + (removeUncoveredExtensions ? 1 : 0)
        return n > 0 ? "\(n)" : nil
    }

    private var scrubBadge: String? {
        let n = airShare.scrubActiveCount
            + [removeICloudEntitlements, isolateKeychain, dropUnsignableEntitlements, keepGetTaskAllow, increasedMemoryLimit].filter(\.self).count
        return n > 0 ? "\(n)" : nil
    }

    private var plistBadge: String? {
        airShare.plistActiveCount > 0 ? "\(airShare.plistActiveCount)" : nil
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
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                    Text("sign_extension_credentials_hint".localized)
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if extensionChoicesCount > 0 {
                    Text("\(extensionChoicesCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accent)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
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
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                    Text(deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "sign_device_not_set".localized
                         : deviceUDID)
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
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
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                    Text(entitlementsMode.title + " · " + entitlementsMode.hint)
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private var extensionIDOverride: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 5) {
            Text("sign_extension_follow_hint".localized)
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)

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
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer(minLength: 4)
                    Text(effectiveExtensionID(target))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var validationBlock: some SwiftUI.View {
        let blocking = validationIssues.filter(\.isError)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(blocking) { issue in
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.red)
                        .padding(.top, 1)
                    Text(issue.text)
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(9)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }

    // MARK: - Group chrome (from AirShare SigningSheet.group)

    @ViewBuilder
    private func group<Content: View>(
        _ key: String,
        _ icon: String,
        _ title: String,
        badge: String?,
        @ViewBuilder content: () -> Content
    ) -> some SwiftUI.View {
        VStack(spacing: 0) {
            Button {
                withAnimation {
                    if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
                }
            } label: {
                HStack(spacing: 10.5) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: icon)
                            .foregroundStyle(accent.opacity(0.85))
                    }
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    if let badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(badge.contains("active") ? accent.opacity(0.85) : Color.white.opacity(0.45))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                        .rotationEffect(.degrees(expanded.contains(key) ? 180 : 0))
                }
                .padding(10.5)
            }
            .buttonStyle(.plain)

            if expanded.contains(key) {
                VStack(spacing: 0) { content() }
                    .padding(.bottom, 4.5)
            }
        }
        .background(FlatChrome.elevated)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func optionToggle(_ label: String, _ note: String? = nil, isOn: Binding<Bool>) -> some SwiftUI.View {
        HStack {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
