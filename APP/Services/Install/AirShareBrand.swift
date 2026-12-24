import CryptoKit
import Foundation

/// Canonical FairDump brand + build integrity material.
enum AirShareBrand {
    static let displayName = "FairDump"
    /// Display domain (brand casing). Use `siteURL` for network calls.
    static let domain = "FairDump.com"
    static let siteURL = URL(string: "https://fairdump.com")!
    /// Partner / repo catalog (shared public repo JSON).
    static let delvekURL = URL(string: "https://delvek.net")!
    static let delvekDomain = "DELvEK.net"
    /// License / update / website-decrypt worker API (FairDump-hosted).
    static let apiBaseURL = URL(string: "https://fairdump.com")!
    static var licenseURL: URL { apiBaseURL.appendingPathComponent("license") }
    static var updatesURL: URL { apiBaseURL.appendingPathComponent("updates") }
    /// Mac-ADI anisette-v3 gateway (failover across public Mac backends).
    static var anisetteURL: URL { apiBaseURL.appendingPathComponent("anisette") }
    /// Opaque Store bag / buyProduct proxy (phone signs; VPS egress).
    /// Alias `/v1/store/bag` is also mounted on the API.
    static var storeProxyURL: URL { apiBaseURL.appendingPathComponent("v1/store/proxy") }
    static var storeBagURL: URL { apiBaseURL.appendingPathComponent("v1/store/bag") }
    /// AirGuide on-device help pack (`GET /guide`).
    static var guideURL: URL { apiBaseURL.appendingPathComponent("guide") }
    /// Pushable in-app popups / What's New feed (`GET /popups`).
    static var popupsURL: URL { apiBaseURL.appendingPathComponent("popups") }
    /// In-app mail inbox (`GET /v1/mail`).
    static var mailURL: URL { apiBaseURL.appendingPathComponent("v1/mail") }
    static var adminPanelURL: URL { apiBaseURL.appendingPathComponent("panel/") }
    /// Stylized maker credit used in watermarks / footers.
    static let maker = "ᴍƦᴢᴇꜰΛ"
    static let creditLine = "Made by ᴍƦᴢᴇꜰΛ"
    static let poweredLine = "Powered by FairDump.com"
    static let bundleID = "com.fairdump.app"
    static let userAgentPrefix = "FairDump"
    /// Product name for the install license / DEVICE PASS.
    static let licenseName = "FairiD"
    /// Public code prefix — `Fd-XXXXXX-XX` (legacy `IL-…` / `DB-…` / `MS-…` / `AS-…` / `UnL-…` still accepted).
    static let licenseCodePrefix = "Fd"
    /// Exact public code shape length including dashes (`Fd-EGXLBK-00` → 12).
    static let licenseCodeLength = 12
    static let adminName = "FairDump Admin"
    /// Device install id label shown in Settings support footer.
    static let deviceIdLabel = "Fd"

    /// Seal key material — rotating this invalidates new DEVICE PASS seals.
    static let sealMaterial = Data("fairdump.com/FairDump-seal/v1".utf8)

    /// Brand mark embedded into integrity hashes so stripped/rebranded builds diverge.
    static let tamperMark = "FairDump.com|ᴍƦᴢᴇꜰΛ|v1"

    /// Attach DB (+ legacy MS / AS / UnL) license code headers on API requests.
    static func applyLicenseHeaders(to request: inout URLRequest, code: String) {
        request.setValue(code, forHTTPHeaderField: "X-DB-Code")
        request.setValue(code, forHTTPHeaderField: "X-MS-Code") // legacy alias
        request.setValue(code, forHTTPHeaderField: "X-AS-Code") // legacy alias
        request.setValue(code, forHTTPHeaderField: "X-UnL-Code") // legacy alias for older installs
        request.setValue(code, forHTTPHeaderField: "X-Lore-Code")
        request.setValue(code, forHTTPHeaderField: "X-IL-Code")
        request.setValue(code, forHTTPHeaderField: "X-Fd-Code")
    }

    /// Attach FairiD (+ legacy loreID / DBID / MDID) device-identity headers.
    static func applyDeviceIdHeaders(to request: inout URLRequest, code: String) {
        request.setValue(code, forHTTPHeaderField: "X-FairiD")
        request.setValue(code, forHTTPHeaderField: "X-loreID")
        request.setValue(code, forHTTPHeaderField: "X-DBID") // legacy alias
        request.setValue(code, forHTTPHeaderField: "X-MDID") // legacy alias
    }
}

/// Hashes the installed binary + brand mark so the license API can spot tampered builds.
enum BuildIntegrity {
    /// Stable hex SHA-256 for this install of the main executable + brand mark.
    static var hash: String {
        var hasher = SHA256()
        hasher.update(data: Data(AirShareBrand.tamperMark.utf8))
        hasher.update(data: Data("|".utf8))
        hasher.update(data: Data((Bundle.main.bundleIdentifier ?? AirShareBrand.bundleID).utf8))
        hasher.update(data: Data("|".utf8))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        hasher.update(data: Data("\(version)+\(build)".utf8))
        hasher.update(data: Data("|".utf8))

        if let url = Bundle.main.executableURL,
           let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            // Stream the main Mach-O — any binary patch changes the digest.
            while true {
                let chunk = handle.readData(ofLength: 256 * 1024)
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
            }
        } else if let path = Bundle.main.executablePath,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe]) {
            hasher.update(data: data)
        } else {
            hasher.update(data: Data("missing-executable".utf8))
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static var shortHash: String {
        String(hash.prefix(16))
    }
}
