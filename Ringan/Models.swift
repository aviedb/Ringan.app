import Foundation
import AppKit

// MARK: - Dropped images

nonisolated enum ItemStatus {
    case idle
    case running(String)
    /// `inBytes` is 0 when the result is something new (icons, video frames, PDF pages) and not a version of the
    /// original, so comparing their sizes would mean nothing. The note then says what was made: "39 files".
    case done(output: URL, inBytes: Int64, outBytes: Int64, note: String)
    case skipped(String)
    /// `details` is what the tool itself printed, for Copy details.
    case failed(String, details: String? = nil)
}

struct ImageItem: Identifiable {
    let id = UUID()
    let url: URL
    let byteSize: Int64
    var kind: MediaKind = .image
    /// Filled in for videos once ffprobe has read them.
    var video: VideoInfo? = nil
    /// 0...1 while a video is being encoded.
    var progress: Double? = nil
    /// Pixel size AFTER auto-orient (what magick will see when cropping). For a video: its displayed size.
    var pixelSize: CGSize? = nil
    var thumbnail: NSImage? = nil
    /// What is stored in an image besides the picture. nil until it has been read.
    var metadata: PhotoMetadata? = nil
    /// After Remove metadata: what is still in the new file. That should be nothing, and this is how it's checked.
    var metadataLeft: PhotoMetadata? = nil
    /// A PDF that asks for a password. Known as soon as it's added, so it isn't a surprise during a run.
    var needsPassword = false
    var status: ItemStatus = .idle
    /// For a result the user continued with: the folder of the file it was made from. The result itself lives in a
    /// temporary folder, so "Save next to the original" means this folder.
    var originalFolder: URL? = nil
    /// The user continued with this result before saving it, so the temporary folder holds the only copy.
    var isUnsavedResult = false
    /// How much of this file's saved space is already in the total, so copying and then saving it, or running it again,
    /// doesn't count twice.
    var countedSaving: Int64 = 0
    /// For a result the user continued with: the space the runs before this one saved.
    var earlierSaving: Int64 = 0
    /// Set when this file's result is a merged PDF or joined video. It's kept with this file, but isn't a version of
    /// it, so it has a row of its own in the list. nil for every other result.
    var joinedResult: JoinedResult? = nil

    var name: String { url.lastPathComponent }

    /// What this file's own row shows.
    var ownStatus: ItemStatus {
        if joinedResult != nil, case .done = status { return .idle }
        return status
    }

    /// Icons come as a folder, so there is no single picture to look at or edit further.
    var resultIsFolder: Bool { kind == .image && status.isNewFiles }
}

/// One new file made from several in the list.
struct JoinedResult: Equatable {
    /// "New PDF" or "New video".
    let title: String
    /// "9 pages" or "0:12".
    let detail: String
    /// How many files went in.
    let sources: Int
}

nonisolated extension ItemStatus {
    /// "48 MB → 6 MB", or "39 files, 1.1 MB" when there is nothing to compare with. nil until it's done.
    var sizeText: String? {
        guard case .done(_, let inBytes, let outBytes, let note) = self else { return nil }
        if inBytes > 0 { return "\(formatBytes(inBytes)) → \(formatBytes(outBytes))" }
        return note.isEmpty ? formatBytes(outBytes) : "\(note), \(formatBytes(outBytes))"
    }

    /// Compress to size couldn't get this file under the target. The note says so, wherever it's shown.
    static let overTargetNote = "over the target"
    var isOverTarget: Bool {
        if case .done(_, _, _, let note) = self { return note.hasSuffix(Self.overTargetNote) }
        return false
    }

    /// The result is something new (icons, frames, pages), so there is nothing to compare with the original.
    var isNewFiles: Bool {
        if case .done(_, let inBytes, _, _) = self { return inBytes == 0 }
        return false
    }
}

// MARK: - Actions

nonisolated enum ImageAction: String, CaseIterable, Identifiable {
    case optimize, compress, convert, crop, resize, rotate, metadata, removeBackground, beautify, icons

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optimize: return "Smart optimize"
        case .compress: return "Compress to size"
        case .convert: return "Convert format"
        case .crop: return "Crop"
        case .resize: return "Resize"
        case .rotate: return "Rotate & flip"
        case .metadata: return "Remove metadata"
        case .removeBackground: return "Remove background"
        case .beautify: return "Beautify screenshot"
        case .icons: return "Create icons"
        }
    }

    var subtitle: String {
        switch self {
        case .optimize: return "Make files smaller without changing their size in pixels."
        case .compress: return "Get each image under a size you choose, like 200\u{00A0}KB."
        case .convert: return "Turn images into JPG, PNG, WebP, HEIC and more."
        case .crop: return "Keep only the part you want, freely or at a ratio such as 16:9."
        case .resize: return "Set an exact size in pixels, or scale by percent."
        case .rotate: return "Turn images upright, or mirror them."
        case .metadata: return "Remove the location, date and camera details before sharing."
        case .removeBackground: return "Cut out the subject and keep a transparent background. Runs on your Mac."
        case .beautify: return "Round the corners, add a soft shadow and set it on a background."
        case .icons: return "Make a favicon and app icons from one image."
        }
    }

    var symbol: String {
        switch self {
        case .optimize: return "wand.and.stars"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .convert: return "arrow.triangle.2.circlepath"
        case .crop: return "crop"
        case .resize: return "arrow.up.left.and.arrow.down.right"
        case .rotate: return "rotate.right"
        case .metadata: return "location.slash"
        case .removeBackground: return "person.and.background.dotted"
        case .beautify: return "sparkles.rectangle.stack"
        case .icons: return "app.dashed"
        }
    }

    /// Button verb, e.g. "Crop 3 Images".
    var verb: String {
        switch self {
        case .optimize: return "Optimize"
        case .compress: return "Compress"
        case .convert: return "Convert"
        case .crop: return "Crop"
        case .resize: return "Resize"
        case .rotate: return "Apply to"
        case .metadata: return "Remove Metadata from"
        case .removeBackground: return "Remove Background from"
        case .beautify: return "Beautify"
        case .icons: return "Create Icons from"
        }
    }

    /// Appended to the output file name.
    var suffix: String {
        switch self {
        case .optimize: return "_optimized"
        case .compress: return "_compressed"
        case .convert: return ""
        case .crop: return "_cropped"
        case .resize: return "_resized"
        case .rotate: return "_rotated"
        case .metadata: return "_clean"
        case .removeBackground: return "_nobg"
        case .beautify: return "_beautified"
        case .icons: return "_icons"
        }
    }
}

// MARK: - Settings (Codable so watched-folder rules can be saved)

nonisolated enum SizeUnit: String, CaseIterable, Identifiable, Codable {
    case kb = "KB"
    case mb = "MB"

    var id: String { rawValue }
    /// Decimal (like Finder). Staying under N*1000 bytes also satisfies sites that count 1024.
    var bytes: Int64 { self == .kb ? 1_000 : 1_000_000 }
}

nonisolated enum CompressFormat: String, CaseIterable, Identifiable, Codable {
    case keep = "Same as original"
    case jpg = "JPG"
    case webp = "WebP"

    var id: String { rawValue }
}

nonisolated struct CompressSettings: Codable {
    var amount: Double = 200
    var unit: SizeUnit = .kb
    var format: CompressFormat = .keep
    var stripMetadata = true

    var targetBytes: Int64 {
        guard amount.isFinite, amount > 0 else { return 0 }
        return Int64(amount * Double(unit.bytes))
    }
}

nonisolated struct ConvertSettings: Codable {
    var target = "jpg"
    var useOther = false
    var otherExtension = ""
    var quality: Double = 90

    var resolvedExtension: String {
        let raw = useOther ? otherExtension : target
        return raw
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            .lowercased()
    }
}

nonisolated enum ResizeMode: String, CaseIterable, Identifiable, Codable {
    case pixels = "Pixels"
    case percent = "Percent"

    var id: String { rawValue }
}

nonisolated struct ResizeSettings: Codable {
    var mode: ResizeMode = .pixels
    var width: Double = 1920
    var height: Double = 0
    var percent: Double = 50
    var keepAspect = true
    var shrinkOnly = true
}

/// One button in Rotate & flip.
nonisolated enum RotateOperation: String, CaseIterable, Identifiable {
    case rotateLeft = "Rotate left"
    case rotateRight = "Rotate right"
    case flipHorizontal = "Flip horizontal"
    case flipVertical = "Flip vertical"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .rotateLeft: return "rotate.left"
        case .rotateRight: return "rotate.right"
        case .flipHorizontal: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .flipVertical: return "arrow.up.and.down.righttriangle.up.righttriangle.down"
        }
    }
}

/// What the Rotate & flip buttons have added up to so far. Every press changes this, and the preview and the
/// final result both follow it. The picture is rotated first, then mirrored left-right if `mirrored` is on.
nonisolated struct RotateSettings: Equatable {
    /// Clockwise degrees, always a multiple of 90. It keeps counting up or down (it is not wrapped to 0...360),
    /// so the preview always turns the short way round.
    var angle = 0
    var mirrored = false

    /// The angle as 0, 90, 180 or 270.
    var normalizedAngle: Int { ((angle % 360) + 360) % 360 }

    var isUnchanged: Bool { normalizedAngle == 0 && !mirrored }

    /// Adds one button press. The buttons act on what is on screen, so after a mirror a "rotate right"
    /// still turns the picture clockwise as you see it.
    mutating func apply(_ operation: RotateOperation) {
        switch operation {
        case .rotateRight: angle += mirrored ? -90 : 90
        case .rotateLeft: angle += mirrored ? 90 : -90
        case .flipHorizontal: mirrored.toggle()
        case .flipVertical:
            // Flipping top-bottom is the same as mirroring left-right and turning 180°.
            mirrored.toggle()
            angle += 180
        }
    }

    /// Back to the original, turning the short way round.
    mutating func reset() {
        let turn = normalizedAngle
        angle += turn <= 180 ? -turn : 360 - turn
        mirrored = false
    }

    /// magick: `-rotate` is clockwise for positive degrees, and `-flop` mirrors left-right.
    var arguments: [String] {
        var result: [String] = []
        if normalizedAngle != 0 { result += ["-rotate", String(normalizedAngle)] }
        if mirrored { result.append("-flop") }
        return result
    }

    /// A sentence for the panel, such as "Rotated 90° right, flipped left to right".
    var summary: String {
        if isUnchanged { return "This image isn't changed." }
        // The same thing in the words of the button that does it.
        if mirrored, normalizedAngle == 180 { return "Flipped top to bottom" }
        var parts: [String] = []
        switch normalizedAngle {
        case 90: parts.append("Rotated 90° right")
        case 180: parts.append("Rotated 180°")
        case 270: parts.append("Rotated 90° left")
        default: break
        }
        if mirrored { parts.append(parts.isEmpty ? "Flipped left to right" : "flipped left to right") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Crop settings

nonisolated enum CropRatioKind: String, CaseIterable, Identifiable, Codable {
    case free = "Free"
    case original = "Original"
    case square = "1:1"
    case r43 = "4:3"
    case r32 = "3:2"
    case r169 = "16:9"
    case r45 = "4:5"
    case custom = "Custom"

    var id: String { rawValue }

    /// width / height of the fixed presets.
    var fixedRatio: CGFloat? {
        switch self {
        case .square: return 1
        case .r43: return 4.0 / 3.0
        case .r32: return 3.0 / 2.0
        case .r169: return 16.0 / 9.0
        case .r45: return 4.0 / 5.0
        default: return nil
        }
    }
}

/// What every photo shares, remembered between launches. The ratio itself belongs to each photo, see `CropRatio`.
nonisolated struct CropSettings: Codable {
    /// The numbers typed last, for the next photo that gets a custom ratio.
    var customWidth: Double = 1
    var customHeight: Double = 1
    /// Space kept around the content when trimming, as a percent of the content's longer side.
    var trimPadding: Double = 0

    static let paddingRange: ClosedRange<Double> = 0...20

    init() {}

    // Settings saved by an older version may lack newer keys, so every key is optional when reading.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CropSettings()
        customWidth = try c.decodeIfPresent(Double.self, forKey: .customWidth) ?? d.customWidth
        customHeight = try c.decodeIfPresent(Double.self, forKey: .customHeight) ?? d.customHeight
        trimPadding = try c.decodeIfPresent(Double.self, forKey: .trimPadding) ?? d.trimPadding
    }
}

/// The ratio one photo's crop keeps.
nonisolated struct CropRatio: Equatable {
    var kind: CropRatioKind = .free
    /// Flip between landscape and portrait (3:2 <-> 2:3).
    var swapped = false
    var customWidth: Double = 1
    var customHeight: Double = 1

    /// width / height the crop must keep, or nil for a free crop.
    func ratio(imageSize: CGSize?) -> CGFloat? {
        var value: CGFloat?
        switch kind {
        case .free:
            return nil
        case .original:
            if let size = imageSize, size.height > 0 { value = size.width / size.height }
        case .custom:
            if customWidth > 0, customHeight > 0 { value = CGFloat(customWidth / customHeight) }
        default:
            value = kind.fixedRatio
        }
        guard var ratio = value, ratio > 0, ratio.isFinite else { return nil }
        if swapped { ratio = 1 / ratio }
        return ratio
    }
}
