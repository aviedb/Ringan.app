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
            InspectorNote("\(quality.note) (CRF \(quality.crf(for: codec)))")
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
            InspectorNote("Slower takes longer and makes a smaller file at the same quality.")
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
                    Text("The resolution never changes. The result is an MP4.")
                    Text("Videos that wouldn't get smaller are left alone.")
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
                    Text("The result lands just under the size. A long video loses more quality than a short one.")
                    Text("Videos already under the size are left alone. 1 MB is 1,000,000 bytes.")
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
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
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
                    Toggle("Only shrink larger videos", isOn: $workspace.videoDownscale.shrinkOnly)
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

    /// "MP4 (HEVC)" with an H.264 video makes an MP4 with H.264, so say what comes out.
    private var copyNote: String {
        let codec = workspace.selectedItem?.video.map { ", so this video stays \($0.codecTitle)" } ?? ""
        return "Puts the video in the new format without changing it\(codec). If that fails, turn this off."
    }

    private var formatNote: String {
        switch format {
        case .mp4H264: return "Plays everywhere."
        case .mp4HEVC: return "Smaller, but some older devices can't play it."
        case .mov: return "Apple's QuickTime format, with H.264 video."
        case .mkv: return "Plays in apps like VLC, but not in QuickTime Player."
        case .webm: return "Made for websites. Slow to make."
        case .avi: return "An old format. Choose it only when something asks for it."
        case .gif: return "No sound. GIFs get large quickly, so keep them short."
        case .webp: return "Animated WebP is much smaller than GIF."
        case .mp3, .m4a, .wav, .flac, .opus: return "Saves only the sound."
        }
    }

    var body: some View {
        ActionLayout {
            VideoCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                VideoActionHeader(action: .convert)

                VideoFormatMenu(format: $workspace.videoConvert.format, choices: workspace.availableVideoFormats,
                                note: isCopying ? nil : formatNote)

                if format.supportsRemux {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Copy without re-encoding (instant, no quality loss)", isOn: $workspace.videoConvert.remux)
                        if isCopying { InspectorNote(copyNote) }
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

                frames
                FormatMenu(title: "Image format", settings: $workspace.frameFormat, choices: workspace.convertChoices)
            }
        }
    }

    private var frames: some View {
        let item = workspace.selectedItem.flatMap { $0.kind == .video && $0.video != nil ? $0 : nil }
        let added = item.flatMap { workspace.addedFrames[$0.id] } ?? []
        let count = workspace.frameSettings.count
        return InspectorSection(title: "Frames", trailing: added.isEmpty ? nil : "\(added.count) added") {
            HStack(spacing: 6) {
                Button("Add \(count) Evenly Spaced") {
                    guard let item, let duration = item.video?.duration else { return }
                    workspace.addFrames((0..<count).map { duration * (Double($0) + 0.5) / Double(count) }, from: item)
                }
                .monospacedDigit()
                Stepper("Number of evenly spaced frames", value: $workspace.frameSettings.count, in: 2...50)
                    .labelsHidden()
            }
            Button("Remove All") { if let item { workspace.removeAllFrames(from: item) } }
                .disabled(added.isEmpty)
            // Under the buttons, so they stay where they are when this text changes.
            InspectorNote(!added.isEmpty ? "Click a frame under the video to go back to it."
                          : workspace.hasAddedFrames ? "No frames added from this video."
                          : "Add moments, or export the frame on screen.")
        }
        .disabled(workspace.isRunning || item == nil)
    }

    @ViewBuilder
    private var canvas: some View {
        if let item = workspace.selectedItem, item.kind == .video, let info = item.video, info.duration > 0 {
            FrameEditor(item: item, info: info)
                .id(item.id)
                .padding(24)
        } else {
            SelectVideoHint()
        }
    }
}

/// The video at one moment, the controls that move it, and the frames that were added so far.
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
                .accessibilityLabel("Moment")
                .accessibilityValue(formatTime(time))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { steps; Spacer(minLength: 8); position; addButton }
                VStack(alignment: .leading, spacing: 8) {
                    steps
                    HStack(spacing: 8) { position; Spacer(minLength: 8); addButton }
                }
            }

            FrameStrip(url: item.url, times: workspace.addedFrames[item.id] ?? [],
                       current: workspace.addedFrame(at: time, in: item),
                       show: { workspace.setFrameTime($0, for: item) },
                       remove: { workspace.removeFrame($0, from: item) })
                .disabled(workspace.isRunning)
        }
    }

    private var steps: some View {
        HStack(spacing: 8) {
            Button("−1 s") { step(-1) }
            Button("−1 frame") { step(-frameLength) }
            Button("+1 frame") { step(frameLength) }
            Button("+1 s") { step(1) }
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var position: some View {
        HStack(spacing: 6) {
            TextField("Moment", value: timeBinding, format: secondsFormat)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .controlSize(.small)
                .frame(width: 60)
            Text("s of \(formatDuration(info.duration))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    private var addButton: some View {
        let isAdded = workspace.addedFrame(at: time, in: item) != nil
        return Button { workspace.addFrames([time], from: item) } label: { Label("Add Frame", systemImage: "plus") }
            .disabled(isAdded || workspace.isRunning)
            .help(isAdded ? "This frame is already added" : "Add this frame to the ones to export")
            .fixedSize()
    }

    private func step(_ delta: Double) {
        workspace.setFrameTime(time + delta, for: item)
    }
}

/// The added frames, in the order they appear in the video. It keeps its height when empty, so the video doesn't jump
/// when the first frame is added.
private struct FrameStrip: View {
    let url: URL
    let times: [Double]
    /// The added frame that is on screen now.
    let current: Double?
    let show: (Double) -> Void
    let remove: (Double) -> Void

    var body: some View {
        Group {
            if times.isEmpty {
                Text("Frames you add appear here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal) {
                    // Lazy, so only the frames in view are read from the video.
                    LazyHStack(spacing: 8) {
                        ForEach(times, id: \.self) { time in
                            FrameCard(url: url, time: time, isCurrent: time == current,
                                      show: { show(time) }, remove: { remove(time) })
                        }
                    }
                    .padding(2)
                }
            }
        }
        .frame(height: 82)
    }
}

private struct FrameCard: View {
    let url: URL
    let time: Double
    let isCurrent: Bool
    let show: () -> Void
    let remove: () -> Void
    @State private var image: CGImage?
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        VStack(spacing: 3) {
            Button(action: show) {
                ZStack {
                    Rectangle().fill(Color.black.opacity(0.85))
                    if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
                }
                .frame(width: 98, height: 55)
                .clipShape(shape)
                .overlay(shape.strokeBorder(isCurrent ? Color.accentColor : Color.primary.opacity(0.12),
                                            lineWidth: isCurrent ? 2 : 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Frame at \(formatTime(time))")
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .accessibilityAction(named: "Remove", remove)
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button(action: remove) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.white, .black.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .padding(3)
                    .help("Remove this frame")
                    .accessibilityHidden(true)
                }
            }
            Text(formatTime(time))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(isCurrent ? .primary : .secondary)
                .accessibilityHidden(true)
        }
        .onHover { hovering = $0 }
        .contextMenu { Button("Remove", action: remove) }
        .task(id: time) {
            guard image == nil, let ffmpeg = ExternalTool.ffmpeg else { return }
            image = await FrameGrabber.frame(url: url, at: time, maxWidth: 240, ffmpeg: ffmpeg)
        }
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
