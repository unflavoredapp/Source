//
//  IPABundleInspector.swift
//  SIPA / msign
//
//  Fully on-device IPA inspection. Replaces the old /api/scan-ipa and
//  /api/dylibs server calls — unzips the IPA locally, reads Info.plist,
//  enumerates Frameworks/, parses the main Mach-O for injected dylib load
//  commands, and extracts entitlements. No network, no backend.
//
//  Named IPABundleInspector (not IPAInspector) so it stays distinct from
//  decrypt/FairPlay IPA inspection helpers.
//

import Foundation
import ZIPFoundation

enum IPABundleInspector {

    struct Result {
        var dylibs:       [String]      = []   // injected / standalone LC_LOAD_DYLIB
        var frameworks:   [String]      = []   // entries inside Frameworks/
        var plist:        [String: Any] = [:]  // the app's Info.plist
        var entitlements: [String: Any] = [:]  // embedded entitlements / profile
    }

    // MARK: - Entry points

    /// Inspect an IPA already on disk.
    static func inspect(fileURL: URL) -> Result? {
        guard let archive = Archive(url: fileURL, accessMode: .read) else { return nil }
        var out = Result()

        guard let (appFolder, info) = appBundle(in: archive) else { return nil }
        out.plist = info
        out.frameworks = frameworkNames(in: archive, appFolder: appFolder)

        if let exec = info["CFBundleExecutable"] as? String,
           let binary = extractEntry(archive, path: "\(appFolder)/\(exec)") {
            out.dylibs = injectedDylibs(from: binary)
            if let ents = entitlements(fromMachO: binary) { out.entitlements = ents }
        }

        if out.entitlements.isEmpty,
           let prov = extractEntry(archive, path: "\(appFolder)/embedded.mobileprovision"),
           let ents = entitlements(fromProvision: prov) {
            out.entitlements = ents
        }
        return out
    }

    /// Inspect from a local path or (downloading first) a remote URL.
    static func inspect(ipaURL: URL?, localPath: String?) async -> Result? {
        if let p = localPath, !p.isEmpty {
            return inspect(fileURL: URL(fileURLWithPath: p))
        }
        guard let url = ipaURL else { return nil }
        if url.isFileURL { return inspect(fileURL: url) }
        guard let tmp = try? await download(url) else { return nil }
        defer { try? FileManager.default.removeItem(at: tmp) }
        return inspect(fileURL: tmp)
    }

    // MARK: - Archive helpers

    private static func appBundle(in archive: Archive) -> (String, [String: Any])? {
        for entry in archive {
            let lower = entry.path.lowercased()
            guard lower.hasPrefix("payload/"), lower.hasSuffix(".app/info.plist") else { continue }
            var data = Data()
            guard (try? archive.extract(entry, consumer: { data.append($0) })) != nil,
                  let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  let plist = obj as? [String: Any] else { return nil }
            let appFolder = (entry.path as NSString).deletingLastPathComponent
            return (appFolder, plist)
        }
        return nil
    }

    private static func frameworkNames(in archive: Archive, appFolder: String) -> [String] {
        let prefix = "\(appFolder)/Frameworks/"
        let lprefix = prefix.lowercased()
        var names = Set<String>()
        for entry in archive {
            let p = entry.path
            guard p.lowercased().hasPrefix(lprefix) else { continue }
            let rest = String(p.dropFirst(prefix.count))
            guard let top = rest.split(separator: "/").first.map(String.init), !top.isEmpty else { continue }
            if top.hasSuffix(".framework") || top.hasSuffix(".dylib") { names.insert(top) }
        }
        return names.sorted()
    }

    private static func extractEntry(_ archive: Archive, path: String) -> Data? {
        let entry = archive[path] ?? archive.first { $0.path.lowercased() == path.lowercased() }
        guard let e = entry else { return nil }
        var data = Data()
        guard (try? archive.extract(e, consumer: { data.append($0) })) != nil else { return nil }
        return data
    }

    private static func download(_ url: URL) async throws -> URL {
        let (tmp, _) = try await URLSession.shared.download(from: url)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("ipa")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    // MARK: - Mach-O: injected dylib load commands

    /// LC_LOAD_DYLIB-family entries, filtered to standalone/injected dylibs
    /// (drops system libraries and @rpath framework references) — so a clean
    /// app reports 0, and a tweaked app shows the dylibs that were injected.
    private static func injectedDylibs(from data: Data) -> [String] {
        allLoadDylibs(from: data).filter { path in
            let l = path.lowercased()
            guard l.hasSuffix(".dylib") else { return false }                 // standalone dylibs only
            if l.hasPrefix("/usr/lib/") || l.hasPrefix("/system/") { return false } // system libs
            return true
        }
    }

    private static func allLoadDylibs(from data: Data) -> [String] {
        guard data.count > 8 else { return [] }
        let magic = data.withUnsafeBytes { $0.load(as: UInt32.self) }
        if magic == 0xCAFEBABE || magic == 0xBEBAFECA {
            return arm64Slice(data).map(thinDylibs) ?? []
        }
        return thinDylibs(data)
    }

    private static func arm64Slice(_ data: Data) -> Data? {
        guard data.count >= 8 else { return nil }
        let nArch = data.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self).bigEndian }
        var first: Data?
        for i in 0..<Int(nArch) {
            let base = 8 + i * 20; guard base + 20 <= data.count else { continue }
            let cpu = data.withUnsafeBytes { $0.load(fromByteOffset: base,      as: Int32.self).bigEndian }
            let off = Int(data.withUnsafeBytes { $0.load(fromByteOffset: base + 8,  as: UInt32.self).bigEndian })
            let sz  = Int(data.withUnsafeBytes { $0.load(fromByteOffset: base + 12, as: UInt32.self).bigEndian })
            guard off >= 0, sz >= 0, off + sz <= data.count else { continue }
            let slice = data.subdata(in: off..<off + sz)
            if first == nil { first = slice }
            if cpu == 0x0100000C { return slice }   // CPU_TYPE_ARM64
        }
        return first
    }

    private static func thinDylibs(_ data: Data) -> [String] {
        guard data.count > 32 else { return [] }
        let magic = data.withUnsafeBytes { $0.load(as: UInt32.self) }
        let is64 = (magic == 0xFEEDFACF || magic == 0xCFFAEDFE)
        guard is64 || magic == 0xFEEDFACE || magic == 0xCEFAEDFE else { return [] }
        let swap = (magic == 0xCFFAEDFE || magic == 0xCEFAEDFE)
        func u32(_ off: Int) -> UInt32 {
            let v = data.withUnsafeBytes { $0.load(fromByteOffset: off, as: UInt32.self) }
            return swap ? v.byteSwapped : v
        }
        let ncmds = Int(u32(16))
        var off = is64 ? 32 : 28
        var result: [String] = []
        let dylibCmds: Set<UInt32> = [
            0x0000000C,             // LC_LOAD_DYLIB
            0x80000018,             // LC_LOAD_WEAK_DYLIB
            0x8000001F,             // LC_REEXPORT_DYLIB
            0x80000023              // LC_LOAD_UPWARD_DYLIB
        ]
        for _ in 0..<ncmds {
            guard off + 8 <= data.count else { break }
            let cmd = u32(off)
            let size = Int(u32(off + 4))
            guard size >= 8, off + size <= data.count else { break }
            if dylibCmds.contains(cmd) {
                let nameOff = Int(u32(off + 8))
                let s = off + nameOff, e = off + size
                if nameOff < size, s < e, e <= data.count {
                    let raw = data.subdata(in: s..<e)
                    let bytes = Array(raw.prefix { $0 != 0 })
                    if let str = String(bytes: bytes, encoding: .utf8), !str.isEmpty { result.append(str) }
                }
            }
            off += size
        }
        return result
    }

    // MARK: - Entitlements

    private static func entitlements(fromMachO data: Data) -> [String: Any]? {
        let magic = data.withUnsafeBytes { $0.count >= 4 ? $0.load(as: UInt32.self) : 0 }
        if magic == 0xCAFEBABE || magic == 0xBEBAFECA {
            if let slice = arm64Slice(data), let r = scanEntitlements(in: slice) { return r }
            return nil
        }
        return scanEntitlements(in: data)
    }

    private static func entitlements(fromProvision data: Data) -> [String: Any]? {
        // .mobileprovision is a CMS blob wrapping an XML plist with an
        // "Entitlements" dict.
        let xml = Data("<?xml".utf8), close = Data("</plist>".utf8)
        guard let s = data.range(of: xml),
              let e = data.range(of: close, in: s.lowerBound..<data.endIndex),
              let obj = try? PropertyListSerialization.propertyList(from: data[s.lowerBound..<e.upperBound], options: [], format: nil),
              let dict = obj as? [String: Any] else { return nil }
        return (dict["Entitlements"] as? [String: Any]) ?? dict
    }

    private static func scanEntitlements(in data: Data) -> [String: Any]? {
        let xml = Data("<?xml".utf8), close = Data("</plist>".utf8)
        var range = data.startIndex..<data.endIndex
        while let s = data.range(of: xml, in: range) {
            if let e = data.range(of: close, in: s.lowerBound..<data.endIndex) {
                if let obj = try? PropertyListSerialization.propertyList(from: data[s.lowerBound..<e.upperBound], options: [], format: nil),
                   let d = obj as? [String: Any], looksLikeEntitlements(d) { return d }
            }
            range = s.upperBound..<data.endIndex
        }
        return nil
    }

    private static func looksLikeEntitlements(_ dict: [String: Any]) -> Bool {
        let known = ["com.apple.", "application-identifier", "keychain-access-groups",
                     "get-task-allow", "platform-application", "team-identifier"]
        return dict.keys.contains { k in known.contains { k.hasPrefix($0) } }
    }
}
