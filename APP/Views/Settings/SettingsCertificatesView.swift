import SwiftUI
import UIKit

/// Settings › Signing — AirShare-style device card, certificate cards, and Provide certificate flow.
struct SettingsCertificatesView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var store = SigningStore.shared
    @AppStorage("signingDeviceUDID") private var deviceUDID = ""

    @State private var udidDraft = ""
    @State private var showUDIDEdit = false
    @State private var showHelp = false
    @State private var showInfo = false
    @State private var copied = false
    @State private var removeTarget: SigningCertificate?
    @State private var collapsed: Set<UUID> = []
    @State private var errorText: String?
    @State private var banner: String?

    private var accent: Color { themeManager.accentColor }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }
    private var hairline: Color { Color.primary.opacity(0.08) }

    private var trimmedUDID: String {
        deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                deviceCard
                helpButton
                sectionHeader

                if store.certificates.isEmpty {
                    Text("settings_signing_empty_airshare".localized)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)

                    NavigationLink {
                        SettingsProvideCertificateView()
                            .environmentObject(themeManager)
                    } label: {
                        optionRow(
                            title: "settings_signing_add_certificate".localized,
                            detail: "settings_signing_add_certificate_detail".localized
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    ForEach(store.certificates) { certCard($0) }

                    NavigationLink {
                        SettingsProvideCertificateView()
                            .environmentObject(themeManager)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(accent)
                            Text("settings_signing_add_another".localized)
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(panel)
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(hairline, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if let errorText {
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("settings_section_signing".localized)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Expand the active certificate by default; collapse the rest.
            if let active = store.selectedCertificateID {
                collapsed = Set(store.certificates.map(\.id).filter { $0 != active })
            }
        }
        .alert("sign_device_title".localized, isPresented: $showUDIDEdit) {
            TextField("sign_device_udid_placeholder".localized, text: $udidDraft)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
            Button("save".localized) {
                deviceUDID = udidDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            Button("cancel".localized, role: .cancel) {}
        } message: {
            Text("settings_signing_udid_edit_hint".localized)
        }
        .alert("settings_signing_about_title".localized, isPresented: $showInfo) {
            Button("ok".localized, role: .cancel) {}
        } message: {
            Text("settings_signing_about_body".localized)
        }
        .alert("settings_signing_help_title".localized, isPresented: $showHelp) {
            Button("ok".localized, role: .cancel) {}
        } message: {
            Text("settings_signing_help_body".localized)
        }
        .confirmationDialog(
            "settings_signing_remove_title".localized,
            isPresented: Binding(
                get: { removeTarget != nil },
                set: { if !$0 { removeTarget = nil } }
            ),
            titleVisibility: .visible,
            presenting: removeTarget
        ) { cert in
            Button(
                String(format: "settings_signing_remove_named".localized, cert.displayName),
                role: .destructive
            ) {
                store.deleteCertificate(cert)
            }
            Button("cancel".localized, role: .cancel) {}
        } message: { _ in
            Text("settings_signing_remove_body".localized)
        }
        .overlay(alignment: .bottom) {
            if let banner {
                Text(banner)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(accent))
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                            withAnimation { self.banner = nil }
                        }
                    }
            }
        }
    }

    // MARK: - Device

    private func maskedUDID(_ value: String) -> String {
        value.count > 20
            ? String(value.prefix(10)) + "••••••••" + String(value.suffix(8))
            : value
    }

    private var certChip: (text: String, icon: String, color: Color) {
        if let cert = store.selectedCertificate {
            if let expires = cert.expiresAt, expires < Date() {
                return ("settings_signing_chip".localized, "exclamationmark.triangle.fill", .orange)
            }
            return ("settings_signing_chip".localized, "checkmark.circle.fill", .green)
        }
        return ("settings_signing_chip".localized, "xmark.circle.fill", .secondary)
    }

    private func chip(_ text: String, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Text(text)
                .font(.system(size: 12, weight: .semibold))
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.08))
        .clipShape(Capsule())
    }

    private var deviceCard: some View {
        panelView {
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    PhoneIcon(height: 78, accent: accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(UIDevice.current.name)
                            .font(.system(size: 18, weight: .bold))
                        Text("UDID:")
                            .font(.system(size: 13, weight: .semibold))
                        if trimmedUDID.isEmpty {
                            Text("settings_signing_udid_not_set".localized)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.orange)
                        } else {
                            Text(maskedUDID(trimmedUDID))
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        let chipInfo = certChip
                        chip(chipInfo.text, chipInfo.icon, chipInfo.color)
                            .padding(.top, 4)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    wideButton(
                        trimmedUDID.isEmpty
                            ? "settings_signing_set_udid".localized
                            : (copied ? "settings_signing_copied".localized : "settings_signing_copy_udid".localized),
                        icon: trimmedUDID.isEmpty
                            ? "pencil"
                            : (copied ? "checkmark" : "doc.on.doc")
                    ) {
                        if trimmedUDID.isEmpty {
                            udidDraft = ""
                            showUDIDEdit = true
                        } else {
                            UIPasteboard.general.string = trimmedUDID
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                        }
                    }
                    if !trimmedUDID.isEmpty {
                        Button {
                            udidDraft = trimmedUDID
                            showUDIDEdit = true
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 46, height: 44)
                                .background(Color.primary.opacity(0.07))
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("settings_signing_edit_udid".localized)
                    }
                }
            }
        }
    }

    private var helpButton: some View {
        Button { showHelp = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.circle")
                Text("settings_signing_help_title".localized)
                    .font(.system(size: 15, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(panel)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var sectionHeader: some View {
        HStack {
            Text("sign_cert_section".localized)
                .font(.system(size: 22, weight: .bold))
            Spacer()
            Button { showInfo = true } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(Color(red: 0.29, green: 0.64, blue: 1))
            }
            .accessibilityLabel("settings_signing_about_title".localized)
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }

    private func optionRow(title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            SigningCertificateBadge(size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(panel)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(hairline, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
    }

    // MARK: - Certificate cards

    private func matchingProfile(for cert: SigningCertificate) -> SigningProfile? {
        let candidates = store.profiles.filter { profile in
            if !cert.teamID.isEmpty, !profile.teamID.isEmpty, cert.teamID != profile.teamID {
                return false
            }
            if let fingerprint = cert.fingerprint?.replacingOccurrences(of: ":", with: "").uppercased(),
               !fingerprint.isEmpty,
               let embedded = profile.certificates,
               !embedded.isEmpty {
                let prints = embedded.compactMap {
                    $0.fingerprint?.replacingOccurrences(of: ":", with: "").uppercased()
                }
                if !prints.isEmpty, !prints.contains(fingerprint) {
                    return false
                }
            }
            return true
        }
        return candidates.sorted {
            ($0.expiresAt ?? .distantFuture) > ($1.expiresAt ?? .distantFuture)
        }.first
    }

    private func certCard(_ cert: SigningCertificate) -> some View {
        let active = store.selectedCertificateID == cert.id
        let open = !collapsed.contains(cert.id)
        let profile = matchingProfile(for: cert)
        let teamLabel = profile?.teamName.isEmpty == false
            ? profile!.teamName
            : (cert.teamID.isEmpty ? cert.commonName : cert.teamID)
        let expires = cert.expiresAt ?? profile?.expiresAt

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if open {
                        collapsed.insert(cert.id)
                    } else {
                        collapsed.remove(cert.id)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    SigningCertificateBadge(size: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cert.displayName)
                            .font(.system(size: 17, weight: .bold))
                            .lineLimit(1)
                        Text(teamLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let expires {
                            let expired = expires < Date()
                            let days = Calendar.current.dateComponents([.day], from: Date(), to: expires).day
                            Text(
                                (expired ? "settings_signing_expired_prefix".localized : "settings_signing_expires_prefix".localized)
                                    + expires.formatted(date: .abbreviated, time: .omitted)
                                    + (!expired && days != nil ? " · \(days!) " + "settings_signing_days".localized : "")
                            )
                            .font(.system(size: 12))
                            .foregroundStyle(expired ? .orange : .secondary)
                        }
                    }
                    Spacer(minLength: 6)
                    if active {
                        Text("settings_signing_active".localized)
                            .font(.system(size: 9, weight: .heavy, design: .monospaced))
                            .kerning(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(accent.opacity(0.2))
                            .foregroundStyle(accent)
                            .clipShape(Capsule())
                    }
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                perk("square.stack.3d.up.fill", "settings_signing_perk_native".localized, .primary)
                perk("signature", "settings_signing_perk_signer".localized, .primary)
                deviceLine(profile)

                HStack(spacing: 10) {
                    if !active {
                        cardAction("settings_signing_use".localized, icon: "checkmark.circle", color: accent) {
                            store.selectCertificate(cert.id)
                            if let profile {
                                store.selectProfile(profile.id)
                            }
                            banner = "settings_signing_activated".localized
                            SoundEffects.play(.rise)
                        }
                    } else {
                        cardAction("settings_signing_export".localized, icon: "square.and.arrow.up", color: .primary) {
                            export(cert, profile: profile)
                        }
                    }
                    cardAction(
                        "settings_signing_remove".localized,
                        icon: "minus.circle",
                        color: Color(red: 1, green: 0.35, blue: 0.3)
                    ) {
                        removeTarget = cert
                    }
                }
                .padding(.top, 16)
            }
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: [active ? accent.opacity(0.16) : panel, panel],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(active ? accent.opacity(0.45) : hairline, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func perk(_ icon: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(color)
                .frame(width: 24)
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(color)
            Spacer(minLength: 0)
        }
        .padding(.top, 14)
    }

    private func deviceLine(_ profile: SigningProfile?) -> some View {
        let status = deviceStatus(profile)
        return perk(status.icon, status.text, status.color)
    }

    private func deviceStatus(_ profile: SigningProfile?) -> (icon: String, text: String, color: Color) {
        guard let profile else {
            return ("doc", "settings_signing_no_profile".localized, .secondary)
        }
        let devices = profile.provisionedDevices ?? []
        if profile.provisionsAllDevices == true || profile.isEnterprise || devices.isEmpty {
            return ("building.2", "settings_signing_enterprise_devices".localized, .secondary)
        }
        if trimmedUDID.isEmpty {
            return (
                "questionmark.circle",
                String(format: "settings_signing_devices_set_udid".localized, devices.count),
                .secondary
            )
        }
        if devices.contains(where: { $0.caseInsensitiveCompare(trimmedUDID) == .orderedSame }) {
            return (
                "checkmark.seal.fill",
                String(format: "settings_signing_device_in".localized, devices.count),
                .green
            )
        }
        return (
            "xmark.octagon.fill",
            String(format: "settings_signing_device_out".localized, devices.count),
            .orange
        )
    }

    private func export(_ cert: SigningCertificate, profile: SigningProfile?) {
        do {
            let url = try SigningCertificateExporter.zipURL(for: cert, profile: profile)
            UIActivityViewController.share(url)
        } catch {
            errorText = String(format: "settings_signing_export_failed".localized, error.localizedDescription)
        }
    }

    // MARK: - Pieces

    private func panelView<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(panel)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func wideButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.primary.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func cardAction(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                Text(title)
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(Color.primary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
