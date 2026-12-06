import Accelerate
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Settings

/// How hard the cutout's edges are.
nonisolated enum CutoutEdgeStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case soft, balanced, crisp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .soft: return "Soft"
        case .balanced: return "Balanced"
        case .crisp: return "Crisp"
        }
    }

    var help: String {
        switch self {
        case .soft: return "The edges as the model made them. Best for hair and fur."
        case .balanced: return "Firmer edges that still keep some softness."
        case .crisp: return "Clean, hard edges. Best for products, logos and objects."
        }
    }

    /// How much the see-through part of the edge is squeezed towards solid or clear.
    var contrast: Float {
        switch self {
        case .soft: return 1
        case .balanced: return 2.5
        case .crisp: return 8
        }
    }
}

/// What fills the area where the background was.
nonisolated enum CutoutBackground: String, CaseIterable, Identifiable, Codable, Sendable {
    case transparent, white, color, blur

    var id: String { rawValue }

    var title: String {
        switch self {
        case .transparent: return "None"
        case .white: return "White"
        case .color: return "Color"
        case .blur: return "Blur"
        }
    }

    var symbol: String {
        switch self {
        case .transparent: return "checkerboard.rectangle"
        case .white: return "square"
        case .color: return "paintpalette"
        case .blur: return "drop.halffull"
        }
    }
}

nonisolated struct CutoutColor: Equatable, Codable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
}

/// Everything that is done to the model's result. None of it runs the model again, so it can change live.
/// The defaults give exactly the model's own cutout.
nonisolated struct BackgroundRemovalSettings: Equatable, Codable, Sendable {
    var edgeStyle: CutoutEdgeStyle = .soft
    /// Negative shrinks the edge, positive grows it. In pixels per 1000 pixels of the picture's longer side.
    var edgeShift: Double = 0
    /// Blur on the edge, in the same units as `edgeShift`.
    var feather: Double = 0
    var removeStrayBits = false
    var cleanEdgeColors = false
    var highDetailEdges = false
    var background: CutoutBackground = .transparent
    var color = CutoutColor(red: 0.23, green: 0.51, blue: 0.96)
    var trimToSubject = false
    /// Space kept around the subject when trimming, as a percent of the subject's longer side.
    var trimPadding: Double = 0

    static let shiftRange: ClosedRange<Double> = -10...10
    static let featherRange: ClosedRange<Double> = 0...10
    static let paddingRange: ClosedRange<Double> = 0...20

    init() {}

    // Settings saved by an older version may lack newer keys, so every key is optional when reading.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BackgroundRemovalSettings()
        edgeStyle = try c.decodeIfPresent(CutoutEdgeStyle.self, forKey: .edgeStyle) ?? d.edgeStyle
        edgeShift = try c.decodeIfPresent(Double.self, forKey: .edgeShift) ?? d.edgeShift
        feather = try c.decodeIfPresent(Double.self, forKey: .feather) ?? d.feather
        removeStrayBits = try c.decodeIfPresent(Bool.self, forKey: .removeStrayBits) ?? d.removeStrayBits
        cleanEdgeColors = try c.decodeIfPresent(Bool.self, forKey: .cleanEdgeColors) ?? d.cleanEdgeColors
        highDetailEdges = try c.decodeIfPresent(Bool.self, forKey: .highDetailEdges) ?? d.highDetailEdges
        background = try c.decodeIfPresent(CutoutBackground.self, forKey: .background) ?? d.background
        color = try c.decodeIfPresent(CutoutColor.self, forKey: .color) ?? d.color
        trimToSubject = try c.decodeIfPresent(Bool.self, forKey: .trimToSubject) ?? d.trimToSubject
        trimPadding = try c.decodeIfPresent(Double.self, forKey: .trimPadding) ?? d.trimPadding
    }

    /// The result keeps see-through areas (otherwise the background is filled in).
    var isTransparent: Bool { background == .transparent }
}

// MARK: - The refined result

nonisolated struct RefinedCutout: @unchecked Sendable {
    /// The full picture with the refined alpha (and background fill). Never trimmed.
    let image: CGImage
    /// The refined alpha as a grayscale picture (white = kept).
    let mask: CGImage
    /// Where "Trim to subject" would crop, in `image` pixels. Nil when trimming is off or finds nothing.
    let trimRect: CGRect?

    /// The picture as it is saved: trimmed when that is on.
    var finalImage: CGImage {
        if let trimRect, let cropped = image.cropping(to: trimRect) { return cropped }
        return image
    }
}

// MARK: - Refiner

/// Turns the model's alpha matte into the finished cutout. Pure image processing, no model, so it is fast enough
/// to redraw a preview on every slider move. The same code makes the preview and the saved file, at different sizes.
/// Sizes are relative to the picture's longer side, so a preview and the full-size file look the same.
nonisolated enum MatteRefiner {
    /// - Parameters:
    ///   - original: the upright picture, at the size to render.
    ///   - matte: the model's alpha matte (any size; it is scaled to `original`).
    static func render(original: CGImage, matte: CGImage, settings: BackgroundRemovalSettings) -> RefinedCutout? {
        let w = original.width
        let h = original.height
        guard w > 0, h > 0, matte.width > 0, matte.height > 0 else { return nil }
        let longSide = Double(max(w, h))
        let unit = longSide / 1000

        guard var rgba = rgbaUnpremultiplied(original, width: w, height: h) else { return nil }

        // 1. Stray bits, at the matte's own size (cheap, and the model's size is what it "meant").
        let mw = matte.width
        let mh = matte.height
        guard var small = grayBuffer(from: matte, width: mw, height: mh) else { return nil }
        if settings.removeStrayBits { removeIslands(&small, width: mw, height: mh) }

        // 2. To full size: plain smooth scaling, or guided by the picture itself for finer detail.
        var alpha: [UInt8]
        if settings.highDetailEdges {
            alpha = guidedUpsample(matte: small, mw: mw, mh: mh, rgba: rgba, width: w, height: h)
        } else if mw == w && mh == h {
            alpha = small
        } else {
            guard let smallImage = grayImage(small, width: mw, height: mh),
                  let scaled = grayBuffer(from: smallImage, width: w, height: h) else { return nil }
            alpha = scaled
        }

        // 3. Edge style: squeeze the half-see-through band.
        let k = settings.edgeStyle.contrast
        if k != 1 {
            var lut = [UInt8](repeating: 0, count: 256)
            for i in 0..<256 {
                let v = (Float(i) / 255 - 0.5) * k + 0.5
                lut[i] = UInt8(max(0, min(1, v)) * 255 + 0.5)
            }
            alpha.withUnsafeMutableBufferPointer { a in
                for i in 0..<a.count { a[i] = lut[Int(a[i])] }
            }
        }

        // 4. Shrink or grow.
        let shift = Int((abs(settings.edgeShift) * unit).rounded())
        if shift > 0 {
            alpha = morphology(alpha, width: w, height: h, radius: shift, grow: settings.edgeShift > 0)
        }

        // 5. Feather.
        let feather = Int((settings.feather * unit).rounded())
        if feather > 0 {
            alpha = tentBlur(alpha, width: w, height: h, radius: feather)
        }

        // A picture that already had see-through parts keeps them.
        rgba.withUnsafeBufferPointer { src in
            alpha.withUnsafeMutableBufferPointer { a in
                for i in 0..<a.count where src[i * 4 + 3] < 255 {
                    a[i] = UInt8((Int(a[i]) * Int(src[i * 4 + 3]) + 127) / 255)
                }
            }
        }

        // 6. Colors at the edge, and the new background.
        let needsEstimate = settings.cleanEdgeColors || settings.background == .blur
        let backgroundEstimate = needsEstimate
            ? estimateBackground(original: original, alpha: alpha, width: w, height: h,
                                 blurFraction: settings.background == .blur ? 1.0 / 25 : 1.0 / 40)
            : nil

        composite(rgba: &rgba, alpha: alpha, width: w, height: h, settings: settings, background: backgroundEstimate)

        // 7. Trim.
        var trimRect: CGRect?
        if settings.trimToSubject, let box = boundingBox(alpha, width: w, height: h, threshold: 8) {
            let pad = (max(box.width, box.height) * settings.trimPadding / 100).rounded()
            let padded = box.insetBy(dx: -pad, dy: -pad)
                .intersection(CGRect(x: 0, y: 0, width: w, height: h))
                .integral
            if padded.width >= 1, padded.height >= 1, padded != CGRect(x: 0, y: 0, width: w, height: h) {
                trimRect = padded
            }
        }

        guard let image = makeRGBAImage(rgba, width: w, height: h),
              let mask = grayImage(alpha, width: w, height: h) else { return nil }
        return RefinedCutout(image: image, mask: mask, trimRect: trimRect)
    }

    // MARK: Stray bits

    /// Keeps the large connected areas of the matte (the subject, or several subjects) and clears small
    /// specks and the faint haze around them.
    static func removeIslands(_ alpha: inout [UInt8], width w: Int, height h: Int) {
        let count = w * h
        guard count > 0 else { return }
        var labels = [Int32](repeating: 0, count: count)
        var sizes: [Int] = [0]   // index 0 = background
        var stack: [Int] = []
        stack.reserveCapacity(4096)

        alpha.withUnsafeBufferPointer { a in
            labels.withUnsafeMutableBufferPointer { lab in
                for start in 0..<count where a[start] >= 64 && lab[start] == 0 {
                    let label = Int32(sizes.count)
                    var size = 0
                    lab[start] = label
                    stack.append(start)
                    while let p = stack.popLast() {
                        size += 1
                        let x = p % w
                        let y = p / w
                        if x > 0, a[p - 1] >= 64, lab[p - 1] == 0 { lab[p - 1] = label; stack.append(p - 1) }
                        if x < w - 1, a[p + 1] >= 64, lab[p + 1] == 0 { lab[p + 1] = label; stack.append(p + 1) }
                        if y > 0, a[p - w] >= 64, lab[p - w] == 0 { lab[p - w] = label; stack.append(p - w) }
                        if y < h - 1, a[p + w] >= 64, lab[p + w] == 0 { lab[p + w] = label; stack.append(p + w) }
                    }
                    sizes.append(size)
                }
            }
        }
        guard let largest = sizes.dropFirst().max(), largest > 0 else { return }
        // Anything under 3% of the biggest area is a speck. Two people in one photo both stay.
        let minimum = max(1, largest * 3 / 100)

        var keep = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            let label = Int(labels[i])
            if label > 0 && sizes[label] >= minimum { keep[i] = 255 }
        }
        // The soft fringe right around a kept area stays; anything further away goes.
        let reach = max(2, max(w, h) / 200)
        let near = morphology(keep, width: w, height: h, radius: reach, grow: true)
        alpha.withUnsafeMutableBufferPointer { a in
            for i in 0..<count where near[i] == 0 { a[i] = 0 }
            for i in 0..<count where near[i] != 0 && keep[i] == 0 && labels[i] > 0 { a[i] = 0 }
        }
    }

    // MARK: High-detail edges (fast guided filter)

    /// Scales the matte up using the full-size picture as a guide, so edges follow the real outline (hair, fur)
    /// instead of a blurry enlargement. He & Sun's fast guided filter: fitted at the matte's size, applied at full size.
    static func guidedUpsample(matte: [UInt8], mw: Int, mh: Int,
                               rgba: [UInt8], width w: Int, height h: Int) -> [UInt8] {
        let n = mw * mh
        // The guide at the matte's size: the picture's brightness.
        var guideSmall = [Float](repeating: 0, count: n)
        if let rgbaImage = makeRGBAImage(rgba, width: w, height: h),
           let small = rgbaUnpremultiplied(rgbaImage, width: mw, height: mh) {
            for i in 0..<n {
                guideSmall[i] = luma(small[i * 4], small[i * 4 + 1], small[i * 4 + 2])
            }
        }
        var p = [Float](repeating: 0, count: n)
        for i in 0..<n { p[i] = Float(matte[i]) / 255 }

        let r = 4
        let eps: Float = 5e-4
        let meanI = boxFilter(guideSmall, width: mw, height: mh, radius: r)
        let meanP = boxFilter(p, width: mw, height: mh, radius: r)
        var ip = [Float](repeating: 0, count: n)
        var ii = [Float](repeating: 0, count: n)
        for i in 0..<n {
            ip[i] = guideSmall[i] * p[i]
            ii[i] = guideSmall[i] * guideSmall[i]
        }
        let corrIP = boxFilter(ip, width: mw, height: mh, radius: r)
        let corrII = boxFilter(ii, width: mw, height: mh, radius: r)
        var a = [Float](repeating: 0, count: n)
        var b = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let varI = corrII[i] - meanI[i] * meanI[i]
            let cov = corrIP[i] - meanI[i] * meanP[i]
            a[i] = cov / (varI + eps)
            b[i] = meanP[i] - a[i] * meanI[i]
        }
        let meanA = boxFilter(a, width: mw, height: mh, radius: r)
        let meanB = boxFilter(b, width: mw, height: mh, radius: r)

        // The result may only reshape the edge where the model was unsure. It can't add opacity where the model
        // saw only background nearby (that shows as a haze of old background), or take it away inside the subject.
        let ceiling = morphology(matte, width: mw, height: mh, radius: 2, grow: true)
        let floor = morphology(matte, width: mw, height: mh, radius: 2, grow: false)

        // Apply at full size: q = A·I + B, with A and B scaled up smoothly.
        var out = [UInt8](repeating: 0, count: w * h)
        let sx = Float(mw) / Float(w)
        let sy = Float(mh) / Float(h)
        meanA.withUnsafeBufferPointer { A in
          meanB.withUnsafeBufferPointer { B in
            ceiling.withUnsafeBufferPointer { hi in
              floor.withUnsafeBufferPointer { lo in
                rgba.withUnsafeBufferPointer { src in
                    out.withUnsafeMutableBufferPointer { dst in
                        for y in 0..<h {
                            let fy = max(0, min(Float(mh - 1), (Float(y) + 0.5) * sy - 0.5))
                            let y0 = Int(fy)
                            let y1 = min(y0 + 1, mh - 1)
                            let ty = fy - Float(y0)
                            for x in 0..<w {
                                let fx = max(0, min(Float(mw - 1), (Float(x) + 0.5) * sx - 0.5))
                                let x0 = Int(fx)
                                let x1 = min(x0 + 1, mw - 1)
                                let tx = fx - Float(x0)
                                let i00 = y0 * mw + x0, i01 = y0 * mw + x1
                                let i10 = y1 * mw + x0, i11 = y1 * mw + x1
                                let av = (A[i00] * (1 - tx) + A[i01] * tx) * (1 - ty)
                                    + (A[i10] * (1 - tx) + A[i11] * tx) * ty
                                let bv = (B[i00] * (1 - tx) + B[i01] * tx) * (1 - ty)
                                    + (B[i10] * (1 - tx) + B[i11] * tx) * ty
                                let hv = (Float(hi[i00]) * (1 - tx) + Float(hi[i01]) * tx) * (1 - ty)
                                    + (Float(hi[i10]) * (1 - tx) + Float(hi[i11]) * tx) * ty
                                let lv = (Float(lo[i00]) * (1 - tx) + Float(lo[i01]) * tx) * (1 - ty)
                                    + (Float(lo[i10]) * (1 - tx) + Float(lo[i11]) * tx) * ty
                                let p = (y * w + x) * 4
                                let q = (av * luma(src[p], src[p + 1], src[p + 2]) + bv) * 255
                                dst[y * w + x] = UInt8(max(lv, min(hv, q)) + 0.5)
                            }
                        }
                    }
                }
              }
            }
          }
        }
        return out
    }

    @inline(__always)
    private static func luma(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Float {
        (0.299 * Float(r) + 0.587 * Float(g) + 0.114 * Float(b)) / 255
    }

    /// Mean over a (2r+1)² window, with the window cut off at the borders.
    static func boxFilter(_ src: [Float], width w: Int, height h: Int, radius r: Int) -> [Float] {
        var tmp = [Float](repeating: 0, count: w * h)
        var out = [Float](repeating: 0, count: w * h)
        // Rows.
        for y in 0..<h {
            let row = y * w
            var sum: Float = 0
            for x in 0...min(r, w - 1) { sum += src[row + x] }
            for x in 0..<w {
                let lo = max(0, x - r)
                let hi = min(w - 1, x + r)
                tmp[row + x] = sum / Float(hi - lo + 1)
                if x + r + 1 < w { sum += src[row + x + r + 1] }
                if x - r >= 0 { sum -= src[row + x - r] }
            }
        }
        // Columns.
        for x in 0..<w {
            var sum: Float = 0
            for y in 0...min(r, h - 1) { sum += tmp[y * w + x] }
            for y in 0..<h {
                let lo = max(0, y - r)
                let hi = min(h - 1, y + r)
                out[y * w + x] = sum / Float(hi - lo + 1)
                if y + r + 1 < h { sum += tmp[(y + r + 1) * w + x] }
                if y - r >= 0 { sum -= tmp[(y - r) * w + x] }
            }
        }
        return out
    }

    // MARK: Morphology and blur (vImage)

    static func morphology(_ src: [UInt8], width w: Int, height h: Int, radius: Int, grow: Bool) -> [UInt8] {
        guard radius > 0 else { return src }
        var input = src
        var output = [UInt8](repeating: 0, count: w * h)
        let k = vImagePixelCount(radius * 2 + 1)
        input.withUnsafeMutableBytes { inBytes in
            output.withUnsafeMutableBytes { outBytes in
                var s = vImage_Buffer(data: inBytes.baseAddress, height: vImagePixelCount(h),
                                      width: vImagePixelCount(w), rowBytes: w)
                var d = vImage_Buffer(data: outBytes.baseAddress, height: vImagePixelCount(h),
                                      width: vImagePixelCount(w), rowBytes: w)
                if grow {
                    vImageMax_Planar8(&s, &d, nil, 0, 0, k, k, vImage_Flags(kvImageNoFlags))
                } else {
                    vImageMin_Planar8(&s, &d, nil, 0, 0, k, k, vImage_Flags(kvImageNoFlags))
                }
            }
        }
        return output
    }

    static func tentBlur(_ src: [UInt8], width w: Int, height h: Int, radius: Int) -> [UInt8] {
        guard radius > 0 else { return src }
        var input = src
        var output = [UInt8](repeating: 0, count: w * h)
        let k = UInt32(radius * 2 + 1)
        input.withUnsafeMutableBytes { inBytes in
            output.withUnsafeMutableBytes { outBytes in
                var s = vImage_Buffer(data: inBytes.baseAddress, height: vImagePixelCount(h),
                                      width: vImagePixelCount(w), rowBytes: w)
                var d = vImage_Buffer(data: outBytes.baseAddress, height: vImagePixelCount(h),
                                      width: vImagePixelCount(w), rowBytes: w)
                vImageTentConvolve_Planar8(&s, &d, nil, 0, 0, k, k, 0, vImage_Flags(kvImageEdgeExtend))
            }
        }
        return output
    }

    private static func tentBlurARGB(_ src: inout [UInt8], width w: Int, height h: Int, radius: Int) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: w * h * 4)
        let k = UInt32(radius * 2 + 1)
        src.withUnsafeMutableBytes { inBytes in
            output.withUnsafeMutableBytes { outBytes in
                var s = vImage_Buffer(data: inBytes.baseAddress, height: vImagePixelCount(h),
                                      width: vImagePixelCount(w), rowBytes: w * 4)
                var d = vImage_Buffer(data: outBytes.baseAddress, height: vImagePixelCount(h),
                                      width: vImagePixelCount(w), rowBytes: w * 4)
                vImageTentConvolve_ARGB8888(&s, &d, nil, 0, 0, k, k, nil, vImage_Flags(kvImageEdgeExtend))
            }
        }
        return output
    }

    // MARK: Background estimate

    /// What the background looks like at every pixel, including behind the subject: a blur of the picture that
    /// only takes background pixels into account. Used to take the old background's color out of the edge, and
    /// as the "Blur" background. It is a heavy blur, so it is worked out on a small copy (at most 512 px) and
    /// scaled up, which looks the same and is much faster. Returned as RGBA (4 bytes per pixel) at full size.
    static func estimateBackground(original: CGImage, alpha: [UInt8], width w: Int, height h: Int,
                                   blurFraction: Double) -> [UInt8]? {
        let scale = min(1, 512 / Double(max(w, h)))
        let sw = max(1, Int((Double(w) * scale).rounded()))
        let sh = max(1, Int((Double(h) * scale).rounded()))
        guard let colors = rgbaUnpremultiplied(original, width: sw, height: sh),
              let alphaImage = grayImage(alpha, width: w, height: h),
              let smallAlpha = grayBuffer(from: alphaImage, width: sw, height: sh) else { return nil }
        let radius = max(2, Int(Double(max(sw, sh)) * blurFraction))
        let n = sw * sh

        // Weighted by how much each pixel is background, stored premultiplied by that weight (4 channels:
        // weight, r, g, b), so the blur averages only background colors.
        var weighted = [UInt8](repeating: 0, count: n * 4)
        var plain = [UInt8](repeating: 255, count: n * 4)
        for i in 0..<n {
            let wgt = 255 - Int(smallAlpha[i])
            weighted[i * 4] = UInt8(wgt)
            for c in 0..<3 {
                let v = Int(colors[i * 4 + c])
                weighted[i * 4 + 1 + c] = UInt8((v * wgt + 127) / 255)
                plain[i * 4 + 1 + c] = UInt8(v)
            }
        }
        let blurredWeighted = tentBlurARGB(&weighted, width: sw, height: sh, radius: radius)
        let blurredPlain = tentBlurARGB(&plain, width: sw, height: sh, radius: radius)

        var small = [UInt8](repeating: 255, count: n * 4)
        for i in 0..<n {
            let wgt = Float(blurredWeighted[i * 4])
            // Deep inside a big subject there is no background nearby; fall back to a plain blur there.
            let t = min(1, wgt / 48)
            for c in 0..<3 {
                let fromBackground = wgt > 0 ? min(255, Float(blurredWeighted[i * 4 + 1 + c]) * 255 / wgt) : 0
                let fromPicture = Float(blurredPlain[i * 4 + 1 + c])
                small[i * 4 + c] = UInt8(max(0, min(255, fromBackground * t + fromPicture * (1 - t))) + 0.5)
            }
        }
        guard let smallImage = makeRGBAImage(small, width: sw, height: sh) else { return nil }
        return rgbaUnpremultiplied(smallImage, width: w, height: h)
    }

    // MARK: Composite

    private static func composite(rgba: inout [UInt8], alpha: [UInt8], width w: Int, height h: Int,
                                  settings: BackgroundRemovalSettings, background: [UInt8]?) {
        let n = w * h
        let clean = settings.cleanEdgeColors && background != nil
        let fill: (Float, Float, Float)? = {
            switch settings.background {
            case .transparent, .blur: return nil
            case .white: return (255, 255, 255)
            case .color: return (Float(settings.color.red * 255), Float(settings.color.green * 255),
                                 Float(settings.color.blue * 255))
            }
        }()
        let blurFill = settings.background == .blur

        let bgArray = background ?? []
        rgba.withUnsafeMutableBufferPointer { px in
            alpha.withUnsafeBufferPointer { a in
              bgArray.withUnsafeBufferPointer { bg in
                for i in 0..<n {
                    let alphaValue = a[i]
                    let af = Float(alphaValue) / 255
                    var r = Float(px[i * 4]), g = Float(px[i * 4 + 1]), b = Float(px[i * 4 + 2])

                    // Foreground color: the observed color minus the background's share of it.
                    if clean, alphaValue > 0, alphaValue < 250 {
                        let div = max(af, 0.2)
                        let br = Float(bg[i * 4]), bgG = Float(bg[i * 4 + 1]), bb = Float(bg[i * 4 + 2])
                        r = max(0, min(255, (r - (1 - af) * br) / div))
                        g = max(0, min(255, (g - (1 - af) * bgG) / div))
                        b = max(0, min(255, (b - (1 - af) * bb) / div))
                    }

                    if let fill {
                        px[i * 4] = UInt8(r * af + fill.0 * (1 - af) + 0.5)
                        px[i * 4 + 1] = UInt8(g * af + fill.1 * (1 - af) + 0.5)
                        px[i * 4 + 2] = UInt8(b * af + fill.2 * (1 - af) + 0.5)
                        px[i * 4 + 3] = 255
                    } else if blurFill, !bg.isEmpty {
                        px[i * 4] = UInt8(r * af + Float(bg[i * 4]) * (1 - af) + 0.5)
                        px[i * 4 + 1] = UInt8(g * af + Float(bg[i * 4 + 1]) * (1 - af) + 0.5)
                        px[i * 4 + 2] = UInt8(b * af + Float(bg[i * 4 + 2]) * (1 - af) + 0.5)
                        px[i * 4 + 3] = 255
                    } else {
                        px[i * 4] = UInt8(r + 0.5)
                        px[i * 4 + 1] = UInt8(g + 0.5)
                        px[i * 4 + 2] = UInt8(b + 0.5)
                        px[i * 4 + 3] = alphaValue
                    }
                }
              }
            }
        }
    }

    // MARK: Trim

    static func boundingBox(_ alpha: [UInt8], width w: Int, height h: Int, threshold: UInt8) -> CGRect? {
        var minX = w, minY = h, maxX = -1, maxY = -1
        alpha.withUnsafeBufferPointer { a in
            for y in 0..<h {
                let row = y * w
                for x in 0..<w where a[row + x] > threshold {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    // MARK: Buffers

    /// RGBA, 8 bits per channel, NOT premultiplied (colors of see-through pixels are restored).
    static func rgbaUnpremultiplied(_ image: CGImage, width w: Int, height h: Int) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buffer.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        for i in 0..<(w * h) {
            let a = Int(buffer[i * 4 + 3])
            if a > 0 && a < 255 {
                for c in 0..<3 { buffer[i * 4 + c] = UInt8(min(255, (Int(buffer[i * 4 + c]) * 255 + a / 2) / a)) }
            }
        }
        return buffer
    }

    static func grayBuffer(from image: CGImage, width w: Int, height h: Int) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: w * h)
        let ok = buffer.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buffer : nil
    }

    static func grayImage(_ pixels: [UInt8], width w: Int, height h: Int) -> CGImage? {
        guard w > 0, h > 0, pixels.count >= w * h,
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func makeRGBAImage(_ pixels: [UInt8], width w: Int, height h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - Matte cache

/// The model's matte per picture, so changing a setting, picking another file or running again never runs the
/// model twice for the same picture. Kept in memory and as small grayscale PNGs in the temporary folder
/// (removed at the next launch). A picture that changed on disk gets a new entry.
nonisolated final class MatteCache: @unchecked Sendable {
    static let shared = MatteCache()

    private let memory = NSCache<NSString, CGImage>()
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Ringan-mattes", isDirectory: true)

    private init() {
        memory.countLimit = 40
    }

    func key(for url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
            return nil
        }
        let stamp = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        let raw = "v2|\(url.standardizedFileURL.path)|\(stamp)|\(values.fileSize ?? 0)"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func matte(for url: URL) -> CGImage? {
        guard let key = key(for: url) else { return nil }
        if let cached = memory.object(forKey: key as NSString) { return cached }
        let file = folder.appendingPathComponent(key + ".png")
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    func store(_ matte: CGImage, for url: URL) {
        guard let key = key(for: url) else { return }
        memory.setObject(matte, forKey: key as NSString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(key + ".png")
        guard let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, matte, nil)
        CGImageDestinationFinalize(dest)
    }
}
