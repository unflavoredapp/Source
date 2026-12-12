import Foundation

/// SAP-signed Store session export for a-Shell ``delvek-boot``.
///
/// Boot cannot run ``SAPSigner`` / WebKit Store proof. The app mints a fresh
/// ``passwordToken`` + ``kbsync`` under the real GUID, writes
/// ``store-session.json``, and the user saves it into a-Shell
/// ``Documents/Delvek/store-session.json`` (or FairPlayedWork).
enum BootStoreSessionExport {
    static let flowVersion = "delvek-boot-store-v1"
    static let fileName = "store-session.json"

    struct Payload: Codable, Sendable {
        var flowVersion: String
        var exportedAt: Double
        var email: String
        var passwordToken: String
        var dsPersonId: String
        var directoryServicesIdentifier: String
        var storeFront: String
        var cookies: [String]
        var pod: String
        var deviceGUID: String
        var kbsync: String?
        var countryCode: String
        var firstName: String
        var lastName: String
    }

    enum ExportError: LocalizedError {
        case noAccount
        case missingToken
        case missingDsid
        case missingGuid
        case encodeFailed

        var errorDescription: String? {
            switch self {
            case .noAccount: return "export_boot_session_no_account".localized
            case .missingToken: return "export_boot_session_missing_token".localized
            case .missingDsid: return "export_boot_session_missing_dsid".localized
            case .missingGuid: return "export_boot_session_missing_guid".localized
            case .encodeFailed: return "export_boot_session_encode_failed".localized
            }
        }
    }

    /// Refresh cookies/token when possible, mint kbsync, write a temp JSON file for sharing.
    @MainActor
    static func exportFile(for account: Account) async throws -> URL {
        var live = account
        AuthenticationManager.shared.hydrateCookies(for: live)
        if let fresh = try? await AppStore.this.ensureFreshStoreSession(force: false) {
            live = fresh
        }
        AuthenticationManager.shared.hydrateCookies(for: live)

        let token = live.passwordToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw ExportError.missingToken }
        let dsid = live.dsPersonId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dsid.isEmpty else { throw ExportError.missingDsid }

        var guid = live.deviceGUID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if guid.isEmpty || !MachineIdentityProvider.isValidGUID(guid) {
            guid = GUIDCache.shared.get()
        }
        guard MachineIdentityProvider.isValidGUID(guid) else { throw ExportError.missingGuid }

        let kbsync = try await SAPSigner.shared.kbsync(guid: guid, dsid: dsid, useCache: true)
        let cookies: [String] = {
            if !live.cookies.isEmpty { return live.cookies }
            return AuthCookieCache.shared.get(dsid: dsid)
        }()

        let payload = Payload(
            flowVersion: flowVersion,
            exportedAt: Date().timeIntervalSince1970,
            email: live.email,
            passwordToken: token,
            dsPersonId: dsid,
            directoryServicesIdentifier: live.directoryServicesIdentifier,
            storeFront: live.storeResponse.storeFront,
            cookies: cookies,
            pod: live.pod,
            deviceGUID: guid,
            kbsync: kbsync,
            countryCode: live.countryCode,
            firstName: live.firstName,
            lastName: live.lastName
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload) else { throw ExportError.encodeFailed }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("delvek-boot-export", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: url.path
        )
        return url
    }
}
