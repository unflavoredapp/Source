import CryptoKit
import Foundation

/// Canonical DELvEK brand + build integrity material.
enum AirShareBrand {
    static let displayName = "DELvEK"
    /// Display domain (brand casing). Use `siteURL` for network calls.
    static let domain = "DELvEK.bot"
    static let siteURL = URL(string: "https://delvek.bot")!
    /// Same origin as the product site (legacy `delvek.net` still accepted in repo locks).
    static let delvekURL = URL(string: "https://delvek.bot")!
    static let delvekDomain = "DELvEK.bot"
    /// AS License / update / admin API origin (still served from airshare.lol infra).
    static let apiBaseURL = URL(string: "https://airshare.lol")!
    static var licenseURL: URL { apiBaseURL.appendingPathComponent("license") }
    static var updatesURL: URL { apiBaseURL.appendingPathComponent("updates") }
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
    static let poweredLine = "Powered by DELvEK.bot"
    static let bundleID = "bot.delvek.app"
    static let userAgentPrefix = "DELvEK"
    /// Product name for the install license / DEVICE PASS.
    static let licenseName = "DB License"
    /// Public code prefix — `DB-XXXXXX-XX` e.g. `DB-3BXVVV-TY` (legacy `MS-…` / `AS-…` / `UnL-…` still accepted).
    static let licenseCodePrefix = "DB"
    /// Exact public code shape length including dashes (`DB-3BXVVV-TY` → 12).
    static let licenseCodeLength = 12
    /// Settings console label — plain role name, no brand prefix.
    static let adminName = "Admin"
    /// Device install id label shown in Settings support footer.
    static let deviceIdLabel = "DBID"

    /// Seal key material — rotating this invalidates new DEVICE PASS seals.
    static let sealMaterial = Data("delvek.bot/DELvEK-seal/v1".utf8)

    /// Brand mark embedded into integrity hashes so stripped/rebranded builds diverge.
    static let tamperMark = "DELvEK.bot|ᴍƦᴢᴇꜰΛ|v1"

    /// Attach DB (+ legacy MS / AS / UnL) license code headers on API requests.
    static func applyLicenseHeaders(to request: inout URLRequest, code: String) {
        request.setValue(code, forHTTPHeaderField: "X-DB-Code")
        request.setValue(code, forHTTPHeaderField: "X-MS-Code") // legacy alias
        request.setValue(code, forHTTPHeaderField: "X-AS-Code") // legacy alias
        request.setValue(code, forHTTPHeaderField: "X-UnL-Code") // legacy alias for older installs
    }

    /// Attach DBID (+ legacy MDID) device-identity headers.
    static func applyDeviceIdHeaders(to request: inout URLRequest, code: String) {
        request.setValue(code, forHTTPHeaderField: "X-DBID")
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
