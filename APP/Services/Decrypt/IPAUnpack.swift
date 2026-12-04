import Foundation
import ZIPFoundation

/// Shared IPA unzip with preflight diagnostics and fallbacks.
/// Primary path: FairPlayed `fp_zip_unpack` (zipio). On EOCD / corrupt failures,
/// try ZipFast then ZIPFoundation before surfacing the error.
nonisolated enum IPAUnpack {
    enum Failure: LocalizedError {
        case empty
        case notZip(String)
        case incomplete(String)
        case unpack(String)

        var errorDescription: String? {
            switch self {
            case .empty:
                return "dc_err_unzip_empty".localized
            case .notZip(let detail):
                return Self.unzipMessage(detail)
            case .incomplete(let detail):
                return Self.unzipMessage(detail)
            case .unpack(let detail):
                return Self.unzipMessage(detail)
            }
        }

        private static func unzipMessage(_ detail: String) -> String {
            "dc_err_unzip".localized + " (\(detail))"
        }
    }

    /// Best-effort hint that this archive looks like a macOS package.
    static func looksLikeMacPackage(_ url: URL) -> Bool {
        MacPackageDecryptor.looksLikeMacPackage(url)
    }

    /// Validate zip magic / EOCD before attempting a full extract.
    static func preflight(_ url: URL) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 22 else { throw Failure.empty }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let head = try handle.read(upToCount: 4) ?? Data()
        guard head.count == 4 else { throw Failure.empty }

        // Mac Store packages are XAR (`xar!`) — hand-rolled StoreAgent unwrap, not zip extract.
        if head[0] == 0x78 && head[1] == 0x61 && head[2] == 0x72 && head[3] == 0x21 {
            throw Failure.notZip("xar/pkg — use Mac StoreAgent unwrap (not FairPlay zip extract)")
        }

        // PK\x03\x04 local header, PK\x05\x06 empty zip EOCD, or PK\x07\x08 spanning.
        let isPK = head[0] == 0x50 && head[1] == 0x4b
        if !isPK {
            // Common incomplete-download case: HTML/JSON error body saved as .ipa
            if head.starts(with: Data([0x3c, 0x21])) || head.starts(with: Data([0x3c, 0x68])) { // <! or <h
                throw Failure.notZip("not a zip (HTML body)")
            }
            if head.starts(with: Data([0x7b])) { // {
                throw Failure.notZip("not a zip (JSON body)")
            }
            var detail = String(format: "bad magic %02x%02x%02x%02x", head[0], head[1], head[2], head[3])
            if looksLikeMacPackage(url) {
                detail += "; Mac package — hand-rolled StoreAgent unwrap required"
            }
            throw Failure.notZip(detail)
        }

        let tailLen = Int(min(size, 65_557))
        try handle.seek(toOffset: UInt64(size) - UInt64(tailLen))
        let tail = try handle.read(upToCount: tailLen) ?? Data()
        var eocd = -1
        var i = tail.count - 22
        while i >= 0 {
            if tail[tail.startIndex + i] == 0x50,
               tail[tail.startIndex + i + 1] == 0x4b,
               tail[tail.startIndex + i + 2] == 0x05,
               tail[tail.startIndex + i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else {
            var detail = "no EOCD (truncated zip?)"
            if looksLikeMacPackage(url) {
                detail += "; Mac title — re-fetch via Mac unwrap, not FairPlay extract"
            }
            throw Failure.incomplete(detail)
        }
    }

    /// Unpack `source` into `destination` (creates destination if needed).
    static func unpack(source: URL, to destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try preflight(source)

        let fm = FileManager.default

        func resetDestination() throws {
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        }

        // 1) Native FairPlay zipio (matches decrypt / sign hot path).
        var errBuf = [CChar](repeating: 0, count: 1024)
        let status = source.path.withCString { src in
            destination.path.withCString { dst in
                fp_zip_unpack(src, dst, &errBuf, Int32(errBuf.count))
            }
        }
        if status == 0 { return }

        let zipioDetail = String(cString: errBuf)

        // 2) ZipFast (same EOCD reader as ZipDelta).
        do {
            try resetDestination()
            try ZipFast.extract(ipa: source, to: destination)
            return
        } catch {
            // keep trying
        }

        // 3) ZIPFoundation last resort.
        do {
            try resetDestination()
            try fm.unzipItem(at: source, to: destination)
            return
        } catch {
            throw Failure.unpack(zipioDetail.isEmpty ? error.localizedDescription : zipioDetail)
        }
    }
}
