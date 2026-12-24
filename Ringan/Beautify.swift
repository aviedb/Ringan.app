import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - Settings

/// The backdrop behind a beautified screenshot. No colors means transparent, one color is a solid fill,
/// and two or more are a gradient from the top-left corner to the bottom-right corner.
nonisolated enum BeautifyBackground: String, CaseIterable, Identifiable, Codable {
    case transparent, white, mist, charcoal
    case sunset, peach, candy, lavender, aurora, ocean, mint, midnight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .transparent: return "Transparent"
        case .white: return "White"
        case .mist: return "Mist"
        case .charcoal: return "Charcoal"
        case .sunset: return "Sunset"
        case .peach: return "Peach"
        case .candy: return "Candy"
        case .lavender: return "Lavender"
        case .aurora: return "Aurora"
        case .ocean: return "Ocean"
        case .mint: return "Mint"
        case .midnight: return "Midnight"
        }
    }

    /// Colors as 0xRRGGBB.
    var hexColors: [UInt32] {
        switch self {
        case .transparent: return []
        case .white: return [0xFFFFFF]
        case .mist: return [0xE8EBF0]
        case .charcoal: return [0x1E1F24]
        case .sunset: return [0xFFB88C, 0xDE6262]
        case .peach: return [0xFFECD2, 0xFCB69F]
        case .candy: return [0xFF6CAB, 0x7366FF]
        case .lavender: return [0xA18CD1, 0xFBC2EB]
        case .aurora: return [0x8EC5FC, 0xE0C3FC]
        case .ocean: return [0x4FACFE, 0x00C6FB, 0x005BEA]
        case .mint: return [0x43E97B, 0x38F9D7]
        case .midnight: return [0x0F2027, 0x203A43, 0x2C5364]
        }
    }

    var isGradient: Bool { hexColors.count > 1 }

    /// (r, g, b) in 0...1.
    var components: [(Double, Double, Double)] {
        hexColors.map { hex in
            (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
        }
    }
}

/// Every size is relative to the picture, so a batch of screenshots of different sizes all get the same look,
/// and the small preview looks exactly like the full-size result.
nonisolated struct BeautifySettings: Equatable, Codable {
    var background: BeautifyBackground = .transparent
    /// Corner radius, as a percent of the picture's shorter side.
    var cornerRadius: Double = 3
    /// 0 = no shadow, 100 = a big, dark shadow.
    var shadow: Double = 60
    /// Space around the picture on every side, as a percent of the picture's longer side.
    var margin: Double = 6

    static let cornerRange: ClosedRange<Double> = 0...20
    static let shadowRange: ClosedRange<Double> = 0...100
    static let marginRange: ClosedRange<Double> = 0...25

    /// The pixel measurements for a picture of `size`.
    func geometry(for size: CGSize) -> BeautifyGeometry {
        let shorter = min(size.width, size.height)
        let longer = max(size.width, size.height)
        let marginPixels = (longer * margin / 100).rounded()
        let radius = min(shorter * cornerRadius / 100, shorter / 2)
        let strength = max(0, min(shadow, 100)) / 100
        return BeautifyGeometry(
            imageSize: size,
            margin: marginPixels,
            cornerRadius: radius,
            shadowBlur: strength == 0 ? 0 : longer * (0.008 + 0.035 * strength),
            shadowOffset: longer * 0.012 * strength,
            shadowOpacity: strength == 0 ? 0 : 0.18 + 0.42 * strength)
    }
}

nonisolated struct BeautifyGeometry {
    let imageSize: CGSize
    let margin: CGFloat
    let cornerRadius: CGFloat
    let shadowBlur: CGFloat
    let shadowOffset: CGFloat
    let shadowOpacity: CGFloat

    var canvasSize: CGSize {
        CGSize(width: imageSize.width + margin * 2, height: imageSize.height + margin * 2)
    }
}

// MARK: - Rendering (Core Graphics)

/// Draws the picture with rounded corners and a shadow on top of the chosen background. The same code makes
/// the live preview (from a small copy of the picture) and the final file, so they always look the same.
nonisolated enum BeautifyRenderer {
    static func render(_ image: CGImage, settings: BeautifySettings) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        let g = settings.geometry(for: size)
        let width = Int(g.canvasSize.width)
        let height = Int(g.canvasSize.height)
        guard width > 0, height > 0 else { return nil }

        // Keep wide-gamut screenshots wide-gamut. Anything that isn't RGB is drawn in sRGB.
        let space: CGColorSpace
        if let own = image.colorSpace, own.model == .rgb, own.supportsOutput {
            space = own
        } else {
            space = CGColorSpace(name: CGColorSpace.sRGB)!
        }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high

        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        drawBackground(settings.background, in: canvas, context: context, space: space)

        // Core Graphics counts y from the bottom, so the picture sits `margin` up from the bottom.
        let frame = CGRect(x: g.margin, y: g.margin, width: size.width, height: size.height)
        let shape = CGPath(roundedRect: frame, cornerWidth: g.cornerRadius, cornerHeight: g.cornerRadius,
                           transform: nil)

        context.saveGState()
        if g.shadowBlur > 0 {
            // A negative offset moves the shadow down.
            context.setShadow(offset: CGSize(width: 0, height: -g.shadowOffset), blur: g.shadowBlur,
                              color: CGColor(gray: 0, alpha: g.shadowOpacity))
        }
        // The layer makes the shadow follow the picture's real outline, including see-through parts.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.addPath(shape)
        context.clip()
        context.draw(image, in: frame)
        context.endTransparencyLayer()
        context.restoreGState()

        return context.makeImage()
    }

    private static func drawBackground(_ background: BeautifyBackground, in rect: CGRect,
                                       context: CGContext, space: CGColorSpace) {
        let colors = background.components.map { CGColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: 1) }
        if colors.count == 1 {
            context.setFillColor(colors[0])
            context.fill(rect)
        } else if colors.count > 1,
                  let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) {
            // Top-left to bottom-right.
            context.drawLinearGradient(gradient,
                                       start: CGPoint(x: rect.minX, y: rect.maxY),
                                       end: CGPoint(x: rect.maxX, y: rect.minY),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    /// The full-size, upright picture.
    static func loadFullImage(url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return ImagePreview.cgImage(url: url, maxPixel: max(width, height))
    }

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Renders the file at `url` and returns a PNG (the only common format that keeps the see-through corners).
    static func beautifiedPNG(from url: URL, settings: BeautifySettings) throws -> Data {
        guard let image = loadFullImage(url: url) else {
            throw MagickError(message: "Can't read this image. It may be damaged.")
        }
        guard let result = render(image, settings: settings), let png = pngData(result) else {
            throw MagickError(message: "Couldn't make the beautified image.")
        }
        return png
    }
}
