import SwiftUI

/// AirShare `signingMethodCard`: Saved / Enterprise / Apple ID chips + active cert body.
struct SigningIdentityCard: SwiftUI.View {
    let certificate: SigningCertificate?
    let profile: SigningProfile?
    let certificates: [SigningCertificate]
    let profiles: [SigningProfile]
    let accent: Color
    let colorScheme: ColorScheme
    let isCheckingRevocation: Bool
    let onAdd: () -> Void
    let onShowDetail: () -> Void
    let onShowEntitlements: () -> Void
    let onCheckRevocation: () -> Void
    let onSelectCertificate: (SigningCertificate) -> Void
    let onSelectProfile: (UUID) -> Void
    let onImportCertificate: () -> Void
    let onImportProfile: () -> Void
    let onDeleteCertificate: () -> Void
    let onDeleteProfile: () -> Void

    @State private var method = "saved"

    var body: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 10) {
            AirShareSectionLabel(title: "SIGNING METHOD")
            methodPicker
            savedBody
        }
    }

    private var methodPicker: some SwiftUI.View {
        HStack(spacing: 8) {
            methodChip("Saved", tag: "saved", icon: "checkmark.seal.fill")
            methodChip("Enterprise", tag: "enterprise", icon: "building.2.fill")
            methodChip("Apple ID", tag: "appleid", icon: "person.crop.circle.fill")
        }
        .padding(.horizontal, 4)
    }

    private func methodChip(_ title: String, tag: String, icon: String) -> some SwiftUI.View {
        let on = method == tag
        return Button {
            method = tag
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(on ? Color.black : Color.white.opacity(0.75))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(on ? accent.opacity(0.85) : Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var methodHeadline: String {
        switch method {
        case "enterprise": return "USING ENTERPRISE CERTIFICATE"
        case "appleid": return "USING FREE APPLE ID"
        default: return "USING YOUR SAVED CERTIFICATE"
        }
    }

    @ViewBuilder private var savedBody: some SwiftUI.View {
        if certificate != nil || profile != nil {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: method == "appleid" ? "person.crop.circle.fill" : "checkmark.seal.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(accent.opacity(0.85))
                        .frame(width: 46, height: 46)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(methodHeadline)
                            .font(.system(size: 8.5, weight: .heavy))
                            .kerning(1.1)
                            .foregroundStyle(accent.opacity(0.85))
                        Text(certificateName)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        pairingBadge
                    }
                    Spacer(minLength: 0)
                    Menu {
                        menuContent
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                    }
                }
                .padding(.horizontal, 6)

                if let expiresAt = certificateExpiry {
                    HStack(spacing: 8) {
                        Image(systemName: expiresAt < Date() ? "exclamationmark.triangle.fill" : "clock.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(expiresAt < Date() ? .orange : accent)
                        Text(expiresAt < Date()
                             ? "Expired \(dateText(expiresAt))"
                             : "Expires \(dateText(expiresAt))")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                        Spacer()
                        if let profile {
                            Text(profile.isEnterprise ? "Enterprise" : "\(profile.deviceCount) devices")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    .padding(.horizontal, 6)
                }

                HStack(spacing: 10) {
                    Button(action: onShowDetail) {
                        Label("Detail", systemImage: "info.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)

                    Button(action: onShowEntitlements) {
                        Label("Entitlements", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)

                    Spacer()

                    Button(action: onAdd) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
        } else {
            Button(action: onAdd) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                    Text("No certificate — import one to start signing.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Text("Import")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .padding(12)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var certificateName: String {
        if let certificate {
            if certificate.teamID.isEmpty, let profileCertificate = profile?.certificates?.first {
                return profileCertificate.commonName
            }
            return certificate.commonName
        }
        return profile?.displayName ?? "—"
    }

    private var certificateExpiry: Date? {
        certificate?.expiresAt ?? profile?.certificates?.first?.notAfter
    }

    private var subtitle: String {
        let team = certificate?.teamID.isEmpty == false ? certificate!.teamID : (profile?.teamID ?? "—")
        let appID = profile?.bundleIDPattern ?? "—"
        return "\(team)  ·  \(appID)"
    }

    private enum Pairing {
        case waiting
        case paired(String)
        case mismatch(String)
    }

    private var pairing: Pairing {
        guard let certificate, let profile else { return .waiting }
        let certTeam = certificate.teamID
        if certTeam.isEmpty || profile.teamID.isEmpty || certTeam == profile.teamID {
            return .paired(profile.teamID.isEmpty ? "—" : profile.teamID)
        }
        return .mismatch("\(certTeam) / \(profile.teamID)")
    }

    private var pairingBadge: some SwiftUI.View {
        let color: Color
        let icon: String
        let text: String
        switch pairing {
        case .waiting:
            color = .orange
            icon = "link.badge.plus"
            text = "sign_identity_waiting".localized
        case .paired(let team):
            color = .green
            icon = "checkmark.circle.fill"
            text = String(format: "sign_identity_paired".localized, team)
        case .mismatch(let teams):
            color = .red
            icon = "exclamationmark.triangle.fill"
            text = String(format: "sign_identity_mismatch".localized, teams)
        }

        return HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
            Text(text)
                .font(.system(size: 9, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.10)))
    }

    @SwiftUI.ViewBuilder
    private var menuContent: some SwiftUI.View {
        Section("sign_select_certificate".localized) {
            ForEach(certificates) { item in
                Button {
                    onSelectCertificate(item)
                } label: {
                    Label(item.displayName, systemImage: item.id == certificate?.id ? "checkmark" : "key")
                }
            }
        }
        Section("sign_select_profile".localized) {
            ForEach(profiles) { item in
                Button {
                    onSelectProfile(item.id)
                } label: {
                    Label(item.displayName, systemImage: item.id == profile?.id ? "checkmark" : "doc")
                }
            }
        }
        Divider()
        Button(action: onShowDetail) {
            Label("sign_cert_detail_title".localized, systemImage: "info.circle")
        }
        Button(action: onShowEntitlements) {
            Label("sign_entitlements_title".localized, systemImage: "checkmark.shield")
        }
        Button(action: onCheckRevocation) {
            Label("sign_ocsp_check".localized, systemImage: "checkmark.seal")
        }
        .disabled(isCheckingRevocation)
        Divider()
        Button(action: onImportCertificate) {
            Label("sign_import_cert".localized, systemImage: "plus")
        }
        Button(action: onImportProfile) {
            Label("sign_import_profile".localized, systemImage: "plus")
        }
        if certificate != nil {
            Divider()
            Button(role: .destructive, action: onDeleteCertificate) {
                Label("sign_delete_cert".localized, systemImage: "trash")
            }
        }
        if profile != nil {
            Button(role: .destructive, action: onDeleteProfile) {
                Label("sign_delete_profile".localized, systemImage: "trash")
            }
        }
    }

    private func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
}
