import SwiftUI
import AppKit

// MARK: - Loading pictures

/// Loads an upright picture off the main thread, at most `maxPixel` on its long side.
private func loadPicture(_ url: URL, maxPixel: Int = 1800) async -> CGImage? {
    await Task.detached(priority: .userInitiated) {
        SendableBox(value: url.pathExtension.lowercased() == "pdf"
                    ? ImagePreview.pdfFirstPage(url: url, maxPixel: maxPixel)
                    : ImagePreview.cgImage(url: url, maxPixel: maxPixel))
    }.value.value
}

/// The finished result of an item, whether it is still waiting to be saved or already saved.
func resultURL(of item: ImageItem) -> URL? {
    if case .done(let output, _, _, _) = item.status { return output }
    return nil
}

// MARK: - A picture that fits the canvas

/// One picture, as large as fits (but never enlarged), on a checkerboard so see-through parts show.
struct FittedPicture: View {
    let image: CGImage

    var body: some View {
        GeometryReader { geometry in
            let size = fittedSize(for: CGSize(width: image.width, height: image.height), in: geometry.size)
            ZStack {
                TransparencyGrid()
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 3)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

/// The largest size with the picture's shape that fits `bounds`, never larger than the picture itself.
func fittedSize(for picture: CGSize, in bounds: CGSize) -> CGSize {
    guard picture.width > 0, picture.height > 0 else { return .zero }
    let scale = min(max(bounds.width, 1) / picture.width, max(bounds.height, 1) / picture.height, 1)
    return CGSize(width: picture.width * scale, height: picture.height * scale)
}

// MARK: - Before / after

/// The original and the result on top of each other. Drag anywhere to move the divider: the original is on the
/// left of it and the result on the right.
struct BeforeAfterView: View {
    let before: URL
    let after: URL

    @State private var beforeImage: CGImage?
    @State private var afterImage: CGImage?
    @State private var split: CGFloat = 0.5
    @State private var loading = true

    var body: some View {
        Group {
            if let beforeImage, let afterImage {
                comparison(beforeImage, afterImage)
            } else if let afterImage {
                FittedPicture(image: afterImage)
            } else if loading {
                ProgressView()
            } else {
                EmptyStateView(symbol: "eye.slash", title: "No preview for this format",
                               message: "Use Quick Look (⌘Y) to see the result.")
            }
        }
        .task(id: "\(before.path)|\(after.path)") {
            loading = true
            async let first = loadPicture(before)
            async let second = loadPicture(after)
            let (b, a) = await (first, second)
            beforeImage = b
            afterImage = a
            loading = false
        }
    }

    private func comparison(_ beforeImage: CGImage, _ afterImage: CGImage) -> some View {
        GeometryReader { geometry in
            let size = fittedSize(for: CGSize(width: beforeImage.width, height: beforeImage.height),
                                  in: geometry.size)
            let x = size.width * split

            ZStack(alignment: .topLeading) {
                TransparencyGrid()
                // Each side is masked to its own half. The result can have transparent areas (Remove background),
                // so the original must not sit underneath it, or it would show through and look unchanged.
                Image(decorative: beforeImage, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .mask(alignment: .leading) {
                        Color.black.frame(width: x)
                    }
                Image(decorative: afterImage, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .mask(alignment: .leading) {
                        HStack(spacing: 0) {
                            Color.clear.frame(width: x)
                            Color.black
                        }
                    }

                // The divider and its handle.
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: size.height)
                    .shadow(color: .black.opacity(0.4), radius: 2)
                    .offset(x: x - 1)
                Image(systemName: "chevron.left.chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 30)
                    .floatingSurface(in: Circle())
                    .offset(x: x - 15, y: size.height / 2 - 15)

                HStack {
                    compareLabel("Before")
                    Spacer()
                    compareLabel("After")
                }
                .padding(10)
                .frame(width: size.width)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 3)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        split = min(max(drag.location.x / max(size.width, 1), 0), 1)
                    })
            .onTapGesture(count: 2) {
                withAnimation(.smooth(duration: 0.25)) { split = 0.5 }
            }
            .pointerCursor()
            .frame(width: geometry.size.width, height: geometry.size.height)
            .accessibilityElement()
            .accessibilityLabel("Before and after comparison")
            .accessibilityValue("\(Int((1 - split) * 100)) percent of the result shown")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: split = max(0, split - 0.1)
                case .decrement: split = min(1, split + 0.1)
                @unknown default: break
                }
            }
        }
    }

    private func compareLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .floatingSurface(in: Capsule())
    }
}

// MARK: - The strip of facts under the picture

/// A floating strip under the picture: its size and format, or how the result compares to the original.
struct CanvasInfoBar: View {
    let item: ImageItem
    var extra: [String] = []
    /// Videos play right in the canvas, so they don't need the Quick Look button (⌘Y still works).
    var showsQuickLook = true
    /// Remove metadata shows the new file's own facts: its size isn't what the action is about.
    var comparesSizes = true
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        HStack(spacing: 10) {
            switch item.status {
            case .done(_, let inBytes, let outBytes, let note) where comparesSizes:
                Text(item.status.sizeText ?? "")
                    .monospacedDigit()
                SavingsPill(inBytes: inBytes, outBytes: outBytes)
                if !note.isEmpty, !item.status.isNewFiles {
                    Text(note).foregroundStyle(.secondary)
                }
            case .running(let message):
                ProgressView().controlSize(.small)
                Text(message).foregroundStyle(.secondary)
            default:
                Text((facts + extra).joined(separator: "  ·  "))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if showsQuickLook {
                Button {
                    workspace.toggleQuickLook()
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.borderless)
                .help("Quick Look (⌘Y)")
                .accessibilityLabel("Quick Look")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .floatingSurface(in: Capsule())
    }

    private var facts: [String] {
        var parts: [String] = []
        if let size = item.pixelSize { parts.append("\(Int(size.width)) × \(Int(size.height))") }
        var file = item.url, bytes = item.byteSize
        if case .done(let output, _, let outBytes, _) = item.status { (file, bytes) = (output, outBytes) }
        let ext = file.pathExtension.uppercased()
        if !ext.isEmpty { parts.append(ext) }
        parts.append(formatBytes(bytes))
        return parts
    }
}

/// "−62%" in green when the file got smaller, "+12%" in gray when it grew.
struct SavingsPill: View {
    let inBytes: Int64
    let outBytes: Int64
    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        if inBytes > 0 {
            let percent = percentChange(from: inBytes, to: outBytes)
            if percent == 0 {
                Pill(text: "Same size")
            } else if outBytes < inBytes {
                // Green can't be read on a selected row's accent color.
                Pill(text: "−\(percent)%", symbol: "arrow.down",
                     tint: backgroundProminence == .increased ? .primary : .green)
            } else {
                Pill(text: "+\(percent)%", symbol: "arrow.up", tint: .secondary)
            }
        }
    }
}

// MARK: - Image canvas

/// The canvas for image actions that work on the whole picture (Optimize, Compress, Convert, Resize,
/// Remove background): the selected picture, then a before/after view once there's a result. Remove metadata shows one
/// picture before and after a run, because the two look the same.
struct ImageCanvas: View {
    @EnvironmentObject private var workspace: Workspace
    var hint = "Run the action to compare the result with the original here."
    var compares = true

    var body: some View {
        if let item = workspace.selectedItem, item.kind == .image {
            VStack(spacing: 14) {
                Group {
                    if !compares {
                        SinglePicture(url: resultURL(of: item) ?? item.url)
                    } else if let result = resultURL(of: item), !item.status.isNewFiles {
                        BeforeAfterView(before: item.url, after: result)
                    } else {
                        SinglePicture(url: item.url)
                    }
                }
                .id(item.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                CanvasInfoBar(item: item, comparesSizes: compares)
                if compares { statusLine(for: item) } else { ProblemLine(item: item) }
            }
            .padding(24)
        } else {
            EmptyStateView(symbol: "photo", title: "Select an image in the list")
        }
    }
}

extension ImageCanvas {
    /// One line under the picture: what to do next, or why this file was skipped or failed.
    @ViewBuilder
    func statusLine(for item: ImageItem) -> some View {
        switch item.status {
        case .done where item.status.isNewFiles:
            Text(hint)
                .font(.caption)
                .foregroundStyle(.tertiary)
        case .done:
            Text("Drag across the picture to compare. Double-click to center the divider.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        case .skipped, .failed:
            ProblemLine(item: item)
        case .running:
            EmptyView()
        case .idle:
            Text(hint)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}

/// Under the picture: why this file was skipped or failed. Nothing for any other file.
struct ProblemLine: View {
    let item: ImageItem

    var body: some View {
        switch item.status {
        case .skipped(let message):
            Label(message, systemImage: "minus.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message, _):
            Label(message, systemImage: "exclamationmark.octagon.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(3)
                .textSelection(.enabled)
        default:
            EmptyView()
        }
    }
}

/// One file's picture, loaded in the background.
struct SinglePicture: View {
    let url: URL
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                FittedPicture(image: image)
            } else if failed {
                EmptyStateView(symbol: "eye.slash", title: "No preview for this file",
                               message: "Use Quick Look (⌘Y) to see it.")
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            let loaded = await loadPicture(url)
            image = loaded
            failed = loaded == nil
        }
    }
}

// MARK: - Video canvas

/// The canvas for video actions that work on the whole clip: the video in a player, and its details.
/// Once there's a result, a switch above the player picks which one plays.
struct VideoCanvas: View {
    @EnvironmentObject private var workspace: Workspace
    @State private var showResult = true

    var body: some View {
        if let item = workspace.selectedItem, item.kind == .video {
            let result = playableResult(of: item)
            VStack(spacing: 14) {
                if result != nil {
                    Picker("Show", selection: $showResult) {
                        Text("Original").tag(false)
                        Text("Result").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if let result, showResult {
                    MediaPlayerView(url: result) { stillFallback(for: result, duration: item.video?.duration) }
                        .id(result)
                } else if let info = item.video {
                    MediaPlayerView(url: item.url) { stillFallback(for: item.url, duration: info.duration) }
                        .id(item.id)
                } else {
                    EmptyStateView(symbol: "film", title: workspace.ffmpegAvailable ? "Reading this video…"
                                                                                 : "Install ffmpeg to read this video",
                                   spinner: workspace.ffmpegAvailable)
                }
                CanvasInfoBar(item: item, extra: videoFacts(item.video), showsQuickLook: false)
                ProblemLine(item: item)
            }
            .padding(24)
            // A new result (or another video) shows the result first.
            .onChange(of: result) { showResult = true }
        } else {
            EmptyStateView(symbol: "film", title: "Select a video in the list")
        }
    }

    /// The finished result, while its file is still there.
    private func playableResult(of item: ImageItem) -> URL? {
        guard let url = resultURL(of: item), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// What shows when macOS can't play a file: the picture for GIF/WebP results, otherwise an ffmpeg still frame.
    @ViewBuilder
    private func stillFallback(for url: URL, duration: Double?) -> some View {
        if Self.pictureExtensions.contains(url.pathExtension.lowercased()) {
            SinglePicture(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            FramePreview(url: url, time: min(1, (duration ?? 0) * 0.1), height: nil)
        }
    }

    private static let pictureExtensions: Set<String> = ["gif", "webp", "png", "jpg", "jpeg", "heic", "tif", "tiff", "bmp", "avif"]

    private func videoFacts(_ info: VideoInfo?) -> [String] {
        guard let info else { return [] }
        var parts = [formatDuration(info.duration)]
        if info.fps > 0 { parts.append("\(Int(info.fps.rounded())) fps") }
        parts.append(info.codecTitle)
        if info.isHDR { parts.append("HDR") }
        return parts
    }
}

// MARK: - A merged PDF or joined video

/// The new file itself, while its row is selected in the list: every page of a PDF, or the video in a player.
struct JoinedResultCanvas: View {
    let url: URL
    let kind: MediaKind
    @State private var pageCount: Int?

    var body: some View {
        if !FileManager.default.fileExists(atPath: url.path) {
            EmptyStateView(symbol: "questionmark.folder", title: "This file was moved or deleted")
        } else if kind == .video {
            MediaPlayerView(url: url) { FramePreview(url: url, time: 0.5, height: nil) }
                .id(url)
                .padding(24)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: PDFCardMetrics.thumbnail.width), spacing: 16)],
                          spacing: 16) {
                    ForEach(0..<(pageCount ?? 0), id: \.self) { index in
                        VStack(spacing: 6) {
                            PDFCardPicture(url: url, pageIndex: index)
                            Text("\(index + 1)").font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Page \(index + 1)")
                    }
                }
                .padding(24)
            }
            .task(id: url) {
                let url = url
                pageCount = await Task.detached(priority: .userInitiated) { MergeSession.pageCount(of: url) }.value
            }
        }
    }
}
