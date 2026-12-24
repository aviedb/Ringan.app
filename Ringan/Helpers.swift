import Foundation
import CoreGraphics
import ImageIO
import PDFKit

// MARK: - Which files / formats the app handles

nonisolated enum ImageFiles {
    /// Input formats accepted by the drop zone (images only).
    static let accepted: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp"]

    /// Output extensions we refuse: documents / non-image containers.
    static let blockedOutputs: Set<String> = [
        "pdf", "ps", "ps2", "ps3", "eps", "eps2", "eps3", "epsf", "epsi", "epdf", "epi", "ept",
        "html", "htm", "shtml", "txt", "text", "svg", "msvg", "json", "xml"
    ]

    /// Output formats where a quality setting matters.
    static let lossyOutputs: Set<String> = ["jpg", "jpeg", "webp", "heic", "heif", "avif", "jp2", "jxl"]

    /// Output formats that can't hold transparency (we flatten onto white first).
    static let noAlphaOutputs: Set<String> = ["jpg", "jpeg", "bmp"]

    /// jpeg == jpg, tiff == tif, for "is this the same format?" checks.
    static func normalizedExtension(_ url: URL) -> String {
        normalizedExtension(url.pathExtension)
    }

    static func normalizedExtension(_ ext: String) -> String {
        let e = ext.lowercased()
        switch e {
        case "jpeg": return "jpg"
        case "tiff": return "tif"
        case "heif": return "heic"
        default: return e
        }
    }

    /// Parses `magick -list format` and returns the (uppercase) names ImageMagick can WRITE.
    static func writableFormats(from listing: String) -> Set<String> {
        var result = Set<String>()
        for line in listing.split(separator: "\n") {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard tokens.count >= 3 else { continue }
            let mode = Array(tokens[2])
            guard mode.count == 3, mode.allSatisfy({ "r-w+".contains($0) }) else { continue }
            guard mode[1] == "w" else { continue }
            let name = tokens[0].trimmingCharacters(in: CharacterSet(charactersIn: "*")).uppercased()
            if !name.isEmpty { result.insert(name) }
        }
        return result
    }
}

// MARK: - Small shared helpers

nonisolated struct SendableBox<T>: @unchecked Sendable {
    let value: T
}

nonisolated struct ItemSkip: Error {
    let message: String
}

/// Always read only the first frame/page (`[0]`), so a multi-frame input can never
/// produce numbered output files like `out-0.jpg`.
nonisolated func firstFrame(_ path: String) -> String {
    path + "[0]"
}

nonisolated func fileSize(_ url: URL) -> Int64 {
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
}

extension String {
    /// Kept on one line where text wraps, so "800 × 600" and "30 KB" aren't split.
    var unbroken: String { replacingOccurrences(of: " ", with: "\u{00A0}") }
}

nonisolated func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

/// How much a file grew or shrank, as a whole percent. A shrunken file still has a size, so it's never "100% smaller".
nonisolated func percentChange(from original: Int64, to bytes: Int64) -> Int {
    guard original > 0 else { return 0 }
    let percent = Int((abs(Double(bytes - original)) / Double(original) * 100).rounded())
    return bytes < original ? min(percent, 99) : percent
}

/// Whether an optimized file is worth having. Less than half a percent would read "0% smaller".
nonisolated func isWorthwhile(_ bytes: Int64, insteadOf original: Int64) -> Bool {
    Double(bytes) < Double(original) * 0.995
}

/// Quotes a string for DISPLAY / copy-paste into Terminal (the app itself never uses a shell).
nonisolated func shellQuote(_ string: String) -> String {
    let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
    if !string.isEmpty && string.unicodeScalars.allSatisfy({ safe.contains($0) }) {
        return string
    }
    return "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

// MARK: - Output naming

nonisolated enum OutputNaming {
    /// Characters ImageMagick treats specially in file names (frame selectors, globs, printf patterns).
    private static let unsafeCharacters = CharacterSet(charactersIn: "[]{}*?%")

    static func sanitize(_ name: String) -> String {
        String(name.unicodeScalars.map { unsafeCharacters.contains($0) ? Character("_") : Character($0) })
    }

    /// `stem.ext`, or `stem 2.ext`, `stem 3.ext`… if it exists or was already planned in this run.
    static func uniqueURL(directory: URL, stem: String, ext: String, reserved: inout Set<String>) -> URL {
        let fm = FileManager.default

        func candidate(_ n: Int) -> URL {
            let name = n == 1 ? stem : "\(stem) \(n)"
            return directory.appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)")
        }

        var n = 1
        var url = candidate(n)
        while fm.fileExists(atPath: url.path) || reserved.contains(url.path.lowercased()) {
            n += 1
            url = candidate(n)
        }
        reserved.insert(url.path.lowercased())
        return url
    }
}

// MARK: - Safe input paths

/// Paths containing characters ImageMagick would interpret (`[0]` frame selectors, `*`/`?` globs,
/// `%d` patterns) are exposed to magick through a temporary symlink with a plain name.
/// The temporary links are removed as soon as the body finishes.
nonisolated enum InputResolver {
    private static let special = CharacterSet(charactersIn: "[]{}*?%")

    static func withPaths<T>(_ urls: [URL], _ body: ([String]) async throws -> T) async throws -> T {
        var created: [URL] = []
        defer {
            for directory in created { try? FileManager.default.removeItem(at: directory) }
        }

        var paths: [String] = []
        for url in urls {
            let path = url.path
            if path.unicodeScalars.contains(where: { special.contains($0) }) {
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("Ringan-inputs", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                created.append(directory)
                let ext = url.pathExtension
                let link = directory.appendingPathComponent(ext.isEmpty ? "input" : "input.\(ext)")
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
                paths.append(link.path)
            } else {
                paths.append(path)
            }
        }
        return try await body(paths)
    }
}

// MARK: - Previews (ImageIO)

nonisolated enum ImagePreview {
    /// An upright (EXIF-orientation applied) CGImage no larger than `maxPixel` on its long side.
    static func cgImage(url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The file's size in pixels with its EXIF orientation applied.
    static func uprightSize(url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        // Orientations 5 to 8 are turned a quarter.
        let turned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    static func pdfFirstPage(url: URL, maxPixel: Int) -> CGImage? {
        pdfPage(url: url, index: 0, maxPixel: maxPixel)
    }

    /// One page of a PDF as a CGImage, `maxPixel` wide. ImageIO can't read PDFs, so this uses PDFKit instead.
    /// nil for a locked PDF, because PDFKit draws its pages as blank ones.
    static func pdfPage(url: URL, index: Int, maxPixel: Int) -> CGImage? {
        guard let document = PDFDocument(url: url), !document.isLocked, let page = document.page(at: index) else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let scale = maxPixel > 0 && bounds.width > 0 ? CGFloat(maxPixel) / bounds.width : 1
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        // PDFPage.thumbnail discards the image when its context can't be created, so fall back to drawing.
        if let image = page.thumbnail(of: size, for: .cropBox).cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return image
        }
        return nil
    }
}


// MARK: - Images and videos together

nonisolated enum MediaFiles {
    /// Video containers the main window accepts. (".ts" is left out on purpose, so TypeScript files in a
    /// dropped folder aren't mistaken for videos.)
    static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "mpg", "mpeg", "wmv", "flv", "mts", "m2ts", "3gp", "ogv"
    ]

    static let pdfExtensions: Set<String> = ["pdf"]

    static func kind(of url: URL) -> MediaKind? {
        let ext = url.pathExtension.lowercased()
        if ImageFiles.accepted.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        if pdfExtensions.contains(ext) { return .pdf }
        return nil
    }

    /// Expands folders (recursively) and sorts what it finds into images, videos and PDFs.
    static func collect(from urls: [URL]) -> (images: [URL], videos: [URL], pdfs: [URL], skipped: Int) {
        var images: [URL] = []
        var videos: [URL] = []
        var pdfs: [URL] = []
        var seen = Set<String>()
        var skipped = 0

        func consider(_ url: URL) {
            guard let kind = kind(of: url) else { skipped += 1; return }
            guard seen.insert(url.path).inserted else { return }
            switch kind {
            case .image: images.append(url)
            case .video: videos.append(url)
            case .pdf: pdfs.append(url)
            }
        }

        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                let enumerator = FileManager.default.enumerator(
                    at: url,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
                let found = (enumerator?.allObjects as? [URL]) ?? []
                for item in found.sorted(by: { $0.path < $1.path }) { consider(item) }
            } else {
                consider(url)
            }
        }
        return (images, videos, pdfs, skipped)
    }
}
