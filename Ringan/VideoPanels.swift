import SwiftUI
import AppKit

private let secondsFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2)).grouping(.never)
private let wholeFormat = FloatingPointFormatStyle<Double>.number.grouping(.never)

// MARK: - Main video panel

struct VideoMainPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            if !workspace.ffmpegAvailable {
                FFmpegMissingBanner()
                    .padding(12)
            }
            if let action = workspace.videoAction {
                panel(for: action)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ActionStartView<VideoAction>(heading: heading) { workspace.chooseVideo($0) } note: { action in
                    if workspace.videoCount > 1 && action == .frame { return "Works on the selected video" }
                    if workspace.videoCount > 1 && action == .edit { return "Joins all \(workspace.videoCount) videos" }
                    return nil
                }
            }
        }
    }

    private var heading: String {
        workspace.videoCount == 1 ? "What would you like to do with this video?"
                                  : "What would you like to do with \(workspace.videoCount) videos?"
    }

    @ViewBuilder
    private func panel(for action: VideoAction) -> some View {
        switch action {
        case .optimize: VideoOptimizePanel()
        case .compress: VideoCompressPanel()
        case .downscale: VideoDownscalePanel()
        case .convert: VideoConvertPanel()
        case .edit: VideoEditPanel()
        case .frame: VideoFramePanel()
        }
    }
}

private struct FFmpegMissingBanner: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        CalloutBanner(symbol: "exclamationmark.triangle.fill",
                      title: "ffmpeg isn't installed",
                      message: "Video tools use ffmpeg. Install it once in Terminal:",
                      command: "brew install ffmpeg") {
            Button("Check Again") { workspace.refreshVideoTools() }
        }
    }
}

struct VideoActionHeader: View {
    let action: VideoAction

    var body: some View {
        InspectorHeader(symbol: action.symbol, title: action.title, subtitle: action.subtitle, tint: action.tint)
    }
}

// MARK: - Shared option pickers

struct VideoCodecPicker: View {
    @Binding var codec: VideoCodec

    var body: some View {
        InspectorSection(title: "Format") {
            Picker("Format", selection: $codec) {
                ForEach(VideoCodec.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            InspectorNote(codec == .h264
                          ? "H.264 plays on practically every device and website."
                          : "HEVC is usually smaller at the same quality, but older devices and some websites can't play it.")
        }
    }
}

struct VideoQualityPicker: View {
    @Binding var quality: VideoQuality
    let codec: VideoCodec

    var body: some View {
        InspectorSection(title: "Quality") {
            Picker("Quality", selection: $quality) {
                ForEach(VideoQuality.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            InspectorNote("\(codec.rawValue) CRF \(quality.crf(for: codec)). A lower number keeps more detail and makes a bigger file.")
        }
    }
}

struct VideoSpeedPicker: View {
    @Binding var speed: EncodeSpeed

    var body: some View {
        InspectorSection(title: "Encoding speed") {
            Picker("Encoding speed", selection: $speed) {
                ForEach(EncodeSpeed.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            InspectorNote("Slower encoding squeezes out a smaller file at the same quality.")
        }
    }
}

// MARK: - Smart optimize

struct VideoOptimizePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout {
            VideoCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                VideoActionHeader(action: .optimize)
                VideoCodecPicker(codec: $workspace.videoOptimize.codec)
                VideoQualityPicker(quality: $workspace.videoOptimize.quality, codec: workspace.videoOptimize.codec)
                VideoSpeedPicker(speed: $workspace.videoOptimize.speed)
                Toggle("Remove metadata (location, device and chapters)", isOn: $workspace.videoOptimize.stripMetadata)
                InspectorDetails(title: "Good to know") {
                    Text("The resolution never changes. AAC audio is copied untouched, and the result is an MP4.")
                    Text("If re-encoding wouldn't make a video smaller, it's left alone.")
                }
            }
        }
    }
}

// MARK: - Compress to size

struct VideoCompressPanel: View {
    @EnvironmentObject private var workspace: Workspace

    private let presets: [(String, Double)] = [("8 MB", 8), ("10 MB", 10), ("16 MB", 16), ("25 MB", 25), ("50 MB", 50), ("100 MB", 100)]

    var body: some View {
        ActionLayout {
            VideoCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                VideoActionHeader(action: .compress)

                InspectorSection(title: "Make each video under") {
                    HStack(spacing: 8) {
                        TextField("Size", value: $workspace.videoCompress.amount, format: wholeFormat)
                            .frame(width: 80)
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.roundedBorder)
                        Picker("Unit", selection: $workspace.videoCompress.unit) {
                            ForEach(SizeUnit.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 100)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                        ForEach(presets, id: \.0) { preset in
                            ChipButton(label: preset.0,
                                       selected: workspace.videoCompress.amount == preset.1 && workspace.videoCompress.unit == .mb) {
                                workspace.videoCompress.amount = preset.1
                                workspace.videoCompress.unit = .mb
                            }
                        }
                    }
                }

                VideoCodecPicker(codec: $workspace.videoCompress.codec)
                VideoSpeedPicker(speed: $workspace.videoCompress.speed)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Lower the resolution if the size is too small for it", isOn: $workspace.videoCompress.allowDownscale)
                    Toggle("Remove metadata", isOn: $workspace.videoCompress.stripMetadata)
                }

                InspectorDetails {
                    Text("It works out the bitrate from the video's length and encodes in two passes, so the result is very close to the target, and a little under.")
                    Text("Videos already under the target are left alone. MB means 1,000,000 bytes.")
                }
            }
        }
    }
}

// MARK: - Downscale

struct VideoDownscalePanel: View {
    @EnvironmentObject private var workspace: Workspace

    private let heights: [(Int, String)] = [
        (2160, "4K"), (1440, "1440p"), (1080, "1080p"), (720, "720p"),
        (540, "540p"), (480, "480p"), (360, "360p"), (240, "240p")
    ]
    private let frameRates: [(Int, String)] = [(0, "Original"), (60, "60 fps"), (30, "30 fps"), (24, "24 fps"), (15, "15 fps")]

    var body: some View {
        ActionLayout {
            VideoCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                VideoActionHeader(action: .downscale)

                InspectorSection(title: "Resolution") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 6)], spacing: 6) {
                        ForEach(heights, id: \.0) { entry in
                            ChipButton(label: entry.1,
                                       selected: !workspace.videoDownscale.useCustom && workspace.videoDownscale.height == entry.0) {
                                workspace.videoDownscale.height = entry.0
                                workspace.videoDownscale.useCustom = false
                            }
                        }
                        ChipButton(label: "Custom", selected: workspace.videoDownscale.useCustom) {
                            workspace.videoDownscale.useCustom = true
                        }
                    }
                    if workspace.videoDownscale.useCustom {
                        HStack(spacing: 8) {
                            Text("Height")
                            TextField("Height", value: $workspace.videoDownscale.customHeight, format: wholeFormat)
                                .frame(width: 80)
                                .multilineTextAlignment(.trailing)
                                .textFieldStyle(.roundedBorder)
                            Text("px").foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Only shrink (never enlarge a smaller video)", isOn: $workspace.videoDownscale.shrinkOnly)
                }

                InspectorSection(title: "Frame rate limit") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 6)], spacing: 6) {
                        ForEach(frameRates, id: \.0) { entry in
                            ChipButton(label: entry.1, selected: workspace.videoDownscale.fpsCap == entry.0) {
                                workspace.videoDownscale.fpsCap = entry.0
                            }
                        }
                    }
                    InspectorNote("A video that's already at or below the limit keeps its frame rate.")
                }

                VideoCodecPicker(codec: $workspace.videoDownscale.codec)
                VideoQualityPicker(quality: $workspace.videoDownscale.quality, codec: workspace.videoDownscale.codec)
                Toggle("Remove metadata", isOn: $workspace.videoDownscale.stripMetadata)
            }
        }
    }
}

// MARK: - Convert

struct VideoConvertPanel: View {
    @EnvironmentObject private var workspace: Workspace

    private let frameRates = [8, 10, 12, 15, 20, 24]
    private let widths: [(Int, String)] = [(0, "Original"), (320, "320"), (480, "480"), (640, "640"), (800, "800")]

    private var format: VideoFormat { workspace.videoConvert.format }
    private var isCopying: Bool { format.supportsRemux && workspace.videoConvert.remux }

    private var formatNote: String {
        switch format {
        case .mp4H264: return "Plays everywhere."
        case .mp4HEVC: return "Smaller, but not every device plays HEVC."
        case .mov: return "QuickTime container with H.264."
        case .mkv: return "Holds almost anything."
        case .webm: return "VP9 video with Opus audio. Good for the web, but slow to encode."
        case .avi: return "Old-style AVI with MPEG-4 video."
        case .gif: return "No sound. GIFs get large quickly, so keep them short."
        case .webp: return "Animated WebP is much smaller than GIF."
        case .mp3, .m4a, .wav, .flac, .opus: return "Extracts the audio track."
        }
    }

    var body: some View {
        ActionLayout {
            VideoCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                VideoActionHeader(action: .convert)

                ForEach([VideoFormat.Group.video, .animated, .audio], id: \.rawValue) { group in
                    let formats = workspace.availableVideoFormats.filter { $0.group == group }
                    if !formats.isEmpty {
                        InspectorSection(title: group.rawValue) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], spacing: 6) {
                                ForEach(formats) { candidate in
                                    ChipButton(label: candidate.title, selected: candidate == format) {
                                        workspace.videoConvert.format = candidate
                                    }
                                }
                            }
                        }
                    }
                }

                InspectorNote(formatNote, symbol: "info.circle")

                if format.supportsRemux {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Copy without re-encoding (instant, no quality loss)", isOn: $workspace.videoConvert.remux)
                        if isCopying {
                            InspectorNote("Only changes the container. It can fail if the video or audio codec doesn't fit the new format. Turn this off to re-encode.")
                        }
                    }
                }

                if format.usesQuality && !isCopying && format != .webp && format.group != .animated {
                    InspectorSection(title: "Quality") {
                        Picker("Quality", selection: $workspace.videoConvert.quality) {
                            ForEach(VideoQuality.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    }
                }

                if [VideoFormat.mp4H264, .mp4HEVC, .mov, .mkv, .webm].contains(format) && !isCopying {
                    VideoSpeedPicker(speed: $workspace.videoConvert.speed)
                }

                if format == .gif || format == .webp {
                    InspectorSection(title: "Frames per second") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                            ForEach(frameRates, id: \.self) { rate in
                                ChipButton(label: "\(rate)", selected: workspace.videoConvert.gifFPS == rate) {
                                    workspace.videoConvert.gifFPS = rate
                                }
                            }
                        }
                    }
                    InspectorSection(title: "Maximum width (px)") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 6)], spacing: 6) {
                            ForEach(widths, id: \.0) { entry in
                                ChipButton(label: entry.1, selected: workspace.videoConvert.gifWidth == entry.0) {
                                    workspace.videoConvert.gifWidth = entry.0
                                }
                            }
                        }
                    }
                    if format == .webp {
                        InspectorSection(title: "Quality") {
                            Picker("Quality", selection: $workspace.videoConvert.quality) {
                                ForEach(VideoQuality.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.radioGroup)
                            .labelsHidden()
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Shared hints

private struct SelectVideoHint: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        let selected = workspace.selectedItem
        if let selected, selected.kind == .video, selected.video == nil {
            EmptyStateView(symbol: "film",
                           title: workspace.ffmpegAvailable ? "Reading this video…" : "Install ffmpeg to read this video",
                           spinner: workspace.ffmpegAvailable)
        } else {
            EmptyStateView(symbol: "film", title: "Select a video in the list")
        }
    }
}

// MARK: - Export frame

struct VideoFramePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout {
            canvas
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                VideoActionHeader(action: .frame)

                InspectorSection(title: "Frames") {
                    Toggle("Export several frames, spaced evenly", isOn: $workspace.frameSettings.evenly)
                    if workspace.frameSettings.evenly {
                        Stepper("Number of frames: \(workspace.frameSettings.count)",
                                value: $workspace.frameSettings.count, in: 2...50)
                    } else {
                        InspectorNote("Move the slider under the picture to choose the moment.")
                    }
                }

                InspectorSection(title: "Image format") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)], spacing: 6) {
                        ForEach(workspace.convertChoices, id: \.self) { ext in
                            ChipButton(label: ext.uppercased(),
                                       selected: !workspace.frameFormat.useOther && workspace.frameFormat.target == ext) {
                                workspace.frameFormat.target = ext
                                workspace.frameFormat.useOther = false
                            }
                        }
                        ChipButton(label: "Other…", selected: workspace.frameFormat.useOther) {
                            workspace.frameFormat.useOther = true
                        }
                    }
                    if workspace.frameFormat.useOther {
                        TextField("Extension, e.g. jp2", text: $workspace.frameFormat.otherExtension)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                if ImageFiles.lossyOutputs.contains(workspace.frameFormat.resolvedExtension) {
                    LabeledSlider(title: "Quality", value: $workspace.frameFormat.quality, range: 30...100,
                                  display: "\(Int(workspace.frameFormat.quality))", low: "Smaller file", high: "Best quality")
                }

                InspectorNote("PNG is lossless. Other formats are made with ImageMagick, so every format from the image tools works.")

                if workspace.videoCount > 1 {
                    InspectorNote("This exports from the selected video. Pick another video in the list to export from it next.",
                                  symbol: "info.circle")
                }
            }
        }
    }

    @ViewBuilder
    private var canvas: some View {
        if let item = workspace.selectedItem, item.kind == .video, let info = item.video, info.duration > 0 {
            if workspace.frameSettings.evenly {
                EvenFramesPreview(item: item, info: info, count: workspace.frameSettings.count)
                    .padding(24)
            } else {
                FrameEditor(item: item, info: info)
                    .id(item.id)
                    .padding(24)
            }
        } else {
            SelectVideoHint()
        }
    }
}

/// With "several frames" on: the moments that will be exported, as a contact sheet.
private struct EvenFramesPreview: View {
    let item: ImageItem
    let info: VideoInfo
    let count: Int

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                ForEach(0..<count, id: \.self) { index in
                    let time = info.duration * (Double(index) + 0.5) / Double(count)
                    VStack(spacing: 4) {
                        FramePreview(url: item.url, time: time, height: 100)
                        Text(formatTime(time))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct FrameEditor: View {
    let item: ImageItem
    let info: VideoInfo
    @EnvironmentObject private var workspace: Workspace

    private var time: Double { workspace.frameTime(for: item) }
    private var frameLength: Double { 1 / max(info.fps, 1) }

    private var timeBinding: Binding<Double> {
        Binding(get: { time }, set: { workspace.setFrameTime($0, for: item) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FramePreview(url: item.url, time: time, height: nil)

            Slider(value: timeBinding, in: 0...max(info.duration - 0.05, 0.1))

            HStack(spacing: 8) {
                Button("−1 s") { step(-1) }
                Button("−1 frame") { step(-frameLength) }
                Button("+1 frame") { step(frameLength) }
                Button("+1 s") { step(1) }
                Spacer(minLength: 8)
                TextField("", value: timeBinding, format: secondsFormat)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                Text("s of \(formatTime(info.duration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .controlSize(.small)
        }
    }

    private func step(_ delta: Double) {
        workspace.setFrameTime(time + delta, for: item)
    }
}

// MARK: - Frame preview (works for any format ffmpeg can read)

struct FramePreview: View {
    let url: URL
    let time: Double
    /// A fixed height, or nil to fill the space it is given.
    var height: CGFloat? = 240
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.85))
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                Text("No frame here").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .frame(maxHeight: height == nil ? .infinity : nil)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        // The task restarts when the time changes, and the short sleep waits for the slider to settle.
        .task(id: Int((time * 10).rounded())) {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return }
            guard let ffmpeg = ExternalTool.ffmpeg else {
                failed = true
                return
            }
            let result = await FrameGrabber.frame(url: url, at: time, maxWidth: 960, ffmpeg: ffmpeg)
            if Task.isCancelled { return }
            if let result {
                image = result
                failed = false
            } else {
                failed = true
            }
        }
    }
}
