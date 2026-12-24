import SwiftUI
import AppKit
import AVFoundation

private let secondsFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2)).grouping(.never)

/// Each source file gets its own color on the timeline, so clips cut from one file are easy to spot.
private let clipPalette: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .yellow, .red]

/// The yellow of trim handles (as in QuickTime).
private let handleColor = Color(red: 1.0, green: 0.78, blue: 0.1)

// MARK: - The Edit action

struct VideoEditPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout(canvasMinHeight: workspace.joinedResultOnShow == nil ? 520 : 0) {
            if let result = workspace.joinedResultOnShow {
                JoinedResultCanvas(url: result, kind: .video)
            } else {
                VideoEditCanvas(session: workspace.editSession)
            }
        } inspector: {
            VideoEditInspector(session: workspace.editSession)
        }
    }
}

// MARK: - Canvas: preview + timeline

private struct VideoEditCanvas: View {
    @ObservedObject var session: VideoEditSession
    @EnvironmentObject private var workspace: Workspace
    @StateObject private var controller = EditPreviewController()
    @State private var showResult = true
    @State private var keyMonitor: Any?

    private var videos: [ImageItem] { workspace.items.filter { $0.kind == .video } }

    /// The exported video, when it was made from one file. A video joined from several has a row of its own in the list.
    private var result: URL? {
        for item in videos where item.joinedResult == nil {
            if let url = resultURL(of: item), FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    var body: some View {
        Group {
            if videos.isEmpty {
                EmptyStateView(symbol: "film", title: "Add videos to edit them")
            } else if videos.contains(where: { $0.video == nil }) && session.clips.isEmpty {
                EmptyStateView(symbol: "film",
                               title: workspace.ffmpegAvailable ? "Reading the videos…" : "Install ffmpeg to read these videos",
                               spinner: workspace.ffmpegAvailable)
            } else {
                editor
            }
        }
        .onAppear {
            controller.onTime = { time in session.playhead = time }
            controller.currentPlayhead = { session.playhead }
            showSelectedVideo()
            controller.update(clips: session.clips, settings: workspace.videoEdit)
            installKeys()
        }
        .onDisappear {
            controller.stop()
            removeKeys()
        }
        .onChange(of: session.clips) { controller.update(clips: session.clips, settings: workspace.videoEdit) }
        .onChange(of: workspace.videoEdit) { controller.update(clips: session.clips, settings: workspace.videoEdit) }
        .onChange(of: result) { showResult = true }
        .onChange(of: workspace.isRunning) { _, running in if running { controller.pause() } }
        // Picking a video in the file list jumps to its first clip…
        .onChange(of: workspace.selectedID) { if showSelectedVideo() { seek(session.playhead) } }
        // …and the list follows the clip under the playhead.
        .onChange(of: session.currentClip?.sourceID) { _, id in
            if let id, workspace.selectedID != id { workspace.select(id) }
        }
    }

    private var editor: some View {
        VStack(spacing: 12) {
            if result != nil {
                Picker("Show", selection: $showResult) {
                    Text("Edit").tag(false)
                    Text("Result").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            if let result, showResult {
                MediaPlayerView(url: result) {
                    FramePreview(url: result, time: 0.5, height: nil)
                }
                .id(result)
                Text("This is the exported video. Switch to Edit to keep changing it, then click Update Video.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                EditPreviewSurface(controller: controller, session: session,
                                   outputSize: workspace.videoEdit.outputSize(for: session.clips))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onTapGesture { togglePlay() }

                if session.clips.count > 1 && videos.count > 1 {
                    Label("Your \(videos.count) videos are joined into one, in list order. Pick a clip on the timeline, or a video in the list, to trim, move or remove it.",
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if controller.mode == .stills {
                    Label("macOS can't play some of these files, so the preview shows still frames. The export isn't affected.",
                          systemImage: "play.slash")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                if session.clips.isEmpty {
                    VStack(spacing: 8) {
                        Text("No clips left").font(.headline).foregroundStyle(.secondary)
                        Button("Start Over") { session.reset() }
                    }
                    .padding(.vertical, 20)
                } else {
                    TransportBar(session: session, controller: controller, seek: seek, togglePlay: togglePlay)
                    if session.clips.count > 1 {
                        TimelineSection(session: session, seek: seek)
                    }
                    if let clip = session.currentClip {
                        VStack(alignment: .leading, spacing: 8) {
                            ClipBar(clip: clip, session: session, controller: controller, seek: seek)
                            TrimStrip(clip: clip, session: session, controller: controller, seek: seek)
                            ClipTimes(clip: clip, session: session, seek: seek)
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
        .padding(20)
    }

    // MARK: Playhead

    /// Moves the playhead to the first clip of the video that's selected in the list. False when it's there already.
    @discardableResult
    private func showSelectedVideo() -> Bool {
        guard let id = workspace.selectedID, session.currentClip?.sourceID != id,
              let clip = session.clips.first(where: { $0.sourceID == id }) else { return false }
        session.seek(clip: clip.id, sourceTime: clip.start)
        return true
    }

    private func seek(_ time: Double) {
        controller.pause()
        session.playhead = min(max(0, time), session.totalDuration)
        controller.seek(to: session.playhead)
    }

    private func togglePlay() {
        controller.togglePlay(total: session.totalDuration, playhead: session.playhead)
    }

    private func step(frames: Double) {
        let fps = session.currentClip?.info.fps ?? 30
        seek(session.playhead + frames / max(fps, 1))
    }

    // MARK: Keys

    /// Space, ←/→, I/O, ⌘B and ⌫ while the Edit action is open. Text fields and the file list keep their keys.
    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handleKey(event) ? nil : event }
        }
    }

    private func removeKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window = event.window, window.isKeyWindow, window.attachedSheet == nil,
              !(window.firstResponder is NSText),
              !workspace.isRunning, !(result != nil && showResult), !session.clips.isEmpty else { return false }
        // The file list keeps its own keys (⌫ removes a file, arrows move through it), except Space,
        // which plays and pauses here instead of opening Quick Look.
        if window.firstResponder is NSTableView && event.keyCode != 49 { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        switch (event.keyCode, flags) {
        case (49, []):                                   // Space
            togglePlay()
        case (123, []), (123, .shift):                   // ←, ⇧←
            step(frames: flags == .shift ? -(session.currentClip?.info.fps ?? 30) : -1)
        case (124, []), (124, .shift):                   // →, ⇧→
            step(frames: flags == .shift ? (session.currentClip?.info.fps ?? 30) : 1)
        case (51, []), (117, []):                        // ⌫, ⌦
            guard let clip = session.currentClip, session.clips.count > 1 else { return false }
            controller.pause()
            session.remove(clip.id)
            controller.seek(to: session.playhead)
        default:
            if flags == .command, key == "b" {
                controller.pause()
                session.splitAtPlayhead()
            } else if flags.isEmpty, key == "i" {
                controller.pause()
                session.setInAtPlayhead()
            } else if flags.isEmpty, key == "o" {
                controller.pause()
                session.setOutAtPlayhead()
            } else {
                return false
            }
        }
        return true
    }
}

// MARK: - The picture

private struct EditPreviewSurface: View {
    @ObservedObject var controller: EditPreviewController
    @ObservedObject var session: VideoEditSession
    let outputSize: CGSize

    var body: some View {
        ZStack {
            Color.black
            switch controller.mode {
            case .loading:
                ProgressView().controlSize(.small)
            case .playable:
                PlayerLayerView(player: controller.player)
            case .stills:
                if let clip = session.currentClip, let time = session.currentSourceTime {
                    FramePreview(url: clip.url, time: time, height: nil)
                }
            }
            if let scrub = controller.scrub {
                if controller.mode == .playable {
                    PlayerLayerView(player: controller.scrubPlayer)
                } else {
                    FramePreview(url: scrub.url, time: scrub.time, height: nil)
                }
            }
        }
        .aspectRatio(outputSize.width > 0 ? outputSize : CGSize(width: 16, height: 9), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 3)
        .accessibilityElement()
        .accessibilityLabel("Preview of the edit")
        .accessibilityAddTraits(.startsMediaSession)
    }
}

/// A plain picture of a player, without controls (the timeline below has them).
private struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerHost {
        let view = PlayerLayerHost()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: PlayerLayerHost, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

final class PlayerLayerHost: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - Play, time and clip buttons

private struct TransportBar: View {
    @ObservedObject var session: VideoEditSession
    @ObservedObject var controller: EditPreviewController
    let seek: (Double) -> Void
    let togglePlay: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                iconButton("backward.frame.fill", help: "Back one frame (←)") { stepFrame(-1) }
                iconButton(controller.isPlaying ? "pause.fill" : "play.fill",
                           help: controller.isPlaying ? "Pause (Space)" : "Play (Space)", size: 15) { togglePlay() }
                    .disabled(controller.mode != .playable)
                iconButton("forward.frame.fill", help: "Forward one frame (→)") { stepFrame(1) }
            }
            Text("\(formatTime(session.playhead)) / \(formatTime(session.totalDuration))")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button {
                controller.pause()
                session.reset()
                controller.seek(to: 0)
            } label: {
                Label("Start Over", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .help("Put back every video once, whole, in list order")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .floatingSurface(in: Capsule())
    }

    private func stepFrame(_ frames: Double) {
        let fps = session.currentClip?.info.fps ?? 30
        seek(session.playhead + frames / max(fps, 1))
    }

    private func iconButton(_ symbol: String, help: String, size: CGFloat = 13,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - The clips in order

/// Where each clip sits along the strip.
private struct SequenceLayout {
    let placed: [(clip: VideoClip, offset: Double)]
    let width: CGFloat
    static let gap: CGFloat = 3

    var total: Double { placed.reduce(0) { $0 + $1.clip.length } }

    var pointsPerSecond: CGFloat {
        let usable = width - Self.gap * CGFloat(max(0, placed.count - 1))
        return total > 0 ? max(usable, 1) / CGFloat(total) : 0
    }

    func x(ofClip index: Int) -> CGFloat {
        CGFloat(placed[index].offset) * pointsPerSecond + Self.gap * CGFloat(index)
    }

    func width(ofClip index: Int) -> CGFloat {
        max(4, CGFloat(placed[index].clip.length) * pointsPerSecond)
    }

    /// The x of a moment along the edit.
    func x(of time: Double) -> CGFloat {
        guard !placed.isEmpty else { return 0 }
        var index = placed.lastIndex { $0.offset <= time } ?? 0
        // Exactly at a boundary, the playhead belongs to the next clip.
        if index < placed.count - 1, time >= placed[index].offset + placed[index].clip.length { index += 1 }
        return x(ofClip: index) + CGFloat(time - placed[index].offset) * pointsPerSecond
    }

    /// The moment along the edit under an x.
    func time(at position: CGFloat) -> Double {
        guard !placed.isEmpty, pointsPerSecond > 0 else { return 0 }
        for index in placed.indices.reversed() where position >= x(ofClip: index) {
            let inside = Double((position - x(ofClip: index)) / pointsPerSecond)
            return placed[index].offset + min(max(0, inside), placed[index].clip.length)
        }
        return 0
    }
}

/// The whole edit: every clip in order. Click or drag anywhere on it to move the playhead.
/// The clip under the playhead is the one the clip bar below works on.
private struct TimelineSection: View {
    @ObservedObject var session: VideoEditSession
    let seek: (Double) -> Void
    @EnvironmentObject private var workspace: Workspace

    private let height: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Timeline").font(.subheadline.weight(.semibold))
                Text("\(session.clips.count) clips · \(formatTime(session.totalDuration))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text("Click or drag to move the playhead")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            GeometryReader { geometry in
                let layout = SequenceLayout(placed: session.placedClips, width: geometry.size.width)
                let current = session.currentClip?.id
                ZStack(alignment: .topLeading) {
                    ForEach(Array(layout.placed.enumerated()), id: \.element.clip.id) { index, entry in
                        clipTile(entry.clip, number: index + 1, width: layout.width(ofClip: index),
                                 isCurrent: entry.clip.id == current)
                            .offset(x: layout.x(ofClip: index))
                    }
                    playhead(at: layout.x(of: session.playhead))
                }
                .frame(width: geometry.size.width, height: height, alignment: .topLeading)
                // One gesture for the whole strip, in the strip's own coordinates: no clip can grab the drag.
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in seek(layout.time(at: drag.location.x)) })
                .pointerStyle(.horizontalText)
            }
            .frame(height: height)
            .contextMenu { clipMenu }
            .accessibilityElement()
            .accessibilityLabel("Timeline, \(session.clips.count) clips")
            .accessibilityValue("\(formatTime(session.playhead)) of \(formatTime(session.totalDuration))")
            .accessibilityAdjustableAction { direction in
                seek(session.playhead + (direction == .increment ? 1 : -1))
            }
        }
    }

    private func clipTile(_ clip: VideoClip, number: Int, width: CGFloat, isCurrent: Bool) -> some View {
        let color = sourceColor(clip)
        return ClipFilmstrip(url: clip.url, from: clip.start, to: clip.end, duration: clip.sourceDuration, height: height)
            .frame(width: width, height: height)
            .overlay(alignment: .topLeading) {
                if width > 22 {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(color, in: RoundedRectangle(cornerRadius: 4))
                        .padding(3)
                }
            }
            .opacity(isCurrent ? 1 : 0.75)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(isCurrent ? handleColor : color.opacity(0.8), lineWidth: isCurrent ? 3 : 1.5))
            .allowsHitTesting(false)
    }

    private func playhead(at x: CGFloat) -> some View {
        VStack(spacing: 0) {
            Triangle().fill(Color.white).frame(width: 11, height: 7)
            Rectangle().fill(Color.white).frame(width: 2, height: height + 2)
        }
        .shadow(color: .black.opacity(0.55), radius: 1.5)
        .offset(x: x - 5.5, y: -7)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var clipMenu: some View {
        if let clip = session.currentClip, let index = session.currentIndex {
            Text("Clip \(index + 1): \(clip.url.lastPathComponent)")
            Button("Move Earlier") { session.move(clip.id, by: -1) }.disabled(!session.canMove(clip.id, by: -1))
            Button("Move Later") { session.move(clip.id, by: 1) }.disabled(!session.canMove(clip.id, by: 1))
            Button("Split at Playhead") { session.splitAtPlayhead() }.disabled(!session.canSplit)
            Button("Duplicate") { session.duplicate(clip.id) }
            Divider()
            Button("Remove", role: .destructive) { session.remove(clip.id) }
        }
    }

    private func sourceColor(_ clip: VideoClip) -> Color {
        let sources = workspace.items.filter { $0.kind == .video }.map(\.id)
        let index = sources.firstIndex(of: clip.sourceID) ?? 0
        return clipPalette[index % clipPalette.count]
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// Which clip is being worked on, and what can be done to it, in words.
private struct ClipBar: View {
    let clip: VideoClip
    @ObservedObject var session: VideoEditSession
    @ObservedObject var controller: EditPreviewController
    let seek: (Double) -> Void

    var body: some View {
        let index = session.currentIndex ?? 0
        let many = session.clips.count > 1
        let title = VStack(alignment: .leading, spacing: 1) {
            Text(many ? "Clip \(index + 1) of \(session.clips.count)" : "Trim")
                .font(.subheadline.weight(.semibold))
            Text(many ? "\(clip.url.lastPathComponent) · drag the yellow handles to trim it"
                      : "Drag the yellow handles to choose the part to keep")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        // Buttons with words when there's room: beside the title, else under it, else icons only.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 8)
                actions(labels: true, many: many).fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                title
                actions(labels: true, many: many).fixedSize()
            }
            HStack(spacing: 8) {
                title
                Spacer(minLength: 8)
                actions(labels: false, many: many)
            }
        }
    }

    private func actions(labels: Bool, many: Bool) -> some View {
        HStack(spacing: 4) {
            if many {
                action("Earlier", "arrow.left", help: "Move this clip one place earlier", labels: labels) {
                    session.move(clip.id, by: -1)
                    controller.seek(to: session.playhead)
                }
                .disabled(!session.canMove(clip.id, by: -1))
                action("Later", "arrow.right", help: "Move this clip one place later", labels: labels) {
                    session.move(clip.id, by: 1)
                    controller.seek(to: session.playhead)
                }
                .disabled(!session.canMove(clip.id, by: 1))
            }
            action("Split", "scissors", help: "Cut this clip in two at the playhead (⌘B)", labels: labels) {
                controller.pause()
                session.splitAtPlayhead()
            }
            .disabled(!session.canSplit)
            action("Duplicate", "plus.square.on.square", help: "Add a copy of this clip right after it", labels: labels) {
                session.duplicate(clip.id)
            }
            if many {
                action("Remove", "trash", help: "Take this clip out of the video (⌫)", labels: labels) {
                    controller.pause()
                    session.remove(clip.id)
                    seek(session.playhead)
                }
            }
        }
        .controlSize(.small)
    }

    private func action(_ title: String, _ symbol: String, help: String, labels: Bool,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            if labels { Label(title, systemImage: symbol) } else { Image(systemName: symbol) }
        }
        .help(help)
        .accessibilityLabel(title)
    }
}

/// Frames from a stretch of a source, tiled across the space it's given.
private struct ClipFilmstrip: View {
    let url: URL
    let from: Double
    let to: Double
    let duration: Double
    let height: CGFloat
    @ObservedObject private var store = FilmstripStore.shared

    var body: some View {
        GeometryReader { geometry in
            let first = store.strips[url]?.first
            let aspect = first.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 16 / 9
            let tileWidth = max(12, height * aspect)
            let count = max(1, Int((geometry.size.width / tileWidth).rounded(.up)))
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { tile in
                    let time = from + (to - from) * (Double(tile) + 0.5) / Double(count)
                    Group {
                        if let frame = store.frame(url, at: time, duration: duration) {
                            Image(decorative: frame, scale: 1)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Color.gray.opacity(0.3)
                        }
                    }
                    .frame(width: tileWidth, height: height)
                    .clipped()
                }
            }
            .frame(width: geometry.size.width, height: height, alignment: .leading)
            .clipped()
        }
        .frame(height: height)
        .background(Color.black)
        .onAppear { store.request(url, duration: duration) }
    }
}

// MARK: - Trimming the current clip

/// The whole source of the current clip, with yellow handles around the part that's kept and the rest dimmed.
private struct TrimStrip: View {
    let clip: VideoClip
    @ObservedObject var session: VideoEditSession
    @ObservedObject var controller: EditPreviewController
    let seek: (Double) -> Void

    @State private var grab: Double?

    private let height: CGFloat = 56
    private let handleWidth: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let pps = width / CGFloat(max(clip.sourceDuration, 0.001))
            let startX = CGFloat(clip.start) * pps
            let endX = CGFloat(clip.end) * pps

            ZStack(alignment: .topLeading) {
                ClipFilmstrip(url: clip.url, from: 0, to: clip.sourceDuration, duration: clip.sourceDuration,
                              height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag in scrubBody(Double(drag.location.x / pps)) }
                        .onEnded { _ in controller.endScrub() })

                // The parts that are cut away.
                Color.black.opacity(0.6)
                    .frame(width: max(0, startX), height: height)
                    .allowsHitTesting(false)
                Color.black.opacity(0.6)
                    .frame(width: max(0, width - endX), height: height)
                    .offset(x: endX)
                    .allowsHitTesting(false)

                // The kept part: a yellow frame.
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(handleColor, lineWidth: 3)
                    .frame(width: max(handleWidth * 2, endX - startX), height: height)
                    .offset(x: startX)
                    .allowsHitTesting(false)

                handle(edge: .leading)
                    .offset(x: startX)
                    .gesture(handleDrag(isStart: true, pps: pps))
                handle(edge: .trailing)
                    .offset(x: max(startX + handleWidth, endX - handleWidth))
                    .gesture(handleDrag(isStart: false, pps: pps))

                if session.currentClip?.id == clip.id, let time = session.currentSourceTime, controller.scrub == nil {
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: height + 8)
                        .shadow(color: .black.opacity(0.5), radius: 1.5)
                        .offset(x: CGFloat(time) * pps - 1, y: -4)
                        .allowsHitTesting(false)
                }
                if let scrub = controller.scrub, scrub.url == clip.url {
                    Rectangle()
                        .fill(handleColor)
                        .frame(width: 2, height: height + 8)
                        .offset(x: CGFloat(scrub.time) * pps - 1, y: -4)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: height)
        .padding(.top, 4)
    }

    private func handle(edge: HorizontalEdge) -> some View {
        UnevenRoundedRectangle(cornerRadii: edge == .leading
                               ? .init(topLeading: 6, bottomLeading: 6)
                               : .init(bottomTrailing: 6, topTrailing: 6),
                               style: .continuous)
            .fill(handleColor)
            .frame(width: handleWidth, height: height)
            .overlay(
                Image(systemName: edge == .leading ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.black.opacity(0.65))
            )
            .contentShape(Rectangle().inset(by: -4))
            .pointerStyle(.columnResize)
            .help(edge == .leading ? "Drag to choose where this clip starts (I)" : "Drag to choose where this clip ends (O)")
            .accessibilityElement()
            .accessibilityLabel(edge == .leading ? "Clip start" : "Clip end")
            .accessibilityValue(formatTime(edge == .leading ? clip.start : clip.end))
            .accessibilityAdjustableAction { direction in
                let delta = (direction == .increment ? 1.0 : -1.0) / max(clip.info.fps, 1)
                if edge == .leading { session.setStart(clip.start + delta, of: clip.id) }
                else { session.setEnd(clip.end + delta, of: clip.id) }
            }
    }

    private func handleDrag(isStart: Bool, pps: CGFloat) -> some Gesture {
        // Window coordinates: the handle moves under the pointer, so its own coordinates would shift mid-drag.
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { drag in
                // The value when the handle was grabbed, plus how far the pointer has moved since.
                if grab == nil { grab = isStart ? currentStart : currentEnd }
                let time = (grab ?? 0) + Double(drag.translation.width / max(pps, 0.0001))
                if isStart {
                    session.setStart(time, of: clip.id)
                    controller.scrub(clip.url, at: currentStart)
                } else {
                    session.setEnd(time, of: clip.id)
                    controller.scrub(clip.url, at: max(currentStart, currentEnd - 1 / max(clip.info.fps, 1)))
                }
            }
            .onEnded { _ in
                grab = nil
                controller.endScrub()
                session.seek(clip: clip.id, sourceTime: isStart ? currentStart : currentEnd)
                seek(session.playhead)
            }
    }

    /// The clip as it is now (the `clip` value this view was made with may be a moment behind while dragging).
    private var currentStart: Double { session.clips.first { $0.id == clip.id }?.start ?? clip.start }
    private var currentEnd: Double { session.clips.first { $0.id == clip.id }?.end ?? clip.end }

    /// Inside the kept part the playhead follows; outside it, the frame there is shown without moving the playhead.
    private func scrubBody(_ time: Double) {
        let clamped = min(max(0, time), clip.sourceDuration)
        if clamped >= clip.start && clamped <= clip.end {
            controller.endScrub()
            session.seek(clip: clip.id, sourceTime: clamped)
            seek(session.playhead)
        } else {
            controller.scrub(clip.url, at: clamped)
        }
    }
}

/// Exact start and end of the current clip.
private struct ClipTimes: View {
    let clip: VideoClip
    @ObservedObject var session: VideoEditSession
    let seek: (Double) -> Void

    var body: some View {
        // The timeline's title says the whole length too, so that goes first when there's no room.
        ViewThatFits(in: .horizontal) {
            times(showsWholeEdit: session.clips.count > 1)
            times(showsWholeEdit: false)
        }
    }

    private func times(showsWholeEdit: Bool) -> some View {
        HStack(alignment: .top, spacing: showsWholeEdit ? 18 : 12) {
            timeField("Start", value: clip.start) { session.setStart($0, of: clip.id) }
            timeField("End", value: clip.end) { session.setEnd($0, of: clip.id) }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.clips.count > 1 ? "This clip" : "Keeping").font(.caption).foregroundStyle(.secondary)
                Text(formatTime(clip.length)).font(.title3.weight(.semibold).monospacedDigit())
                Text("of \(formatTime(clip.sourceDuration))").font(.caption).foregroundStyle(.secondary)
            }
            if showsWholeEdit {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Whole edit").font(.caption).foregroundStyle(.secondary)
                    Text(formatTime(session.totalDuration)).font(.title3.weight(.semibold).monospacedDigit())
                    Text("\(session.clips.count) clips").font(.caption).foregroundStyle(.secondary)
                }
            }
            Button("Undo Trim") {
                session.resetTrim(of: clip.id)
                session.seek(clip: clip.id, sourceTime: clip.start)
                seek(session.playhead)
            }
            .fixedSize()
            .disabled(!clip.isTrimmed)
        }
    }

    private func timeField(_ label: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(label, value: Binding(get: { value }, set: set), format: secondsFormat)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 72)
                Text("s").foregroundStyle(.secondary).fixedSize()
            }
        }
    }
}

// MARK: - Inspector: how the video is exported

private struct VideoEditInspector: View {
    @ObservedObject var session: VideoEditSession
    @EnvironmentObject private var workspace: Workspace

    private let heights: [(Int, String)] = [(2160, "4K"), (1440, "1440p"), (1080, "1080p"), (720, "720p"), (480, "480p")]
    private let frameRates = [24, 25, 30, 60]

    private var settings: VideoEditSettings { workspace.videoEdit }
    private var isFast: Bool { settings.mode == .fast && session.isSingleSource }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VideoActionHeader(action: .edit)

            if workspace.joinedResultOnShow != nil {
                InspectorNote("This is the new video. To change its clips, select one of the videos it's made from in the list.")
            }

            InspectorSection(title: "Method") {
                Picker("Method", selection: $workspace.videoEdit.mode) {
                    ForEach(EditMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if settings.mode == .fast && !session.isSingleSource {
                    InspectorNote("Clips from different videos have to be re-encoded to join, so this edit uses Precise.",
                                  symbol: "info.circle")
                } else {
                    InspectorNote(settings.mode == .precise
                                  ? "Cuts exactly where you chose, and lets you set the size, frame rate and format."
                                  : "Instant, with no quality loss, but a clip may start a moment early.")
                }
            }

            if !isFast {
                sizeSection
                shapeSection
                frameRateSection
                VideoCodecPicker(codec: $workspace.videoEdit.codec)
                InspectorSection(title: "File type") {
                    Picker("File type", selection: $workspace.videoEdit.container) {
                        ForEach(EditContainer.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                VideoQualityPicker(quality: $workspace.videoEdit.quality, codec: settings.codec)
                VideoSpeedPicker(speed: $workspace.videoEdit.speed)
            }

            Toggle("Keep the sound", isOn: $workspace.videoEdit.keepAudio)

            InspectorDetails(title: "Shortcuts") {
                Text("Space  Play or pause")
                Text("← →  One frame back or forward (⇧ for one second)")
                Text("I  O  Start or end the clip at the playhead")
                Text("⌘B  Split the clip at the playhead")
                Text("⌫  Remove the clip under the playhead")
            }
            InspectorDetails {
                Text("Every video in the list starts as one clip, in list order. Add more videos to join them.")
                Text("Right-click the timeline to copy, move or remove the clip under the playhead.")
                Text("Clips without sound get silence, so the sound stays in step.")
            }
        }
    }

    private var sizeSection: some View {
        let output = settings.outputSize(for: session.clips)
        // One clip is both the first and the largest, and then there is only a button for the first.
        let size = settings.size == .largestClip && session.clips.count < 2 ? .firstClip : settings.size
        return InspectorSection(title: "Size", trailing: "\(Int(output.width)) × \(Int(output.height))") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ChipButton(label: "First", selected: size == .firstClip) {
                    workspace.videoEdit.size = .firstClip
                }
                .accessibilityLabel("Size of the first clip")
                if session.clips.count > 1 {
                    ChipButton(label: "Largest", selected: size == .largestClip) {
                        workspace.videoEdit.size = .largestClip
                    }
                    .accessibilityLabel("Size of the largest clip")
                }
                ForEach(heights, id: \.0) { entry in
                    ChipButton(label: entry.1, selected: size == .height(entry.0)) {
                        workspace.videoEdit.size = .height(entry.0)
                    }
                }
            }
            InspectorNote("The shape follows the \(size == .largestClip ? "largest" : "first") clip.")
        }
    }

    private var shapeSection: some View {
        InspectorSection(title: "Clips of a different shape") {
            Picker("Clips of a different shape", selection: $workspace.videoEdit.fit) {
                ForEach(EditFit.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            InspectorNote(session.hasMixedShapes
                          ? "Your clips have different shapes, such as portrait and landscape. The preview shows the result."
                          : "All your clips have the same shape, so this only matters if you add one that doesn't.")
        }
    }

    private var frameRateSection: some View {
        let first = session.clips.first.map { Int($0.info.fps.rounded()) }
        return InspectorSection(title: "Frame rate") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 6)], spacing: 6) {
                ChipButton(label: first.map { "First (\($0))" } ?? "First clip", selected: settings.fps == 0) {
                    workspace.videoEdit.fps = 0
                }
                ForEach(frameRates, id: \.self) { rate in
                    ChipButton(label: "\(rate) fps", selected: settings.fps == rate) {
                        workspace.videoEdit.fps = rate
                    }
                }
            }
        }
    }
}
