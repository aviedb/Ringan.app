import Foundation
import CoreGraphics

// MARK: - What we know about a video (from ffprobe)

nonisolated struct VideoInfo: Equatable {
    var duration: Double
    /// Width and height as the video is DISPLAYED (a phone video stored sideways is swapped).
    var width: Int
    var height: Int
    var fps: Double
    var videoCodec: String
    var audioCodec: String?
    var pixelFormat: String
    var bitRate: Int64
    var isHDR: Bool

    var hasAudio: Bool { audioCodec != nil }

    /// "H.264" instead of ffmpeg's "h264".
    var codecTitle: String {
        switch videoCodec {
        case "h264": return "H.264"
        case "mpeg4": return "MPEG-4"
        case "prores": return "ProRes"
        default: return videoCodec.uppercased()
        }
    }
    var isTenBit: Bool { pixelFormat.contains("10") || pixelFormat.contains("12") }
}

nonisolated struct TimeRange {
    var start: Double
    var end: Double
}

// MARK: - Actions

nonisolated enum VideoAction: String, CaseIterable, Identifiable {
    case optimize, compress, downscale, convert, edit, frame

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optimize: return "Smart optimize"
        case .compress: return "Compress to size"
        case .downscale: return "Downscale"
        case .convert: return "Convert format"
        case .edit: return "Edit"
        case .frame: return "Export frame"
        }
    }

    var subtitle: String {
        switch self {
        case .optimize: return "Make videos much smaller while they look about the same."
        case .compress: return "Get each video under a size you choose, like 25\u{00A0}MB."
        case .downscale: return "Lower the resolution or frame rate, such as 4K to 1080p."
        case .convert: return "Change the format, make a GIF, or save only the sound."
        case .edit: return "Trim, cut, reorder and join clips into one video."
        case .frame: return "Save moments from your videos as images."
        }
    }

    var symbol: String {
        switch self {
        case .optimize: return "wand.and.stars"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .downscale: return "arrow.down.right.square"
        case .convert: return "arrow.triangle.2.circlepath"
        case .edit: return "scissors"
        case .frame: return "camera.viewfinder"
        }
    }

    var verb: String {
        switch self {
        case .optimize: return "Optimize"
        case .compress: return "Compress"
        case .downscale: return "Downscale"
        case .convert: return "Convert"
        case .edit: return "Export"
        case .frame: return "Export frames from"
        }
    }
}

// MARK: - Codecs and quality

nonisolated enum VideoCodec: String, CaseIterable, Identifiable, Codable {
    case h264 = "H.264"
    case hevc = "HEVC (H.265)"

    var id: String { rawValue }
}

nonisolated enum VideoQuality: String, CaseIterable, Identifiable, Codable {
    case high = "High quality"
    case balanced = "Balanced"
    case small = "Smaller file"

    var id: String { rawValue }

    /// What to expect, under the choices.
    var note: String {
        switch self {
        case .high: return "Hard to tell from the original."
        case .balanced: return "Looks about the same on most screens."
        case .small: return "Fine details get softer."
        }
    }

    /// x264 / x265 constant rate factor. Lower means better quality and a bigger file.
    func crf(for codec: VideoCodec) -> Int {
        switch (codec, self) {
        case (.h264, .high): return 20
        case (.h264, .balanced): return 23
        case (.h264, .small): return 28
        case (.hevc, .high): return 24
        case (.hevc, .balanced): return 28
        case (.hevc, .small): return 32
        }
    }

    var vp9CRF: Int {
        switch self {
        case .high: return 28
        case .balanced: return 32
        case .small: return 38
        }
    }

    var mpeg4Scale: Int {
        switch self {
        case .high: return 3
        case .balanced: return 5
        case .small: return 8
        }
    }

    var webpQuality: Int {
        switch self {
        case .high: return 85
        case .balanced: return 70
        case .small: return 50
        }
    }

    var mp3VBR: Int {
        switch self {
        case .high: return 0
        case .balanced: return 2
        case .small: return 5
        }
    }

    var aacBitrate: String {
        switch self {
        case .high: return "256k"
        case .balanced: return "192k"
        case .small: return "128k"
        }
    }

    var opusBitrate: String {
        switch self {
        case .high: return "160k"
        case .balanced: return "128k"
        case .small: return "80k"
        }
    }
}

nonisolated enum EncodeSpeed: String, CaseIterable, Identifiable, Codable {
    case fast = "Fast"
    case balanced = "Balanced"
    case slow = "Slower, smaller"

    var id: String { rawValue }

    var preset: String {
        switch self {
        case .fast: return "veryfast"
        case .balanced: return "medium"
        case .slow: return "slow"
        }
    }
}

// MARK: - Output formats for Convert

nonisolated enum VideoFormat: String, CaseIterable, Identifiable, Codable {
    case mp4H264, mp4HEVC, mov, mkv, webm, avi, gif, webp, mp3, m4a, wav, flac, opus

    var id: String { rawValue }

    enum Group: String {
        case video = "Video"
        case animated = "Animated image"
        case audio = "Audio only"
    }

    var group: Group {
        switch self {
        case .mp4H264, .mp4HEVC, .mov, .mkv, .webm, .avi: return .video
        case .gif, .webp: return .animated
        case .mp3, .m4a, .wav, .flac, .opus: return .audio
        }
    }

    var title: String {
        switch self {
        case .mp4H264: return "MP4 (H.264)"
        case .mp4HEVC: return "MP4 (HEVC)"
        case .mov: return "MOV"
        case .mkv: return "MKV"
        case .webm: return "WebM"
        case .avi: return "AVI"
        case .gif: return "GIF"
        case .webp: return "Animated WebP"
        case .mp3: return "MP3"
        case .m4a: return "M4A (AAC)"
        case .wav: return "WAV"
        case .flac: return "FLAC"
        case .opus: return "Opus"
        }
    }

    var ext: String {
        switch self {
        case .mp4H264, .mp4HEVC: return "mp4"
        case .mov: return "mov"
        case .mkv: return "mkv"
        case .webm: return "webm"
        case .avi: return "avi"
        case .gif: return "gif"
        case .webp: return "webp"
        case .mp3: return "mp3"
        case .m4a: return "m4a"
        case .wav: return "wav"
        case .flac: return "flac"
        case .opus: return "opus"
        }
    }

    /// ffmpeg encoders this format needs when the streams are re-encoded.
    var requiredEncoders: [String] {
        switch self {
        case .mp4H264, .mov, .mkv: return ["libx264", "aac"]
        case .mp4HEVC: return ["libx265", "aac"]
        case .webm: return ["libvpx-vp9", "libopus"]
        case .avi: return ["mpeg4", "libmp3lame"]
        case .gif: return []
        case .webp: return ["libwebp"]
        case .mp3: return ["libmp3lame"]
        case .m4a: return ["aac"]
        case .wav: return ["pcm_s16le"]
        case .flac: return ["flac"]
        case .opus: return ["libopus"]
        }
    }

    /// Containers that can copy the streams without re-encoding.
    var supportsRemux: Bool {
        switch self {
        case .mp4H264, .mp4HEVC, .mov, .mkv: return true
        default: return false
        }
    }

    var usesQuality: Bool {
        switch self {
        case .wav, .flac, .gif: return false
        default: return true
        }
    }
}

// MARK: - Settings

nonisolated struct VideoOptimizeSettings: Codable {
    var codec: VideoCodec = .h264
    var quality: VideoQuality = .balanced
    var speed: EncodeSpeed = .balanced
    var stripMetadata = true
}

nonisolated struct VideoCompressSettings: Codable {
    var amount: Double = 25
    var unit: SizeUnit = .mb
    var codec: VideoCodec = .h264
    var speed: EncodeSpeed = .balanced
    /// Lower the resolution when the size is too small for the current one to look good.
    var allowDownscale = true
    var stripMetadata = true

    var targetBytes: Int64 {
        guard amount.isFinite, amount > 0 else { return 0 }
        return Int64(amount * Double(unit.bytes))
    }
}

nonisolated struct VideoDownscaleSettings: Codable {
    var height = 720
    var useCustom = false
    var customHeight: Double = 720
    var shrinkOnly = true
    /// 0 keeps the original frame rate.
    var fpsCap = 0
    var codec: VideoCodec = .h264
    var quality: VideoQuality = .balanced
    var stripMetadata = true

    var resolvedHeight: Int {
        let value = useCustom ? Int(customHeight) : height
        return max(16, value - value % 2)      // video heights must be even
    }
}

nonisolated struct VideoConvertSettings: Codable {
    var format: VideoFormat = .mp4H264
    var quality: VideoQuality = .balanced
    var speed: EncodeSpeed = .balanced
    /// Copy the streams instead of re-encoding (instant, no quality loss) when the container allows it.
    var remux = false
    var gifFPS = 12
    /// 0 keeps the original width.
    var gifWidth = 480
}

nonisolated struct FrameSettings: Codable {
    /// How many frames "Add Evenly Spaced" adds.
    var count = 6
}

nonisolated struct VideoProcessorSettings {
    var optimize = VideoOptimizeSettings()
    var compress = VideoCompressSettings()
    var downscale = VideoDownscaleSettings()
    var convert = VideoConvertSettings()
    /// The image format for exported frames (same options as the image Convert tool).
    var frameFormat = ConvertSettings(target: "png", useOther: false, otherExtension: "", quality: 90)
}

// MARK: - Edit: clips on a timeline

/// One piece of the edit: a stretch of a source video. Splitting or duplicating makes more clips from one source.
nonisolated struct VideoClip: Identifiable, Equatable {
    let id: UUID
    /// The video in the list this clip comes from.
    let sourceID: UUID
    let url: URL
    let info: VideoInfo
    /// The part of the source to keep, in seconds.
    var start: Double
    var end: Double

    init(id: UUID = UUID(), sourceID: UUID, url: URL, info: VideoInfo, start: Double, end: Double) {
        self.id = id
        self.sourceID = sourceID
        self.url = url
        self.info = info
        self.start = start
        self.end = end
    }

    var length: Double { max(0, end - start) }
    var sourceDuration: Double { info.duration }
    var displaySize: CGSize { CGSize(width: info.width, height: info.height) }
    var isTrimmed: Bool { start > 0.01 || end < sourceDuration - 0.01 }

    static func == (a: VideoClip, b: VideoClip) -> Bool {
        a.id == b.id && a.start == b.start && a.end == b.end && a.url == b.url
    }
}

/// Clips shorter than this can't be made by trimming or splitting.
nonisolated let minimumClipLength = 0.1

nonisolated enum EditMode: String, CaseIterable, Identifiable, Codable {
    case precise = "Precise (re-encodes)"
    case fast = "Fast (no re-encode)"

    var id: String { rawValue }
}

/// The size of the finished video.
nonisolated enum EditSize: Codable, Hashable {
    case firstClip
    case largestClip
    case height(Int)
}

/// What happens to a clip whose shape differs from the finished video's.
nonisolated enum EditFit: String, CaseIterable, Identifiable, Codable {
    case fit = "Fit, with black bars"
    case fill = "Crop to fill"

    var id: String { rawValue }
}

nonisolated enum EditContainer: String, CaseIterable, Identifiable, Codable {
    case mp4 = "MP4"
    case mov = "MOV"
    case mkv = "MKV"

    var id: String { rawValue }
    var ext: String { rawValue.lowercased() }
}

nonisolated struct VideoEditSettings: Codable, Equatable {
    var mode: EditMode = .precise
    var size: EditSize = .firstClip
    var fit: EditFit = .fit
    /// 0 uses the first clip's frame rate.
    var fps = 0
    var codec: VideoCodec = .h264
    var container: EditContainer = .mp4
    var quality: VideoQuality = .high
    var speed: EncodeSpeed = .balanced
    var keepAudio = true

    /// The finished video's size in pixels (always even), from the clips' displayed sizes.
    func outputSize(for clips: [VideoClip]) -> CGSize {
        guard let first = clips.first else { return CGSize(width: 1280, height: 720) }
        var base = first.displaySize
        if case .largestClip = size {
            base = clips.map(\.displaySize).max { $0.width * $0.height < $1.width * $1.height } ?? base
        }
        guard base.width > 0, base.height > 0 else { return CGSize(width: 1280, height: 720) }
        var width = base.width
        var height = base.height
        if case .height(let target) = size {
            width = base.width * Double(target) / base.height
            height = Double(target)
        }
        func even(_ value: Double) -> Double { max(2, (value / 2).rounded() * 2) }
        return CGSize(width: even(width), height: even(height))
    }

    /// The finished video's frame rate.
    func outputFPS(for clips: [VideoClip]) -> Double {
        if fps > 0 { return Double(fps) }
        let first = clips.first?.info.fps ?? 30
        return first.isFinite && first > 1 ? min(first, 120) : 30
    }
}
