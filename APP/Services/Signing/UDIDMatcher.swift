//
//  UDIDMatcher.swift
//  SIPA / msign
//
//  Smart certificate matcher that:
//  1. Scans all .mobileprovision files in the bundled `certs` folder
//  2. Checks which ones include the device UDID
//  3. Automatically matches and imports the certificate into SigningStore
//

import Foundation
import Security

struct UDIDMatcher {

    /// Result of scanning for matching certificates
    struct MatchResult {
        let p12Path: String
        let mobileprovisionPath: String
        let passwordPath: String?
        let profileName: String?
        let teamName: String?
        let teamID: String?
        let expiration: Date?
        let folderName: String
    }

    /// Scan all mobileprovision files in certs folder and find matches for the given UDID
    static func findMatchingCertificates(for udid: String) -> [MatchResult] {
        guard let bundlePath = Bundle.main.resourcePath else {
            print("❌ [UDIDMatcher] Cannot access bundle path")
            return []
        }

        let certsPath = (bundlePath as NSString).appendingPathComponent("certs")

        guard FileManager.default.fileExists(atPath: certsPath) else {
            print("❌ [UDIDMatcher] Certs folder not found at: \(certsPath)")
            return []
        }
        
        print("🔍 [UDIDMatcher] Scanning: \(certsPath)")
        print("🔍 [UDIDMatcher] Looking for UDID: '\(udid)'")
        print("🔍 [UDIDMatcher] UDID length: \(udid.count) characters")
        print("🔍 [UDIDMatcher] UDID (uppercase): '\(udid.uppercased())'")
        
        var matches: [MatchResult] = []
        
        do {
            let contents = try FileManager.default.contentsOfDirectory(atPath: certsPath)
            print("📁 [UDIDMatcher] Found \(contents.count) items in certs folder")
            
            // Scan each subfolder
            for item in contents {
                let itemPath = (certsPath as NSString).appendingPathComponent(item)
                
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: itemPath, isDirectory: &isDirectory),
                      isDirectory.boolValue else {
                    continue
                }
                
                print("📂 [UDIDMatcher] Checking folder: \(item)")
                
                // Get all files in this folder
                let folderContents = try FileManager.default.contentsOfDirectory(atPath: itemPath)
                
                var p12Path: String?
                var mobileprovisionPath: String?
                var passwordPath: String?
                
                // Find the files
                for file in folderContents {
                    let filePath = (itemPath as NSString).appendingPathComponent(file)
                    let ext = (file as NSString).pathExtension.lowercased()
                    
                    if ext == "p12" || ext == "pfx" {
                        p12Path = filePath
                        print("   ✅ Found P12: \(file)")
                    } else if ext == "mobileprovision" {
                        mobileprovisionPath = filePath
                        print("   ✅ Found mobileprovision: \(file)")
                    } else if file.lowercased() == "password" || file.lowercased() == "password.txt" {
                        passwordPath = filePath
                        print("   ✅ Found password file")
                    }
                }
                
                // Check if we have a mobileprovision to scan
                guard let mpPath = mobileprovisionPath else {
                    print("   ⚠️  No mobileprovision found, skipping")
                    continue
                }
                
                // Parse the mobileprovision and check for UDID
                guard let mpData = try? Data(contentsOf: URL(fileURLWithPath: mpPath)) else {
                    print("   ⚠️  Cannot read mobileprovision")
                    continue
                }
                
                let provisionInfo = parseMobileProvisionInfo(from: mpData)
                
                // Check if this provision includes our UDID
                let cleanUDID = udid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                
                print("   🔍 Looking for UDID: '\(cleanUDID)'")
                print("   📋 This provision has \(provisionInfo.provisionedDevices.count) device(s):")
                for (idx, device) in provisionInfo.provisionedDevices.prefix(5).enumerated() {
                    let cleanDevice = device.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    print("      [\(idx+1)] '\(cleanDevice)'")
                }
                
                let hasMatch = provisionInfo.provisionedDevices.contains { device in
                    let cleanDevice = device.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    return cleanDevice == cleanUDID
                }
                
                if hasMatch {
                    print("   🎯 MATCH FOUND! This certificate includes UDID: \(udid)")
                    
                    // Check if we have the required p12
                    guard let p12 = p12Path else {
                        print("   ❌ Match found but no P12 file!")
                        continue
                    }
                    
                    let match = MatchResult(
                        p12Path: p12,
                        mobileprovisionPath: mpPath,
                        passwordPath: passwordPath,
                        profileName: provisionInfo.profileName,
                        teamName: provisionInfo.teamName,
                        teamID: provisionInfo.teamID,
                        expiration: provisionInfo.expiration,
                        folderName: item
                    )
                    
                    matches.append(match)
                    
                    print("   ✅ Added to matches")
                    print("   📝 Profile: \(provisionInfo.profileName ?? "Unknown")")
                    print("   👥 Team: \(provisionInfo.teamName ?? "Unknown") (\(provisionInfo.teamID ?? "Unknown"))")
                    if let exp = provisionInfo.expiration {
                        print("   📅 Expires: \(exp)")
                    }
                } else {
                    print("   ❌ No match - UDID not in provisioned devices")
                }
            }
            
        } catch {
            print("❌ [UDIDMatcher] Error scanning certs: \(error)")
        }
        
        print("🎯 [UDIDMatcher] Found \(matches.count) matching certificate(s)")
        return matches
    }
    
    /// Parse mobileprovision file and extract metadata + provisioned devices
    private static func parseMobileProvisionInfo(from data: Data) -> (
        profileName: String?,
        teamName: String?,
        teamID: String?,
        expiration: Date?,
        provisionedDevices: [String]
    ) {
        let text = String(data: data, encoding: .isoLatin1)
            ?? String(data: data, encoding: .utf8)
            ?? ""

        guard let xmlStart = text.range(of: "<?xml"),
              let plistEnd = text.range(of: "</plist>") else {
            return (nil, nil, nil, nil, [])
        }

        let xml = String(text[xmlStart.lowerBound..<plistEnd.upperBound])
        guard let xmlData = xml.data(using: .utf8) else {
            return (nil, nil, nil, nil, [])
        }

        do {
            let plist = try PropertyListSerialization.propertyList(from: xmlData, options: [], format: nil)
            guard let dict = plist as? [String: Any] else {
                return (nil, nil, nil, nil, [])
            }

            let profileName = dict["Name"] as? String
            let teamName = dict["TeamName"] as? String
            let teamID = (dict["TeamIdentifier"] as? [String])?.first
            let expiration = dict["ExpirationDate"] as? Date
            let provisionedDevices = dict["ProvisionedDevices"] as? [String] ?? []

            return (profileName, teamName, teamID, expiration, provisionedDevices)
        } catch {
            print("❌ [UDIDMatcher] Error parsing plist: \(error)")
            return (nil, nil, nil, nil, [])
        }
    }
    
    /// Read password from file or return default
    static func readPassword(from path: String?) -> String {
        guard let path = path else {
            print("⚠️  [UDIDMatcher] No password file, using default")
            return "password"
        }
        
        do {
            let password = try String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            
            if password.isEmpty {
                print("⚠️  [UDIDMatcher] Password file empty, using default")
                return "password"
            }
            
            print("✅ [UDIDMatcher] Read password from file")
            return password
        } catch {
            print("⚠️  [UDIDMatcher] Cannot read password file: \(error)")
            return "password"
        }
    }
    
    /// Validate P12 with password
    static func validatePKCS12(_ data: Data, password: String) -> Bool {
        let options: [String: Any] = [kSecImportExportPassphrase as String: password]
        var items: CFArray?
        let status = SecPKCS12Import(data as NSData, options as CFDictionary, &items)
        return status == errSecSuccess
    }

    /// Import the first matching cert+profile pair into SigningStore.
    /// Returns how many certificate/profile pairs were imported.
    @MainActor
    @discardableResult
    static func importMatches(for udid: String, into store: SigningStore = .shared) -> Int {
        let matches = findMatchingCertificates(for: udid)
        var imported = 0
        for match in matches {
            let password = readPassword(from: match.passwordPath)
            guard let p12Data = try? Data(contentsOf: URL(fileURLWithPath: match.p12Path)),
                  validatePKCS12(p12Data, password: password) else {
                print("⚠️  [UDIDMatcher] Skipping \(match.folderName) — P12/password failed")
                continue
            }
            let display = match.profileName ?? match.folderName
            do {
                _ = try store.importCertificate(
                    data: p12Data,
                    originalFileName: (match.p12Path as NSString).lastPathComponent,
                    password: password,
                    displayName: display
                )
                if let mpData = try? Data(contentsOf: URL(fileURLWithPath: match.mobileprovisionPath)) {
                    _ = try? store.importProfile(
                        data: mpData,
                        originalFileName: (match.mobileprovisionPath as NSString).lastPathComponent
                    )
                }
                imported += 1
            } catch {
                print("⚠️  [UDIDMatcher] Import failed for \(match.folderName): \(error.localizedDescription)")
            }
        }
        return imported
    }
}
