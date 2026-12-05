import SwiftUI
import AVFoundation
import Combine

// MARK: - The clips of an edit

/// A video in the list that can go on the timeline (its length is known).
struct EditSource {
    let id: UUID
    let url: URL
    let info: VideoInfo
}

/// The clips of the Edit action, in order. Every video in the list starts as one whole clip; the user trims,
/// splits, duplicates, removes and reorders them. The edit's preview and export both read from here.
@MainActor
final class VideoEditSession: ObservableObject {
    @Published private(set) var clips: [VideoClip] = []
    /// The playhead, in seconds along the whole edit.
    @Published var playhead: Double = 0
    /// Sources that have been on the timeline. A source whose clips were all removed isn't added back by `sync`.
    private var knownSources: Set<UUID> = []
    /// The sources in the order they were added, for Reset.
    private var sources: [EditSource] = []

    var totalDuration: Double { clips.reduce(0) { $0 + $1.length } }

    /// Every clip with its start along the edit.
    var placedClips: [(clip: VideoClip, offset: Double)] {
        var offset = 0.0
        return clips.map { clip in
            defer { offset += clip.length }
            return (clip, offset)
        }
    }

    func offset(of id: UUID) -> Double? {
        placedClips.first { $0.clip.id == id }?.offset
    }

    /// The clip under the playhead (the next one exactly at a boundary, the last one at the very end).
    var currentIndex: Int? {
        guard !clips.isEmpty else { return nil }
        var offset = 0.0
        for (index, clip) in clips.enumerated() {
            if playhead < offset + clip.length { return index }
            offset += clip.length
        }
        return clips.count - 1
    }

    var currentClip: VideoClip? { currentIndex.map { clips[$0] } }

    /// Where the playhead is inside the current clip's source file.
    var currentSourceTime: Double? {
        guard let index = currentIndex else { return nil }
        let clip = clips[index]
        let offset = placedClips[index].offset
        return min(max(clip.start + (playhead - offset), clip.start), clip.end)
    }

    /// True when exporting would make something different from the one video that's there.
    var hasEdits: Bool {
        guard clips.count == 1, let only = clips.first else { return !clips.isEmpty }
        return only.isTrimmed
    }

    /// All clips come from one file, so they can be cut without re-encoding.
    var isSingleSource: Bool { Set(clips.map(\.url)).count <= 1 }

    /// The clips don't all have the same shape, so Fit or Crop matters.
    var hasMixedShapes: Bool {
        let ratios = clips.map { $0.displaySize.height > 0 ? $0.displaySize.width / $0.displaySize.height : 0 }
        guard let first = ratios.first else { return false }
        return ratios.contains { abs($0 - first) > 0.01 }
    }

    // MARK: Keeping in step with the list

    /// Adds videos that are new to the list (as whole clips, at the end) and removes clips of videos that left it.
    func sync(with list: [EditSource]) {
        let ids = Set(list.map(\.id))
        sources = list
        var updated = clips.filter { ids.contains($0.sourceID) }
        for source in list where !knownSources.contains(source.id) {
            knownSources.insert(source.id)
            updated.append(Self.wholeClip(source))
        }
        knownSources.formIntersection(ids)
        if updated != clips {
            clips = updated
            clampPlayhead()
        }
    }

    /// Back to every video once, whole, in list order.
    func reset() {
        withAnimation(.snappy(duration: 0.2)) {
            clips = sources.map(Self.wholeClip)
        }
        knownSources = Set(sources.map(\.id))
        playhead = 0
    }

    func clear() {
        clips = []
        sources = []
        knownSources = []
        playhead = 0
    }

    /// Puts back clips from before Clear (Undo).
    func restore(_ saved: [VideoClip], sources list: [EditSource]) {
        sources = list
        knownSources = Set(list.map(\.id))
        clips = saved
        playhead = 0
    }

    private static func wholeClip(_ source: EditSource) -> VideoClip {
        VideoClip(sourceID: source.id, url: source.url, info: source.info, start: 0, end: source.info.duration)
    }

    private func clampPlayhead() {
        playhead = min(max(0, playhead), totalDuration)
    }

    // MARK: Editing

    /// Cuts the clip under the playhead in two at the playhead.
    func splitAtPlayhead() {
        guard let index = currentIndex, let time = currentSourceTime else { return }
        let clip = clips[index]
        guard time - clip.start >= minimumClipLength, clip.end - time >= minimumClipLength else { return }
        var first = clip
        first.end = time
        let second = VideoClip(sourceID: clip.sourceID, url: clip.url, info: clip.info, start: time, end: clip.end)
        clips.replaceSubrange(index...index, with: [first, second])
    }

    var canSplit: Bool {
        guard let index = currentIndex, let time = currentSourceTime else { return false }
        let clip = clips[index]
        return time - clip.start >= minimumClipLength && clip.end - time >= minimumClipLength
    }

    func remove(_ id: UUID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let offset = placedClips[index].offset
        withAnimation(.snappy(duration: 0.2)) { _ = clips.remove(at: index) }
        playhead = offset
        clampPlayhead()
    }

    /// A second copy right after it, so the same moment can be used twice.
    func duplicate(_ id: UUID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let clip = clips[index]
        let copy = VideoClip(sourceID: clip.sourceID, url: clip.url, info: clip.info, start: clip.start, end: clip.end)
        withAnimation(.snappy(duration: 0.2)) { clips.insert(copy, at: index + 1) }
    }

    func canMove(_ id: UUID, by step: Int) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return false }
        return clips.indices.contains(index + step)
    }

    func move(_ id: UUID, by step: Int) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        move(id, to: step > 0 ? index + step + 1 : index + step)
    }

    /// Moves a clip so it sits before the clip now at `destination` (clips.count puts it last).
    /// The playhead stays on the moved clip, at the same moment.
    func move(_ id: UUID, to destination: Int) {
        guard let from = clips.firstIndex(where: { $0.id == id }) else { return }
        let inside = currentClip?.id == id ? playhead - (offset(of: id) ?? 0) : nil
        let target = min(max(0, destination), clips.count)
        guard target != from, target != from + 1 else { return }
        withAnimation(.snappy(duration: 0.2)) {
            clips.move(fromOffsets: IndexSet(integer: from), toOffset: target)
        }
        if let inside, let newOffset = offset(of: id) { playhead = newOffset + inside }
    }

    /// Sets where a clip starts in its source, keeping it at least `minimumClipLength` long.
    func setStart(_ value: Double, of id: UUID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        keepingPlayhead(in: id) {
            clips[index].start = min(max(0, value), clips[index].end - minimumClipLength)
        }
    }

    func setEnd(_ value: Double, of id: UUID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        keepingPlayhead(in: id) {
            clips[index].end = max(min(clips[index].sourceDuration, value), clips[index].start + minimumClipLength)
        }
    }

    /// Trimming moves the clips after it, so a playhead that stays put would land in another clip and the
    /// trim would carry on there. When the playhead is on the clip being trimmed, it stays on that clip.
    private func keepingPlayhead(in id: UUID, _ change: () -> Void) {
        let sourceTime = currentClip?.id == id ? currentSourceTime : nil
        change()
        if let sourceTime { seek(clip: id, sourceTime: sourceTime) }
    }

    /// The clip's start (In) or end (Out) at the playhead.
    func setInAtPlayhead() {
        guard let clip = currentClip, let time = currentSourceTime else { return }
        setStart(time, of: clip.id)
        playhead = offset(of: clip.id) ?? playhead
    }

    func setOutAtPlayhead() {
        guard let clip = currentClip, let time = currentSourceTime else { return }
        setEnd(time, of: clip.id)
        if let offset = offset(of: clip.id), let updated = clips.first(where: { $0.id == clip.id }) {
            playhead = offset + updated.length
        }
    }

    func resetTrim(of id: UUID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[index].start = 0
        clips[index].end = clips[index].sourceDuration
    }

    /// Puts the playhead at a moment of a clip's source (clamped to the part that's kept).
    func seek(clip id: UUID, sourceTime: Double) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let clip = clips[index]
        let inside = min(max(sourceTime, clip.start), clip.end) - clip.start
        // Just inside the clip, so the playhead doesn't land on the next one at the boundary.
        playhead = placedClips[index].offset + min(inside, max(0, clip.length - 0.001))
    }
}

// MARK: - What macOS can read of each file

/// A source file opened with AVFoundation, with what the preview needs from it.
struct SourceAsset {
    let asset: AVURLAsset
    let videoTrack: AVAssetTrack
    let audioTrack: AVAssetTrack?
    let naturalSize: CGSize
    let transform: CGAffineTransform
    let trackRange: CMTimeRange
}

/// Opens each file once. Files macOS can't play (MKV, WebM, AVI…) come back nil, and the editor falls back to
/// ffmpeg still frames for them.
@MainActor
final class SourceAssetCache {
    static let shared = SourceAssetCache()
    private var loads: [URL: Task<SourceAsset?, Never>] = [:]

    func asset(for url: URL) async -> SourceAsset? {
        if let task = loads[url] { return await task.value }
        let task = Task { @MainActor in await Self.open(url) }
        loads[url] = task
        return await task.value
    }

    private static func open(_ url: URL) async -> SourceAsset? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard (try? await asset.load(.isPlayable)) == true,
              let video = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform, range) = try? await video.load(.naturalSize, .preferredTransform, .timeRange)
        else { return nil }
        let audio = try? await asset.loadTracks(withMediaType: .audio).first
        return SourceAsset(asset: asset, videoTrack: video, audioTrack: audio,
                          naturalSize: size, transform: transform, trackRange: range)
    }
}

// MARK: - Thumbnails along a video

/// A row of frames across each source file, made once and shared by every clip from that file.
@MainActor
final class FilmstripStore: ObservableObject {
    static let shared = FilmstripStore()
    static let frameCount = 14

    /// Frames spaced evenly across the whole source, by file.
    @Published private(set) var strips: [URL: [CGImage]] = [:]
    private var requested: Set<URL> = []

    func request(_ url: URL, duration: Double) {
        guard !requested.contains(url), duration > 0 else { return }
        requested.insert(url)
        Task {
            let times = (0..<Self.frameCount).map { duration * (Double($0) + 0.5) / Double(Self.frameCount) }
            var frames: [CGImage] = []
            if let source = await SourceAssetCache.shared.asset(for: url) {
                let generator = AVAssetImageGenerator(asset: source.asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 240, height: 240)
                let tolerance = CMTime(seconds: duration / Double(Self.frameCount * 2), preferredTimescale: 600)
                generator.requestedTimeToleranceBefore = tolerance
                generator.requestedTimeToleranceAfter = tolerance
                for time in times {
                    if let (image, _) = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) {
                        frames.append(image)
                    }
                }
            } else if let ffmpeg = ExternalTool.ffmpeg {
                for time in times {
                    if let image = await FrameGrabber.frame(url: url, at: time, maxWidth: 200, ffmpeg: ffmpeg) {
                        frames.append(image)
                    }
                }
            }
            if frames.isEmpty {
                requested.remove(url)
            } else {
                strips[url] = frames
            }
        }
    }

    /// The frame nearest to `time` in a source of length `duration`.
    func frame(_ url: URL, at time: Double, duration: Double) -> CGImage? {
        guard let frames = strips[url], !frames.isEmpty, duration > 0 else { return nil }
        let index = Int((time / duration) * Double(frames.count))
        return frames[min(max(0, index), frames.count - 1)]
    }
}

// MARK: - The preview player

/// Plays the edit as one video. The clips are joined in memory (an AVComposition), scaled to the finished
/// video's size the same way the export does it, so what plays is what gets exported.
/// When any file can't be played by macOS, the preview shows ffmpeg still frames instead.
@MainActor
final class EditPreviewController: ObservableObject {
    enum Mode { case loading, playable, stills }

    @Published private(set) var mode: Mode = .loading
    @Published private(set) var isPlaying = false
    /// The source frame shown while a trim handle is dragged (the part being dragged over may be cut away).
    @Published private(set) var scrub: (url: URL, time: Double)?
    /// The playhead moves while playing. Set back on the session so the timeline follows.
    var onTime: ((Double) -> Void)?
    /// The session's playhead right now, so a rebuilt preview picks up where the timeline is.
    var currentPlayhead: (() -> Double)?

    let player = AVPlayer()
    let scrubPlayer = AVPlayer()

    private var timeObserver: Any?
    private var statusObserver: AnyCancellable?
    private var rebuildTask: Task<Void, Never>?
    private var builtKey: String?
    private var seeker: SmoothSeeker
    private var scrubSeeker: SmoothSeeker
    private var scrubURL: URL?

    init() {
        seeker = SmoothSeeker(player: player)
        scrubSeeker = SmoothSeeker(player: scrubPlayer)
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.player.rate != 0 else { return }
                self.onTime?(time.seconds)
            }
        }
        statusObserver = player.publisher(for: \.timeControlStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                self?.isPlaying = status != .paused
            }
    }

    func stop() {
        player.pause()
        scrubPlayer.pause()
        rebuildTask?.cancel()
    }

    // MARK: Building the preview

    /// Rebuilds the joined video when the clips or the output shape change. Quick changes in a row (dragging)
    /// wait until things settle.
    func update(clips: [VideoClip], settings: VideoEditSettings) {
        let size = settings.outputSize(for: clips)
        let key = clips.map { "\($0.url.path)|\($0.start)|\($0.end)" }.joined(separator: ";")
            + "#\(size.width)x\(size.height)|\(settings.fit.rawValue)|\(settings.outputFPS(for: clips))"
        player.isMuted = !settings.keepAudio
        guard key != builtKey else { return }
        builtKey = key
        rebuildTask?.cancel()
        rebuildTask = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }
            await rebuild(clips: clips, settings: settings)
        }
    }

    private func rebuild(clips: [VideoClip], settings: VideoEditSettings) async {
        guard !clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            mode = .playable
            return
        }
        var sources: [SourceAsset] = []
        for clip in clips {
            guard let source = await SourceAssetCache.shared.asset(for: clip.url) else {
                if Task.isCancelled { return }
                player.replaceCurrentItem(with: nil)
                mode = .stills
                return
            }
            sources.append(source)
        }
        if Task.isCancelled { return }

        guard let item = try? Self.makeItem(clips: clips, sources: sources, settings: settings) else {
            mode = .stills
            return
        }
        let wasPlaying = isPlaying
        let resumeAt = currentPlayhead?() ?? 0
        player.replaceCurrentItem(with: item)
        await player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        mode = .playable
        if wasPlaying { player.play() }
    }

    private static func makeItem(clips: [VideoClip], sources: [SourceAsset],
                                 settings: VideoEditSettings) throws -> AVPlayerItem {
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw CancellationError() }
        let anyAudio = sources.contains { $0.audioTrack != nil }
        let audioTrack = anyAudio
            ? composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            : nil

        // The preview is drawn at most 1280 px wide or tall; the export uses the full size.
        let full = settings.outputSize(for: clips)
        let previewScale = min(1, 1280 / max(full.width, full.height))
        let renderSize = CGSize(width: (full.width * previewScale).rounded(), height: (full.height * previewScale).rounded())

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        var cursor = CMTime.zero
        for (clip, source) in zip(clips, sources) {
            let trackEnd = source.trackRange.end
            let start = CMTimeMinimum(CMTime(seconds: clip.start, preferredTimescale: 600) + source.trackRange.start, trackEnd)
            let end = CMTimeMinimum(CMTime(seconds: clip.end, preferredTimescale: 600) + source.trackRange.start, trackEnd)
            let range = CMTimeRange(start: start, end: end)
            guard range.duration > .zero else { continue }

            try videoTrack.insertTimeRange(range, of: source.videoTrack, at: cursor)
            if let audioTrack {
                if let sourceAudio = source.audioTrack,
                   (try? audioTrack.insertTimeRange(range, of: sourceAudio, at: cursor)) != nil {
                    // Inserted.
                } else {
                    audioTrack.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: range.duration))
                }
            }
            layer.setTransform(placement(of: source, in: renderSize, fit: settings.fit), at: cursor)
            cursor = cursor + range.duration
        }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: cursor)
        instruction.layerInstructions = [layer]
        instruction.backgroundColor = CGColor(gray: 0, alpha: 1)

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        let fps = settings.outputFPS(for: clips)
        videoComposition.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
        videoComposition.instructions = [instruction]

        let item = AVPlayerItem(asset: composition)
        item.videoComposition = videoComposition
        return item
    }

    /// Turns a source frame upright, then scales and centers it in the finished frame (fit or fill).
    private static func placement(of source: SourceAsset, in render: CGSize, fit: EditFit) -> CGAffineTransform {
        let upright = CGRect(origin: .zero, size: source.naturalSize).applying(source.transform)
        let shown = CGSize(width: abs(upright.width), height: abs(upright.height))
        guard shown.width > 0, shown.height > 0 else { return source.transform }
        let scaleX = render.width / shown.width
        let scaleY = render.height / shown.height
        let scale = fit == .fit ? min(scaleX, scaleY) : max(scaleX, scaleY)
        let x = (render.width - shown.width * scale) / 2
        let y = (render.height - shown.height * scale) / 2
        return source.transform
            .concatenating(CGAffineTransform(translationX: -upright.minX, y: -upright.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: x, y: y))
    }

    // MARK: Playing and seeking

    func togglePlay(total: Double, playhead: Double) {
        guard mode == .playable, player.currentItem != nil else { return }
        if isPlaying {
            player.pause()
        } else {
            // From the start again when it's at the end.
            if playhead >= total - 0.05 { seek(to: 0) }
            player.play()
        }
    }

    func pause() {
        player.pause()
    }

    /// Moves the preview to a moment of the edit (the timeline sets the playhead itself).
    func seek(to time: Double) {
        guard mode == .playable, player.currentItem != nil else { return }
        seeker.seek(to: time)
    }

    /// Shows a source frame that may be outside the kept part, while a trim handle or the trim strip is dragged.
    func scrub(_ url: URL, at time: Double) {
        player.pause()
        scrub = (url, time)
        guard mode == .playable else { return }
        Task {
            if scrubURL != url {
                guard let source = await SourceAssetCache.shared.asset(for: url) else { return }
                scrubURL = url
                scrubPlayer.replaceCurrentItem(with: AVPlayerItem(asset: source.asset))
            }
            scrubSeeker.seek(to: time)
        }
    }

    func endScrub() {
        scrub = nil
    }
}

/// Seeks a player exactly, without piling up requests while the pointer moves: while one seek is running,
/// only the newest target is kept, and it's sought as soon as the running one ends.
@MainActor
private final class SmoothSeeker {
    private let player: AVPlayer
    private var busy = false
    private var next: Double?

    init(player: AVPlayer) {
        self.player = player
    }

    func seek(to time: Double) {
        next = time
        guard !busy else { return }
        run()
    }

    private func run() {
        guard let target = next else { return }
        next = nil
        busy = true
        player.seek(to: CMTime(seconds: max(0, target), preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            let seeker = self
            Task { @MainActor in seeker?.finished() }
        }
    }

    private func finished() {
        busy = false
        run()
    }
}
