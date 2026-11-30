import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// AirShare-style “Provide certificate” import flow for Settings › Signing.
struct SettingsProvideCertificateView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = SigningStore.shared
    @AppStorage("signingDeviceUDID") private var deviceUDID = ""

    @State private var p12: SigningCertImportBundle.File?
    @State private var profile: SigningCertImportBundle.File?
    @State private var passwordFromFile = false
    @State private var certName = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var notes: [String] = []
    @State private var errorText: String?
    @State private var importing = false
    @State private var whyOpen = false
    @State private var showHow = false

    private var accent: Color { themeManager.accentColor }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }
    private var hairline: Color { Color.primary.opacity(0.08) }
    private var canImport: Bool { p12 != nil && profile != nil }
    private var hasFiles: Bool { p12 != nil || profile != nil || passwordFromFile }

    private var trimmedUDID: String {
        deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("settings_signing_provide_title".localized)
                        .font(.system(size: 22, weight: .bold))
                    Button { showHow = true } label: {
                        Text("settings_signing_how_cert".localized)
                            .font(.system(size: 12))
                            .foregroundStyle(Color(red: 0.29, green: 0.64, blue: 1))
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
                .padding(.top, 6)

                if hasFiles {
                    filesCard
                } else {
                    chooseCard
                    typeCard(
                        "settings_signing_type_distribution".localized,
                        "settings_signing_type_distribution_detail".localized
                    )
                    typeCard(
                        "settings_signing_type_development".localized,
                        "settings_signing_type_development_detail".localized
                    )
                }

                whyCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(themeManager.backgroundColor.ignoresSafeArea())
        .navigationTitle("settings_signing_add_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .alert("settings_signing_how_cert".localized, isPresented: $showHow) {
            Button("ok".localized, role: .cancel) {}
        } message: {
            Text("settings_signing_how_cert_body".localized)
        }
    }

    // MARK: - Before choosing

    private var chooseCard: some View {
        Button(action: pick) {
            VStack(spacing: 6) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 32))
                    .foregroundStyle(accent)
                Text("settings_signing_add_everything".localized)
                    .font(.system(size: 16, weight: .bold))
                Text("settings_signing_add_everything_detail".localized)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 6) {
                    kind("key.fill", ".p12")
                    kind("doc.badge.gearshape", ".mobileprovision")
                    kind("doc.zipper", ".zip")
                    kind("doc.text", ".txt")
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 12)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(14)
        .background(panelBackground)
    }

    private func typeCard(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                SigningCertificateBadge(size: 54)
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                Spacer(minLength: 6)
                Button(action: pick) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .heavy))
                        Text("settings_signing_add".localized)
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(Color(white: 0.95))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(panelBackground)
    }

    private func kind(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(accent)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(.primary.opacity(0.85))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.07))
        .clipShape(Capsule())
    }

    // MARK: - After choosing

    private var filesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                foundRow("key.fill", p12?.name, "settings_signing_file_certificate".localized, missing: "settings_signing_missing_p12".localized)
                foundRow("doc.badge.gearshape", profile?.name, profileSubtitle, missing: "settings_signing_missing_profile".localized)
                if passwordFromFile {
                    foundRow("doc.text", "settings_signing_password_file".localized, "settings_signing_password_found".localized, missing: "")
                }
                Button(action: pick) {
                    Text(canImport ? "settings_signing_choose_different".localized : "settings_signing_choose_more".localized)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(hairline, lineWidth: 1.5)
            )

            ForEach(notes, id: \.self) { note in
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            labeled("settings_signing_name".localized) {
                TextField("settings_signing_name_placeholder".localized, text: $certName)
                    .autocorrectionDisabled()
            }
            labeled("sign_p12_password".localized) {
                HStack {
                    Group {
                        if showPassword {
                            TextField(
                                passwordFromFile
                                    ? "settings_signing_password_from_file".localized
                                    : "sign_p12_password_placeholder".localized,
                                text: $password
                            )
                        } else {
                            SecureField(
                                passwordFromFile
                                    ? "settings_signing_password_from_file".localized
                                    : "sign_p12_password_placeholder".localized,
                                text: $password
                            )
                        }
                    }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Button { doImport() } label: {
                HStack(spacing: 8) {
                    if importing {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "checkmark.seal.fill")
                    }
                    Text("settings_signing_import_activate".localized)
                        .fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(canImport ? accent : Color.primary.opacity(0.18))
                .foregroundStyle(canImport ? Color.black : Color.secondary)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canImport || importing)
        }
        .padding(14)
        .background(panelBackground)
    }

    private func foundRow(_ icon: String, _ name: String?, _ subtitle: String, missing: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: name == nil ? "circle.dashed" : icon)
                .font(.system(size: 20))
                .foregroundStyle(name == nil ? Color.secondary : accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(name ?? missing)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(name == nil ? Color.secondary : Color.primary)
                    .lineLimit(1)
                if name != nil {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if name != nil {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.green)
            }
        }
    }

    private var profileSubtitle: String {
        guard let profile else { return "" }
        do {
            let meta = try SigningParser.profile(data: profile.data)
            let devices = meta.provisionedDevices
            if devices.isEmpty || meta.provisionsAllDevices || meta.isEnterprise {
                return "settings_signing_profile_enterprise".localized
            }
            if trimmedUDID.isEmpty {
                return String(format: "settings_signing_profile_devices".localized, devices.count)
            }
            if devices.contains(where: { $0.caseInsensitiveCompare(trimmedUDID) == .orderedSame }) {
                return "settings_signing_profile_includes".localized
            }
            return "settings_signing_profile_excludes".localized
        } catch {
            return "settings_signing_file_profile".localized
        }
    }

    // MARK: - Why

    private var whyCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { whyOpen.toggle() }
            } label: {
                HStack {
                    Text("settings_signing_why_title".localized)
                        .font(.system(size: 15, weight: .bold))
                    Spacer()
                    Image(systemName: whyOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if whyOpen {
                Text("settings_signing_why_body".localized)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary.opacity(0.8))
                    .padding(.top, 10)
            }
        }
        .padding(14)
        .background(panelBackground)
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(panel)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(hairline, lineWidth: 1)
            )
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
                .font(.system(size: 14))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
        }
    }

    // MARK: - Logic

    private func pick() {
        let p12Type = UTType(filenameExtension: "p12") ?? .data
        let profileType = UTType(filenameExtension: "mobileprovision") ?? .data
        let zipType = UTType(filenameExtension: "zip") ?? .zip
        DocumentPickerPresenter.pickFiles(types: [p12Type, profileType, zipType, .plainText, .data], multiple: true) { urls in
            guard !urls.isEmpty else { return }
            ingest(urls)
        }
    }

    private func ingest(_ urls: [URL]) {
        let bundle = SigningCertImportBundle.read(urls)
        notes = bundle.problems
        errorText = nil
        if let file = bundle.p12 {
            p12 = file
            if certName.isEmpty {
                certName = (file.name as NSString).deletingPathExtension
            }
        }
        if let file = bundle.profile {
            profile = file
            if certName.isEmpty,
               let name = try? SigningParser.profile(data: file.data).name,
               !name.isEmpty {
                certName = name
            }
        }
        if let pw = bundle.password {
            password = pw
            passwordFromFile = true
        }
    }

    private func doImport() {
        guard let p12, let profile else { return }
        importing = true
        errorText = nil
        do {
            _ = try store.importCertificate(
                data: p12.data,
                originalFileName: p12.name,
                password: password,
                displayName: certName
            )
            _ = try store.importProfile(data: profile.data, originalFileName: profile.name)
            SoundEffects.play(.rise)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            importing = false
            dismiss()
        } catch {
            errorText = error.localizedDescription
            importing = false
        }
    }
}
