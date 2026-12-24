import Foundation
import CoreGraphics
import SwiftUI

// MARK: - Settings

nonisolated enum IconPlatform: String, CaseIterable, Identifiable, Codable {
    case web, iOS, mac, android

    var id: String { rawValue }

    var title: String {
        switch self {
        case .web: return "Website"
        case .iOS: return "iPhone & iPad"
        case .mac: return "Mac"
        case .android: return "Android"
        }
    }
}

/// An sRGB color that can be saved with the settings.
nonisolated struct IconColor: Equatable, Codable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = IconColor(red: 1, green: 1, blue: 1)
    static let charcoal = IconColor(red: 0x1E / 255.0, green: 0x1F / 255.0, blue: 0x24 / 255.0)

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    /// "#RRGGBB"
    var hex: String {
        let parts = [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

nonisolated struct IconSetSettings: Equatable, Codable {
    var platforms: Set<IconPlatform> = [.web]
    /// nil = picked for each image (see `IconArtwork.automaticBackground`).
    var background: IconColor? = nil
    /// Space on every side of the artwork, as a percent of the icon. nil = picked for each image.
    var padding: Double? = nil

    static let paddingRange: ClosedRange<Double> = 0...30

    func resolvedBackground(for artwork: IconArtwork) -> IconColor { background ?? artwork.automaticBackground }
    func resolvedPadding(for artwork: IconArtwork) -> Double { padding ?? artwork.automaticPadding }

    /// How many pixels the artwork needs, so the largest icon isn't enlarged.
    func neededPixels(for artwork: IconArtwork) -> Int {
        let share = 1 - 2 * resolvedPadding(for: artwork) / 100
        var needed = 0.0
        if platforms.contains(.web) { needed = max(needed, 512) }
        if platforms.contains(.iOS) { needed = max(needed, 1024 * share) }
        if platforms.contains(.mac) { needed = max(needed, 824 * share) }
        if platforms.contains(.android) { needed = max(needed, 512 * share) }
        return Int(needed.rounded())
    }

    /// Every file the current choice makes, as paths inside the result folder. `IconSetWriter` writes these.
    var files: [String] {
        var paths: [String] = []
        if platforms.contains(.web) {
            paths += ["favicon.ico", "apple-touch-icon.png", "icon-192.png", "icon-512.png",
                      "icon-maskable-512.png", "site.webmanifest", "html-tags.txt"].map { "Web/\($0)" }
        }
        // iPhone and Mac icons share one icon set, which Xcode accepts for either.
        let iconSet = "Apple/AppIcon.appiconset"
        if platforms.contains(.iOS) { paths.append("\(iconSet)/icon_ios_1024.png") }
        if platforms.contains(.mac) {
            for size in [16, 32, 128, 256, 512] {
                paths += ["\(iconSet)/icon_\(size)x\(size).png", "\(iconSet)/icon_\(size)x\(size)@2x.png"]
            }
            paths.append("Apple/AppIcon.icns")
        }
        if platforms.contains(.iOS) || platforms.contains(.mac) { paths.append("\(iconSet)/Contents.json") }
        if platforms.contains(.android) {
            for density in ["mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi"] {
                paths += ["Android/res/mipmap-\(density)/ic_launcher.png",
                          "Android/res/mipmap-\(density)/ic_launcher_round.png",
                          "Android/res/mipmap-\(density)/ic_launcher_foreground.png"]
            }
            paths += ["Android/res/mipmap-anydpi-v26/ic_launcher.xml",
                      "Android/res/mipmap-anydpi-v26/ic_launcher_round.xml",
                      "Android/res/values/ic_launcher_background.xml",
                      "Android/play-store-512.png"]
        }
        return paths
    }
}

// MARK: - The picture an icon is made from

/// The picture without its empty border, and what kind of picture it is. That decides the starting
/// background and padding.
nonisolated struct IconArtwork: @unchecked Sendable {
    enum Kind {
        /// No see-through corners: a photo, or a finished square icon.
        case opaque
        /// Already icon-shaped: solid, with only its rounded corners see-through.
        case shaped
        /// A logo on a transparent background.
        case cutout
    }

    let image: CGImage
    let kind: Kind
    let automaticBackground: IconColor
    /// The artwork's size in the pixels of the original file, without the empty border.
    let contentSize: CGSize
    /// An empty border was cut off, so `contentSize` is smaller than the file.
    let isTrimmed: Bool

    var automaticPadding: Double { kind == .cutout ? 12 : 0 }

    var isSquare: Bool {
        abs(image.width - image.height) <= max(image.width, image.height) / 50
    }

    /// Returns nil when the picture is completely transparent.
    /// `originalSize` is the size of the file, when `picture` is a smaller copy of it.
    init?(_ picture: CGImage, originalSize: CGSize? = nil) {
        guard let sample = PixelSample(picture), let content = sample.contentBounds else { return nil }

        let scaleX = CGFloat(picture.width) / CGFloat(sample.width)
        let scaleY = CGFloat(picture.height) / CGFloat(sample.height)
        let crop = CGRect(x: content.minX * scaleX, y: content.minY * scaleY,
                          width: content.width * scaleX, height: content.height * scaleY)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))

        image = picture.cropping(to: crop) ?? picture
        isTrimmed = image.width < picture.width || image.height < picture.height
        let enlarged = (originalSize?.width ?? CGFloat(picture.width)) / CGFloat(picture.width)
        contentSize = CGSize(width: (crop.width * enlarged).rounded(), height: (crop.height * enlarged).rounded())

        if !sample.hasTransparentCorner(in: content) {
            kind = .opaque
            automaticBackground = sample.edgeColor(in: content)
        } else if sample.coverage(in: content) > 0.9 {
            kind = .shaped
            automaticBackground = sample.edgeColor(in: content)
        } else {
            kind = .cutout
            // A white logo would disappear on white.
            automaticBackground = sample.brightness(in: content) > 0.85 ? .charcoal : .white
        }
    }
}

/// A small copy of a picture whose pixels can be read.
private nonisolated struct PixelSample {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let scale = min(1, 256 / CGFloat(max(image.width, image.height, 1)))
        let width = max(1, Int(CGFloat(image.width) * scale))
        let height = max(1, Int(CGFloat(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        bytes = pixels
    }

    private func alpha(_ x: Int, _ y: Int) -> Double { Double(bytes[(y * width + x) * 4 + 3]) / 255 }

    /// The part that isn't see-through, counted from the top left.
    var contentBounds: CGRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where alpha(x, y) > 0.05 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    func hasTransparentCorner(in r: CGRect) -> Bool {
        let xs = [Int(r.minX), Int(r.maxX) - 1]
        let ys = [Int(r.minY), Int(r.maxY) - 1]
        return xs.contains { x in ys.contains { y in alpha(x, y) < 0.5 } }
    }

    /// How much of the area is solid, 0...1.
    func coverage(in r: CGRect) -> Double {
        var solid = 0
        for y in Int(r.minY)..<Int(r.maxY) {
            for x in Int(r.minX)..<Int(r.maxX) where alpha(x, y) > 0.5 { solid += 1 }
        }
        return Double(solid) / Double(r.width * r.height)
    }

    /// The average color along the border.
    func edgeColor(in r: CGRect) -> IconColor {
        let left = Int(r.minX), right = Int(r.maxX) - 1, top = Int(r.minY), bottom = Int(r.maxY) - 1
        var points: [(Int, Int)] = []
        for x in left...right { points += [(x, top), (x, bottom)] }
        for y in top...bottom { points += [(left, y), (right, y)] }
        return average(points)
    }

    func brightness(in r: CGRect) -> Double {
        var points: [(Int, Int)] = []
        for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) { points.append((x, y)) } }
        let c = average(points)
        return 0.2126 * c.red + 0.7152 * c.green + 0.0722 * c.blue
    }

    /// Weighted by alpha. The pixels are premultiplied, so dividing by the summed alpha does that.
    private func average(_ points: [(Int, Int)]) -> IconColor {
        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for (x, y) in points where alpha(x, y) > 0.5 {
            let i = (y * width + x) * 4
            red += Double(bytes[i]); green += Double(bytes[i + 1]); blue += Double(bytes[i + 2])
            total += Double(bytes[i + 3])
        }
        guard total > 0 else { return .white }
        return IconColor(red: min(1, red / total), green: min(1, green / total), blue: min(1, blue / total))
    }
}

// MARK: - Drawing

/// The ways the artwork is laid out. The preview and the files both use these.
nonisolated enum IconLayout {
    /// Transparent, as large as possible: a favicon has no pixels to spare for padding.
    case favicon
    /// A full square on the background. The system rounds the corners itself.
    case square
    /// A rounded rectangle with a margin around it, like other Mac icons.
    case mac
    /// Android's adaptive icon: 108 units wide, of which the phone shows at most the middle 72.
    case adaptive
    /// The same without the background, which Android gets as a separate color.
    case adaptiveForeground
    /// A circle with a small margin, for older Android phones.
    case round
    /// A full square for installed web apps. Any part outside the middle 80% circle can be cut off.
    case maskable
}

nonisolated enum IconRenderer {
    /// `opaque` leaves out the transparency channel, which the App Store doesn't accept.
    static func render(_ artwork: IconArtwork, layout: IconLayout, pixels: Int, settings: IconSetSettings,
                       opaque: Bool = false) -> CGImage? {
        guard pixels > 0,
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)
        else { return nil }
        context.interpolationQuality = .high

        let side = CGFloat(pixels)
        let canvas = CGRect(x: 0, y: 0, width: side, height: side)
        let background = settings.resolvedBackground(for: artwork).cgColor
        let inset = CGFloat(settings.resolvedPadding(for: artwork)) / 100

        switch layout {
        case .favicon:
            draw(artwork.image, fitting: canvas, in: context)

        case .square:
            context.setFillColor(background)
            context.fill(canvas)
            draw(artwork.image, fitting: canvas.insetBy(dx: side * inset, dy: side * inset), in: context)

        case .mac:
            // Apple's Mac template: an 824-unit plate on a 1024-unit canvas.
            let plate = canvas.insetBy(dx: side * 100 / 1024, dy: side * 100 / 1024)
            let art = plate.insetBy(dx: plate.width * inset, dy: plate.width * inset)
            if artwork.kind == .shaped, settings.background == nil {
                draw(artwork.image, fitting: art, in: context)
            } else {
                let shape = RoundedRectangle(cornerRadius: plate.width * 0.225, style: .continuous).path(in: plate).cgPath
                context.addPath(shape)
                context.clip()
                context.setFillColor(background)
                context.fill(plate)
                draw(artwork.image, fitting: art, in: context)
            }

        case .round:
            let plate = canvas.insetBy(dx: side / 24, dy: side / 24)
            context.addEllipse(in: plate)
            context.clip()
            context.setFillColor(background)
            context.fill(plate)
            draw(artwork.image, fitting: plate.insetBy(dx: plate.width * inset, dy: plate.width * inset), in: context)

        case .maskable:
            context.setFillColor(background)
            context.fill(canvas)
            var width = side * (1 - 2 * inset)
            if artwork.kind == .cutout { width = min(width, side * 0.8) }
            draw(artwork.image, fitting: canvas.insetBy(dx: (side - width) / 2, dy: (side - width) / 2), in: context)

        case .adaptive, .adaptiveForeground:
            if layout == .adaptive {
                context.setFillColor(background)
                context.fill(canvas)
            }
            let unit = side / 108
            var width = 72 * unit * (1 - 2 * inset)
            // Only the middle 66 units are never cut off, so a logo stays inside them.
            if artwork.kind == .cutout { width = min(width, 66 * unit) }
            draw(artwork.image, fitting: canvas.insetBy(dx: (side - width) / 2, dy: (side - width) / 2), in: context)
        }
        return context.makeImage()
    }

    /// Fits the whole picture in `rect`, centered. Never crops.
    private static func draw(_ image: CGImage, fitting rect: CGRect, in context: CGContext) {
        let scale = min(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                       width: size.width, height: size.height))
    }
}
