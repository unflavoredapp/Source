import Foundation
import SwiftUI
import UIKit
import ZIPFoundation

/// Sorts picked files into a certificate, a profile and an optional password.
/// Accepts loose files picked together, or one .zip that contains them.
struct SigningCertImportBundle {
    struct File {
        var name: String
        var data: Data
    }

    var p12: File?
    var profile: File?
    var password: String?
    var problems: [String] = []

    private static let maxEntryBytes: Int64 = 8 * 1024 * 1024

    static func read(_ urls: [URL]) -> SigningCertImportBundle {
        var p12s: [File] = []
        var profiles: [File] = []
        var passwords: [String] = []
        var problems: [String] = []

        func take(_ name: String, _ data: Data) {
            switch (name as NSString).pathExtension.lowercased() {
            case "p12", "pfx":
                p12s.append(File(name: name, data: data))
            case "mobileprovision":
                profiles.append(File(name: name, data: data))
            case "txt":
                if let text = passwordText(from: data) { passwords.append(text) }
            default:
                break
            }
        }

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            if url.pathExtension.lowercased() == "zip" {
                do {
                    let archive = try Archive(url: url, accessMode: .read)
                    for entry in archive where entry.type == .file {
                        let name = (entry.path as NSString).lastPathComponent
                        guard !name.hasPrefix("."), !entry.path.hasPrefix("__MACOSX") else { continue }
                        guard Int64(entry.uncompressedSize) <= maxEntryBytes else { continue }
                        var data = Data()
                        guard (try? archive.extract(entry, consumer: { data.append($0) })) != nil else { continue }
                        take(name, data)
                    }
                } catch {
                    problems.append(String(format: "settings_signing_zip_open_failed".localized, url.lastPathComponent))
                }
            } else if let data = try? Data(contentsOf: url) {
                take(url.lastPathComponent, data)
            }
        }

        var bundle = SigningCertImportBundle()
        if p12s.count > 1 {
            problems.append(String(format: "settings_signing_multi_p12".localized, p12s.count))
        } else {
            bundle.p12 = p12s.first
        }
        if profiles.count > 1 {
            problems.append(String(format: "settings_signing_multi_profile".localized, profiles.count))
        } else {
            bundle.profile = profiles.first
        }
        if passwords.count > 1 {
            problems.append("settings_signing_multi_password".localized)
        } else {
            bundle.password = passwords.first
        }
        if p12s.isEmpty && profiles.isEmpty && problems.isEmpty {
            problems.append("settings_signing_no_files".localized)
        }
        bundle.problems = problems
        return bundle
    }

    static func passwordText(from data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        guard var line = text.split(whereSeparator: \.isNewline).first.map(String.init) else { return nil }
        let lower = line.lowercased()
        for label in ["password:", "password ="] where lower.hasPrefix(label) {
            line = String(line.dropFirst(label.count))
            break
        }
        line = line.trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }
}

enum SigningCertificateExporter {
    @MainActor
    static func zipURL(for certificate: SigningCertificate, profile: SigningProfile?) throws -> URL {
        let store = SigningStore.shared
        let cleaned = String(certificate.displayName.map { $0.isLetter || $0.isNumber ? $0 : "_" })
        let safe = cleaned.isEmpty ? "Certificate" : cleaned
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cert-export-\(certificate.id.uuidString)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zipURL = dir.appendingPathComponent("\(safe).zip")

        var files: [(String, Data)] = [
            ("\(safe).p12", try Data(contentsOf: store.certificateURL(for: certificate))),
        ]
        if let profile {
            files.append(("\(safe).mobileprovision", try Data(contentsOf: store.profileURL(for: profile))))
        }
        if let password = store.password(for: certificate), !password.isEmpty {
            files.append(("password.txt", Data(password.utf8)))
        }

        let archive = try Archive(url: zipURL, accessMode: .create)
        for (path, data) in files {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position) ..< Int(position) + size)
            }
        }
        return zipURL
    }
}

/// Certificate artwork badge (asset if present, drawn seal otherwise).
struct SigningCertificateBadge: View {
    var size: CGFloat = 60

    var body: some View {
        Group {
            if UIImage(named: "CertSeal") != nil {
                Image("CertSeal").resizable().scaledToFit()
            } else {
                drawn
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var drawn: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.38, green: 0.64, blue: 0.98),
                            Color(red: 0.15, green: 0.37, blue: 0.86),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.17, style: .continuous)
                .fill(LinearGradient(colors: [.white, Color(white: 0.91)], startPoint: .top, endPoint: .bottom))
                .padding(size * 0.08)
            VStack(spacing: size * 0.04) {
                Text("Certificate")
                    .font(.custom("SnellRoundhand", size: size * 0.24))
                    .foregroundStyle(Color(white: 0.22))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Image(systemName: "rosette")
                    .font(.system(size: size * 0.3, weight: .semibold))
                    .foregroundStyle(Color(red: 0.98, green: 0.76, blue: 0.16))
            }
            .padding(size * 0.16)
        }
    }
}
