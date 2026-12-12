//
//  IPAEntitlementExtractor.swift
//  SIPA / msign
//
//  Fetches entitlements for a completed signing job by calling the server's
//  /api/entitlements/:jobId endpoint. The server reads the signed IPA directly
//  from disk — no IPA re-download required. Response is ~50ms.
//
//  Falls back to on-device Mach-O entitlement scan for local IPA imports.
//

import Foundation
import ZIPFoundation

// MARK: - Snapshot

struct IPAEntitlementSnapshot: Equatable {
    var bundleID: String
    var displayName: String
    var version: String
    var shortVersion: String
    var minimumOSVersion: String
    var teamID: String
    var groupContainers: [String]
    var entitlements: [String: Any]

    static func == (lhs: IPAEntitlementSnapshot, rhs: IPAEntitlementSnapshot) -> Bool {
        lhs.bundleID == rhs.bundleID
            && lhs.displayName == rhs.displayName
            && lhs.version == rhs.version
            && lhs.shortVersion == rhs.shortVersion
            && lhs.minimumOSVersion == rhs.minimumOSVersion
            && lhs.teamID == rhs.teamID
            && lhs.groupContainers == rhs.groupContainers
    }
}

// MARK: - Public API

enum IPAEntitlementExtractor {

    /// Fetch entitlements from the server for a completed signing job.
    /// Calls GET /api/entitlements/:jobId — server reads signed IPA on its own disk.
    static func extract(
        jobId: String,
        bundleID: String,
        appName: String,
        version: String,
        baseURL: String? = nil
    ) async -> IPAEntitlementSnapshot? {

        let base = (baseURL ?? AirShareBrand.siteURL.absoluteString)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !jobId.isEmpty,
              let url = URL(string: "\(base)/api/entitlements/\(jobId)") else {
            print("[IPAEnt] ❌ Invalid jobId or baseURL")
            return nil
        }

        do {
            var req = URLRequest(url: url, timeoutInterval: 20)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("\(AirShareBrand.userAgentPrefix)/1.0", forHTTPHeaderField: "User-Agent")
            let code = await MainActor.run { InstallFingerprintStore.shared.code }
            if !code.isEmpty {
                AirShareBrand.applyLicenseHeaders(to: &req, code: code)
                AirShareBrand.applyDeviceIdHeaders(to: &req, code: code)
            }

            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                print("[IPAEnt] ❌ Server returned \(code)")
                return nil
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let success = json["success"] as? Bool, success else {
                let errMsg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? "unknown"
                print("[IPAEnt] ❌ Server error: \(errMsg)")
                return nil
            }

            let entitlements   = json["entitlements"] as? [String: Any] ?? [:]
            let minOS          = json["min_os"]     as? String ?? ""
            let resolvedName   = json["app_name"]   as? String ?? appName
            let resolvedBundle = json["bundle_id"]  as? String ?? bundleID

            print("[IPAEnt] ✅ \(entitlements.count) entitlement key(s) from server")

            return IPAEntitlementSnapshot(
                bundleID:          resolvedBundle,
                displayName:       resolvedName,
                version:           version,
                shortVersion:      version,
                minimumOSVersion:  minOS,
                teamID:            teamID(from: entitlements),
                groupContainers:   groupContainerLabels(from: entitlements),
                entitlements:      entitlements
            )
        } catch {
            print("[IPAEnt] ❌ Request failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Legacy fallback (local IPA imports / non-job flows)

    /// Download an IPA from a URL and extract entitlements on-device.
    /// Only used for local imports where no jobId is available.
    static func extractFromURL(
        ipaURL:   String,
        bundleID: String,
        appName:  String,
        version:  String
    ) async -> IPAEntitlementSnapshot? {

        guard let url = URL(string: ipaURL) else { return nil }

        let tmpIPA: URL
        do { tmpIPA = try await downloadToTemp(url: url) }
        catch { print("[IPAEnt] ❌ Download failed: \(error.localizedDescription)"); return nil }
        defer { try? FileManager.default.removeItem(at: tmpIPA) }

        return extractFromFile(
            fileURL: tmpIPA,
            bundleID: bundleID,
            appName: appName,
            version: version
        )
    }

    /// Extract entitlements from a local IPA on disk.
    static func extractFromFile(
        fileURL: URL,
        bundleID: String,
        appName: String,
        version: String
    ) -> IPAEntitlementSnapshot? {
        // Prefer the shared on-device inspector when available.
        if let inspected = IPABundleInspector.inspect(fileURL: fileURL),
           !inspected.entitlements.isEmpty {
            let plist = inspected.plist
            let resolvedVersion = version.isEmpty
                ? (plist["CFBundleShortVersionString"] as? String ?? version)
                : version
            let resolvedBundle = bundleID.isEmpty
                ? (plist["CFBundleIdentifier"] as? String ?? bundleID)
                : bundleID
            let resolvedName = appName.isEmpty
                ? (plist["CFBundleDisplayName"] as? String
                   ?? plist["CFBundleName"] as? String
                   ?? appName)
                : appName
            return IPAEntitlementSnapshot(
                bundleID: resolvedBundle,
                displayName: resolvedName,
                version: resolvedVersion,
                shortVersion: resolvedVersion,
                minimumOSVersion: plist["MinimumOSVersion"] as? String ?? "",
                teamID: teamID(from: inspected.entitlements),
                groupContainers: groupContainerLabels(from: inspected.entitlements),
                entitlements: inspected.entitlements
            )
        }

        guard let (binaryData, infoPlist) = extractBinaryAndInfo(from: fileURL) else {
            print("[IPAEnt] ❌ Could not extract binary from IPA")
            return nil
        }

        let entitlements    = parseMachOEntitlements(from: binaryData) ?? [:]
        let resolvedVersion = version.isEmpty
            ? (infoPlist["CFBundleShortVersionString"] as? String ?? version)
            : version

        return IPAEntitlementSnapshot(
            bundleID:          bundleID,
            displayName:       appName,
            version:           resolvedVersion,
            shortVersion:      resolvedVersion,
            minimumOSVersion:  infoPlist["MinimumOSVersion"] as? String ?? "",
            teamID:            teamID(from: entitlements),
            groupContainers:   groupContainerLabels(from: entitlements),
            entitlements:      entitlements
        )
    }
}

// MARK: - Metadata Helpers

private func teamID(from entitlements: [String: Any]) -> String {
    if let t = entitlements["com.apple.developer.team-identifier"] as? String, !t.isEmpty { return t }
    if let t = entitlements["team-identifier"] as? String, !t.isEmpty { return t }
    if let appID = entitlements["application-identifier"] as? String,
       let first = appID.split(separator: ".", maxSplits: 1).first { return String(first) }
    return ""
}

private func groupContainerLabels(from entitlements: [String: Any]) -> [String] {
    (entitlements["com.apple.security.application-groups"] as? [String]) ?? []
}

// MARK: - Download

private func downloadToTemp(url: URL) async throws -> URL {
    let (localURL, response) = try await URLSession.shared.download(from: url)
    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
        throw URLError(.badServerResponse)
    }
    let dest = FileManager.default.temporaryDirectory
        .appendingPathComponent("msign-ipa-\(UUID().uuidString).ipa")
    try FileManager.default.moveItem(at: localURL, to: dest)
    return dest
}

// MARK: - ZIP Extraction

private func extractBinaryAndInfo(from ipaURL: URL) -> (Data, [String: Any])? {
    guard let archive = Archive(url: ipaURL, accessMode: .read) else { return nil }

    var infoEntryPath: String?
    for entry in archive {
        let p = entry.path.lowercased()
        if p.hasPrefix("payload/") && p.hasSuffix(".app/info.plist") {
            infoEntryPath = entry.path; break
        }
    }
    guard let infoPath = infoEntryPath, let infoEntry = archive[infoPath] else { return nil }

    var infoData = Data()
    guard (try? archive.extract(infoEntry, consumer: { infoData.append($0) })) != nil else { return nil }
    guard let obj = try? PropertyListSerialization.propertyList(from: infoData, options: [], format: nil),
          let plist = obj as? [String: Any],
          let execName = plist["CFBundleExecutable"] as? String else { return nil }

    let appFolder = (infoPath as NSString).deletingLastPathComponent
    let execPath  = "\(appFolder)/\(execName)"
    let execEntry = archive[execPath] ?? archive.first { $0.path.lowercased() == execPath.lowercased() }
    guard let entry = execEntry else { return nil }

    var binaryData = Data()
    guard (try? archive.extract(entry, consumer: { binaryData.append($0) })) != nil else { return nil }
    return (binaryData, plist)
}

// MARK: - Mach-O Entitlement Parsing

private func parseMachOEntitlements(from data: Data) -> [String: Any]? {
    guard data.count > 8 else { return nil }
    let magic = data.withUnsafeBytes { $0.load(as: UInt32.self) }
    if magic == 0xCAFEBABE || magic == 0xBEBAFECA { return parseFat(data: data) }
    return scanForEntitlementsPlist(in: data)
}

private func parseFat(data: Data) -> [String: Any]? {
    guard data.count >= 8 else { return nil }
    let nArch = data.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self).bigEndian }
    var arm64Slice: Data?, firstSlice: Data?
    for i in 0..<Int(nArch) {
        let base = 8 + i * 20; guard base + 20 <= data.count else { continue }
        let cpuType = data.withUnsafeBytes { $0.load(fromByteOffset: base,      as: Int32.self).bigEndian }
        let offset  = data.withUnsafeBytes { $0.load(fromByteOffset: base + 8,  as: UInt32.self).bigEndian }
        let size    = data.withUnsafeBytes { $0.load(fromByteOffset: base + 12, as: UInt32.self).bigEndian }
        let start = Int(offset), end = start + Int(size); guard end <= data.count else { continue }
        let slice = data.subdata(in: start..<end)
        if firstSlice == nil { firstSlice = slice }
        if cpuType == 0x0100000C { arm64Slice = slice; break }
    }
    if let s = arm64Slice, let r = scanForEntitlementsPlist(in: s) { return r }
    if let s = firstSlice,  let r = scanForEntitlementsPlist(in: s) { return r }
    return nil
}

private func scanForEntitlementsPlist(in data: Data) -> [String: Any]? {
    let xmlTag = Data("<?xml".utf8), closeTag = Data("</plist>".utf8)
    var range = data.startIndex..<data.endIndex
    while let start = data.range(of: xmlTag, in: range) {
        if let end = data.range(of: closeTag, in: start.lowerBound..<data.endIndex) {
            let c = data[start.lowerBound..<end.upperBound]
            if let obj = try? PropertyListSerialization.propertyList(from: c, options: [], format: nil),
               let d = obj as? [String: Any], looksLikeEntitlements(d) { return d }
        }
        range = start.upperBound..<data.endIndex
    }
    let bpTag = Data("bplist00".utf8); range = data.startIndex..<data.endIndex
    while let start = data.range(of: bpTag, in: range) {
        for sz in [512, 1024, 2048, 4096, 8192, 16384, 32768] {
            let end = min(start.lowerBound + sz, data.endIndex)
            let c = data[start.lowerBound..<end]
            if let obj = try? PropertyListSerialization.propertyList(from: c, options: [], format: nil),
               let d = obj as? [String: Any], looksLikeEntitlements(d) { return d }
        }
        range = start.upperBound..<data.endIndex
    }
    return nil
}

private func looksLikeEntitlements(_ dict: [String: Any]) -> Bool {
    let known = ["com.apple.", "application-identifier", "keychain-access-groups",
                 "get-task-allow", "platform-application", "team-identifier"]
    return dict.keys.contains { k in known.contains { k.hasPrefix($0) } }
}
