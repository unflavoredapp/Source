import SwiftUI

/// Saved certificate identity row (method chips / expiry actions live in the menu).
struct SigningIdentityCard: SwiftUI.View {
    let certificate: SigningCertificate?
    let profile: SigningProfile?
    let certificates: [SigningCertificate]
    let profiles: [SigningProfile]
    let accent: Color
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

    var body: some SwiftUI.View {
        savedBody
    }

    @ViewBuilder private var savedBody: some SwiftUI.View {
        if certificate != nil || profile != nil {
            HStack(alignment: .top, spacing: 12) {
                Image("CertificateIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("USING YOUR SAVED CERTIFICATE")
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
            .padding(.vertical, 8)
            .background(Color.clear)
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
                .background(Color.clear)
            }
            .buttonStyle(.plain)
        }
    }

    private var certificateName: String {
        if let certificate {
            // Prefer the name the user set in Settings › Certificates.
            let named = certificate.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !named.isEmpty { return named }
            if certificate.teamID.isEmpty, let profileCertificate = profile?.certificates?.first {
                return profileCertificate.commonName
            }
            return certificate.commonName
        }
        return profile?.displayName ?? "—"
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

}
