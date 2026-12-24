import Foundation
import CoreGraphics

extension IconArtwork {
    /// Opens the picture at `url`, upright. `maxPixel` loads a smaller copy, for the preview.
    nonisolated init?(url: URL, maxPixel: Int? = nil) {
        guard let picture = maxPixel.map({ ImagePreview.cgImage(url: url, maxPixel: $0) })
                ?? BeautifyRenderer.loadFullImage(url: url) else { return nil }
        self.init(picture, originalSize: maxPixel == nil ? nil : ImagePreview.uprightSize(url: url))
    }
}

/// Writes the files listed in `IconSetSettings.files` into a new folder.
nonisolated struct IconSetWriter {
    let magick: MagickRunner

    /// Returns how many bytes were written.
    func write(from url: URL, name: String, settings: IconSetSettings, to folder: URL) async throws -> Int64 {
        guard !settings.platforms.isEmpty else { throw ItemSkip(message: "No platform chosen.") }

        // The .ico and .icns files are put together from loose PNGs, which don't belong in the result.
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("Ringan-work", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        try await Task.detached(priority: magick.inBackground ? .utility : .userInitiated) {
            guard let artwork = IconArtwork(url: url) else {
                throw MagickError(message: "This image couldn't be opened, or it's completely transparent.")
            }
            let files = Files(artwork: artwork, name: name, settings: settings, folder: folder, work: work)
            if settings.platforms.contains(.web) { try files.writeWeb() }
            if settings.platforms.contains(.iOS) || settings.platforms.contains(.mac) { try files.writeApple() }
            if settings.platforms.contains(.android) { try files.writeAndroid() }
        }.value

        if settings.platforms.contains(.web) {
            try await magick.run(Files.faviconSizes.map { work.appendingPathComponent("favicon-\($0).png").path }
                                 + [folder.appendingPathComponent("Web/favicon.ico").path])
        }
        if settings.platforms.contains(.mac) {
            // iconutil is part of macOS.
            try await MagickRunner(executable: URL(fileURLWithPath: "/usr/bin/iconutil"), inBackground: magick.inBackground)
                .run(["-c", "icns", work.appendingPathComponent("AppIcon.iconset").path,
                      "-o", folder.appendingPathComponent("Apple/AppIcon.icns").path])
        }

        var total: Int64 = 0
        for path in settings.files {
            let file = folder.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw MagickError(message: "\(file.lastPathComponent) couldn't be made.")
            }
            total += fileSize(file)
        }
        return total
    }
}

/// The part of the work that only needs Core Graphics and text.
private nonisolated struct Files {
    static let faviconSizes = [16, 32, 48]

    let artwork: IconArtwork
    let name: String
    let settings: IconSetSettings
    let folder: URL
    let work: URL

    private var background: String { settings.resolvedBackground(for: artwork).hex }

    // MARK: Web

    func writeWeb() throws {
        for size in Self.faviconSizes {
            try png(.favicon, size, to: work.appendingPathComponent("favicon-\(size).png"))
        }
        try png(.square, 180, to: "Web/apple-touch-icon.png", opaque: true)
        try png(.favicon, 192, to: "Web/icon-192.png")
        try png(.favicon, 512, to: "Web/icon-512.png")
        try png(.maskable, 512, to: "Web/icon-maskable-512.png", opaque: true)

        try json([
            "name": name,
            "short_name": name,
            "icons": [
                ["src": "/icon-192.png", "type": "image/png", "sizes": "192x192"],
                ["src": "/icon-512.png", "type": "image/png", "sizes": "512x512"],
                ["src": "/icon-maskable-512.png", "type": "image/png", "sizes": "512x512", "purpose": "maskable"]
            ],
            "background_color": background,
            "display": "standalone"
        ], to: "Web/site.webmanifest")

        try text("""
        Put the other files in this folder at the root of your website, then add these lines inside <head>:

        <link rel="icon" href="/favicon.ico" sizes="16x16 32x32 48x48">
        <link rel="apple-touch-icon" href="/apple-touch-icon.png">
        <link rel="manifest" href="/site.webmanifest">

        The name in site.webmanifest comes from the picture's file name. Change it to your site's name.

        """, to: "Web/html-tags.txt")
    }

    // MARK: Apple

    func writeApple() throws {
        let iconSet = "Apple/AppIcon.appiconset"
        var images: [[String: String]] = []

        if settings.platforms.contains(.iOS) {
            try png(.square, 1024, to: "\(iconSet)/icon_ios_1024.png", opaque: true)
            images.append(["filename": "icon_ios_1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"])
        }
        if settings.platforms.contains(.mac) {
            let loose = work.appendingPathComponent("AppIcon.iconset", isDirectory: true)
            for size in [16, 32, 128, 256, 512] {
                for scale in [1, 2] {
                    let file = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                    try png(.mac, size * scale, to: "\(iconSet)/\(file)")
                    try png(.mac, size * scale, to: loose.appendingPathComponent(file))
                    images.append(["filename": file, "idiom": "mac", "scale": "\(scale)x", "size": "\(size)x\(size)"])
                }
            }
        }
        try json(["images": images, "info": ["author": "xcode", "version": 1]], to: "\(iconSet)/Contents.json")
    }

    // MARK: Android

    func writeAndroid() throws {
        let res = "Android/res"
        // One dp is this many pixels on each kind of screen.
        let densities: [(name: String, scale: Double)] = [
            ("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)
        ]
        for density in densities {
            let folder = "\(res)/mipmap-\(density.name)"
            try png(.mac, Int(48 * density.scale), to: "\(folder)/ic_launcher.png")
            try png(.round, Int(48 * density.scale), to: "\(folder)/ic_launcher_round.png")
            try png(.adaptiveForeground, Int(108 * density.scale), to: "\(folder)/ic_launcher_foreground.png")
        }

        let adaptive = """
        <?xml version="1.0" encoding="utf-8"?>
        <adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
            <background android:drawable="@color/ic_launcher_background" />
            <foreground android:drawable="@mipmap/ic_launcher_foreground" />
        </adaptive-icon>

        """
        try text(adaptive, to: "\(res)/mipmap-anydpi-v26/ic_launcher.xml")
        try text(adaptive, to: "\(res)/mipmap-anydpi-v26/ic_launcher_round.xml")
        try text("""
        <?xml version="1.0" encoding="utf-8"?>
        <resources>
            <color name="ic_launcher_background">\(background)</color>
        </resources>

        """, to: "\(res)/values/ic_launcher_background.xml")
        try png(.square, 512, to: "Android/play-store-512.png")
    }

    // MARK: Writing

    private func png(_ layout: IconLayout, _ pixels: Int, to path: String, opaque: Bool = false) throws {
        try png(layout, pixels, to: folder.appendingPathComponent(path), opaque: opaque)
    }

    private func png(_ layout: IconLayout, _ pixels: Int, to url: URL, opaque: Bool = false) throws {
        guard let image = IconRenderer.render(artwork, layout: layout, pixels: pixels, settings: settings, opaque: opaque),
              let data = BeautifyRenderer.pngData(image) else {
            throw MagickError(message: "\(url.lastPathComponent) couldn't be drawn.")
        }
        try write(data, to: url)
    }

    private func json(_ object: [String: Any], to path: String) throws {
        let data = try JSONSerialization.data(withJSONObject: object,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try write(data, to: folder.appendingPathComponent(path))
    }

    private func text(_ string: String, to path: String) throws {
        try write(Data(string.utf8), to: folder.appendingPathComponent(path))
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}
