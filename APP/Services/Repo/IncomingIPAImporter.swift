import Foundation
import UniformTypeIdentifiers

/// Shared IPA / PKG / ZIP ingest for Library (picker, Open In, Files share).
@MainActor
enum IncomingIPAImporter {
    static var packageContentTypes: [UTType] {
        var types: [UTType] = [.zip, .data, .item]
        if let ipa = UTType(filenameExtension: "ipa") { types.insert(ipa, at: 0) }
        if let pkg = UTType(filenameExtension: "pkg") { types.insert(pkg, at: 0) }
        if let apple = UTType("com.apple.itunes.ipa") { types.insert(apple, at: 0) }
        var seen = Set<String>()
        return types.filter { seen.insert($0.identifier).inserted }
    }

    static func isPackageURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "ipa" || ext == "pkg" || ext == "zip" { return true }
        // Some share sheets strip the extension but keep a UTI / last path component.
        let name = url.lastPathComponent.lowercased()
        return name.hasSuffix(".ipa") || name.hasSuffix(".pkg") || name.hasSuffix(".zip")
    }

    /// Present the system document picker (UIKit) so Menu / empty-state taps always show Files.
    static func presentPicker(onPicked: @escaping ([URL]) -> Void) {
        // Defer one run-loop so SwiftUI Menu / button dismiss finishes first.
        DispatchQueue.main.async {
            DocumentPickerPresenter.pickFiles(
                types: packageContentTypes,
                multiple: true,
                onPicked: onPicked
            )
        }
    }

    @discardableResult
    static func importURLs(_ urls: [URL]) -> [String] {
        guard !urls.isEmpty else { return [] }
        var failures: [String] = []
        for url in urls {
            do {
                _ = try UnifiedDownloadManager.shared.importCompletedPackage(from: url)
            } catch {
                failures.append(url.lastPathComponent.isEmpty ? error.localizedDescription : url.lastPathComponent)
            }
        }
        UnifiedDownloadManager.shared.syncDownloadStatus()
        return failures
    }

    /// Handle a file:// / Open In URL — import into Library and jump to that tab.
    static func handleOpenURL(_ url: URL) -> Bool {
        guard url.isFileURL, isPackageURL(url) else { return false }
        let failures = importURLs([url])
        TabRouter.shared.select(.downloads)
        return failures.isEmpty
    }
}
