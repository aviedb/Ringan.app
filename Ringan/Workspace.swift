import Foundation
import AppKit
import Combine

/// Files that were dropped while they don't fit what's already in the window (the other kind, or both kinds).
/// The user is asked which kind to work with.
struct PendingDrop: Identifiable {
    let id = UUID()
    let images: [URL]
    let videos: [URL]
    let pdfs: [URL]
}

/// State of the main window: the dropped files (images and videos), the chosen action and its settings.
/// The actual work lives in `ImageProcessor` and `VideoProcessor`.
@MainActor
final class Workspace: ObservableObject {
    let app: AppState

    @Published var items: [ImageItem] = []
    @Published var selectedID: UUID?
    /// Which kind of file the actions apply to. Dropping both kinds shows a switch.
    @Published var activeKind: MediaKind = .image

    // Image actions
    @Published var action: ImageAction?
    @Published var optimize = OptimizeSettings()
    @Published var compress = CompressSettings()
    @Published var convert = ConvertSettings()
    @Published var resize = ResizeSettings()
    @Published var rotate = RotateSettings()
    @Published var beautify = BeautifySettings()
    @Published var cropSettings = CropSettings()
    /// Crop rectangle per image, in oriented image pixels.
    @Published var cropRects: [UUID: CGRect] = [:]
    @Published var cropPreview: CGImage?

    // Video actions
    @Published var videoAction: VideoAction?
    @Published var videoOptimize = VideoOptimizeSettings()
    @Published var videoCompress = VideoCompressSettings()
    @Published var videoDownscale = VideoDownscaleSettings()
    @Published var videoConvert = VideoConvertSettings()
    @Published var videoTrim = VideoTrimSettings()
    @Published var frameSettings = FrameSettings()
    @Published var frameFormat = ConvertSettings(target: "png", useOther: false, otherExtension: "", quality: 90)

    // PDF actions
    @Published var pdfAction: PDFAction?
    @Published var pdfOptimize = PDFOptimizeSettings()
    @Published var pdfCompress = PDFCompressSettings()
    @Published var pdfToImages = PDFToImagesSettings()
    /// Drag-and-drop order for the Organize action.
    @Published var mergeSession = MergeSession()
    /// Which pages of each PDF become images (PDF to images).
    @Published var pageSelection = PageSelectionSession()

    /// The part to keep, per video. A video with no entry is untouched.
    @Published var trimRanges: [UUID: TimeRange] = [:]
    @Published var frameTimes: [UUID: Double] = [:]

    @Published var pendingDrop: PendingDrop?
    /// Where "Save" puts the results. nil means next to each original.
    @Published var outputFolder: URL?
    @Published var isRunning = false
    /// Finished results wait in a temporary folder (one per file) until the user copies or saves them.
    @Published private(set) var stagedDirs: [UUID: URL] = [:]
    /// The small "Copied to clipboard" / "Saved to …" message.
    @Published var toast: Toast?
    @Published var notice: String?
    /// True for a couple of seconds after the first Esc, while a second Esc will clear the files.
    @Published private(set) var escConfirmPending = false
    private var escConfirmTask: Task<Void, Never>?
    @Published private(set) var writableFormats: Set<String> = []
    @Published private(set) var ffmpegEncoders: Set<String> = []

    private var ffmpegRunner: FFmpegRunner?
    /// The window was closed while a run was still going. The list is cleared as soon as the run ends.
    private var clearWhenRunFinishes = false

    /// Every run writes its results under here, in its own folder.
    private static let stagingRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("Ringan-results", isDirectory: true)
    /// Pictures pasted from the clipboard (screenshots, "Copy image") have no file yet, so they are written here.
    private static let pastedRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("Ringan-pasted", isDirectory: true)
    private var stagingRun: URL?
    /// The run folder the clipboard was last filled from, and the clipboard's change count right after that.
    /// While the count is unchanged, the clipboard still points at files in that folder.
    private var clipboardRun: URL?
    private var clipboardChangeCount: Int?

    init(app: AppState) {
        self.app = app
    }

    // MARK: - Temporary files

    /// Everything this app puts in the system temporary folder starts with this.
    private static let temporaryPrefix = "Ringan-"

    /// Removes all of the app's temporary files: unsaved results, pasted pictures, and work folders that a
    /// crash left behind. Runs at launch, and at quit (where `keptRun` protects files the clipboard points at).
    static func removeTemporaryFiles(keeping keptRun: String? = nil) {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.lastPathComponent.hasPrefix(temporaryPrefix) {
            if let keptRun, entry.lastPathComponent == stagingRoot.lastPathComponent {
                let runs = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
                for run in runs where run.lastPathComponent != keptRun { try? fm.removeItem(at: run) }
            } else {
                try? fm.removeItem(at: entry)
            }
        }
    }

    func cleanUpOnQuit() {
        var keptRun: String?
        if let run = clipboardRun, clipboardChangeCount == NSPasteboard.general.changeCount {
            keptRun = run.lastPathComponent
        }
        Self.removeTemporaryFiles(keeping: keptRun)
    }

    /// Deletes pasted pictures that are no longer in the list, so they don't pile up while the app keeps running.
    private func purgeUnusedPastedFiles() {
        var inUse = Set(items.map { $0.url.resolvingSymlinksInPath().path })
        if let pending = pendingDrop {
            for url in pending.images + pending.videos { inUse.insert(url.resolvingSymlinksInPath().path) }
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.pastedRoot,
                                                                  includingPropertiesForKeys: nil)) ?? []
        for file in files where !inUse.contains(file.resolvingSymlinksInPath().path) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - Derived

    var selectedItem: ImageItem? {
        items.first { $0.id == selectedID }
    }

    private func index(of id: UUID) -> Int? {
        items.firstIndex { $0.id == id }
    }

    var hasImages: Bool { items.contains { $0.kind == .image } }
    var hasVideos: Bool { items.contains { $0.kind == .video } }
    var hasPDFs: Bool { items.contains { $0.kind == .pdf } }
    var imageCount: Int { items.filter { $0.kind == .image }.count }
    var videoCount: Int { items.filter { $0.kind == .video }.count }
    var pdfCount: Int { items.filter { $0.kind == .pdf }.count }

    /// "3 images", "2 videos", "3 PDFs" or combinations like "3 images · 2 videos".
    var countText: String {
        var parts: [String] = []
        if imageCount > 0 { parts.append(imageCount == 1 ? "1 image" : "\(imageCount) images") }
        if videoCount > 0 { parts.append(videoCount == 1 ? "1 video" : "\(videoCount) videos") }
        if pdfCount > 0 { parts.append(pdfCount == 1 ? "1 PDF" : "\(pdfCount) PDFs") }
        return parts.joined(separator: " · ")
    }

    var ffmpegAvailable: Bool { ExternalTool.ffmpeg != nil }

    /// Formats offered as one-tap choices in Convert (filtered to what magick can actually write).
    var convertChoices: [String] {
        let curated = ["jpg", "png", "webp", "heic", "avif", "tiff", "gif", "bmp", "ico", "jp2", "jxl"]
        guard !writableFormats.isEmpty else { return curated }
        return curated.filter { writableFormats.contains($0.uppercased()) }
    }

    var canWriteWebP: Bool {
        writableFormats.isEmpty || writableFormats.contains("WEBP")
    }

    /// Video Convert targets this ffmpeg can actually produce.
    var availableVideoFormats: [VideoFormat] {
        guard !ffmpegEncoders.isEmpty else { return VideoFormat.allCases }
        return VideoFormat.allCases.filter { format in
            format.requiredEncoders.allSatisfy { ffmpegEncoders.contains($0) }
        }
    }

    // MARK: Run bar helpers

    var hasAction: Bool {
        switch activeKind {
        case .image: return action != nil
        case .video: return videoAction != nil
        case .pdf: return pdfAction != nil
        }
    }

    var runVerb: String {
        switch activeKind {
        case .image: return action?.verb ?? "Run"
        case .video: return videoAction?.verb ?? "Run"
        case .pdf: return pdfAction?.verb ?? "Run"
        }
    }

    /// "image(s)", "video(s)" or "PDF(s)" for the Run button.
    var runNounSingular: String {
        switch activeKind {
        case .image: return "image"
        case .video: return "video"
        case .pdf: return "PDF"
        }
    }
    var runNounPlural: String {
        switch activeKind {
        case .image: return "images"
        case .video: return "videos"
        case .pdf: return "PDFs"
        }
    }

    /// The command-line tool the current mode needs is available.
    var toolsReady: Bool {
        switch activeKind {
        case .image: return app.runner != nil
        case .video: return ffmpegAvailable
        case .pdf:
            // Organizing is qpdf only, PDF to images is Ghostscript only, and the rest use both.
            switch pdfAction {
            case .organize?: return ExternalTool.qpdf != nil
            case .toImages?: return ExternalTool.gs != nil
            default: return ExternalTool.gs != nil && ExternalTool.qpdf != nil
            }
        }
    }

    func isTrimModified(_ item: ImageItem) -> Bool {
        guard let range = trimRanges[item.id], let duration = item.video?.duration else { return false }
        return range.start > 0.01 || range.end < duration - 0.01
    }

    /// Trim and Export frame are edits to ONE clip, so they work on the selected video only.
    var videoActionIsSingle: Bool {
        videoAction == .trim || videoAction == .frame
    }

    /// How many files the current action would touch.
    var runCount: Int {
        switch activeKind {
        case .video:
            switch videoAction {
            case .trim?:
                if let item = selectedItem, item.kind == .video, isTrimModified(item) { return 1 }
                return 0
            case .frame?:
                return selectedItem?.kind == .video ? 1 : 0
            default:
                return videoCount
            }
        case .image:
            if action == .crop { return items.filter { $0.kind == .image && cropRects[$0.id] != nil }.count }
            return imageCount
        case .pdf:
            return pdfCount
        }
    }

    /// The text on the Run button.
    var runLabel: String {
        guard hasAction else { return "Choose an action" }
        if isRunning { return "Working…" }
        if activeKind == .video {
            switch videoAction {
            case .trim?: return "Trim this video"
            case .frame?: return frameSettings.evenly ? "Export \(frameSettings.count) frames" : "Export this frame"
            default: break
            }
        }
        if activeKind == .pdf, pdfAction == .organize { return "Create PDF" }
        let count = runCount
        return "\(runVerb) \(count) \(count == 1 ? runNounSingular : runNounPlural)"
    }

    var hasResults: Bool {
        items.contains { item in
            guard item.kind == activeKind else { return false }
            if case .done = item.status { return true }
            return false
        }
    }

    /// Some actions have nothing to do until a change is made first (Rotate & flip, before any button is pressed,
    /// or PDF to images with no page picked).
    var hasWorkToDo: Bool {
        if activeKind == .image, action == .rotate { return !rotate.isUnchanged }
        if activeKind == .pdf, pdfAction == .toImages { return pageSelection.totalSelected > 0 }
        return true
    }

    /// How many results are finished but not yet copied or saved.
    var pendingCount: Int {
        items.filter { item in
            guard item.kind == activeKind, stagedDirs[item.id] != nil else { return false }
            if case .done = item.status { return true }
            return false
        }.count
    }

    var hasPendingResults: Bool { pendingCount > 0 }

    /// True while this item's result is still in the temporary folder (not saved anywhere yet).
    func isStaged(_ id: UUID) -> Bool { stagedDirs[id] != nil }

    /// Some files in the list came from the clipboard, so they have no folder of their own to save next to.
    var hasTemporaryOriginals: Bool {
        items.contains { $0.kind == activeKind && isTemporary($0.url) }
    }

    private var processorSettings: ProcessorSettings {
        var settings = ProcessorSettings()
        settings.optimize = optimize
        settings.compress = compress
        settings.convert = convert
        settings.resize = resize
        settings.rotate = rotate
        settings.beautify = beautify
        return settings
    }

    private func job(for item: ImageItem) -> ImageJob {
        ImageJob(url: item.url, byteSize: item.byteSize, pixelSize: item.pixelSize, cropRect: cropRects[item.id])
    }

    var commandPreview: String {
        guard activeKind == .image,
              let action, action != .compress, action != .optimize,
              let item = (selectedItem?.kind == .image ? selectedItem : nil) ?? items.first(where: { $0.kind == .image }),
              let plan = try? ImageProcessor.makePlan(action: action,
                                                      settings: processorSettings,
                                                      job: job(for: item),
                                                      writableFormats: writableFormats) else { return "" }
        let arguments = plan.arguments(firstFrame(item.url.path), "<output>")
        return (["magick"] + arguments).map(shellQuote).joined(separator: " ")
    }

    // MARK: - Adding / removing files

    /// Ringan works with ONE kind of file at a time, because images, videos and PDFs use different tools.
    /// Files of the kind already in the list are added. If a different kind (or several) arrives, we ask.
    func add(_ urls: [URL]) {
        guard !isRunning else { return }
        let collected = MediaFiles.collect(from: urls)
        let existing = Set(items.map { $0.url })
        let images = collected.images.filter { !existing.contains($0) }
        let videos = collected.videos.filter { !existing.contains($0) }
        let pdfs = collected.pdfs.filter { !existing.contains($0) }

        notice = collected.skipped > 0
            ? "\(collected.skipped) unsupported file\(collected.skipped == 1 ? "" : "s") skipped."
            : nil
        guard !(images.isEmpty && videos.isEmpty && pdfs.isEmpty) else { return }

        if let current = items.first?.kind {
            let matches: [URL]
            switch current {
            case .image: matches = images
            case .video: matches = videos
            case .pdf: matches = pdfs
            }
            if !matches.isEmpty {
                append(matches, kind: current)
            }
            let hasOthers = (current != .image && !images.isEmpty) ||
                            (current != .video && !videos.isEmpty) ||
                            (current != .pdf && !pdfs.isEmpty)
            if hasOthers {
                pendingDrop = PendingDrop(images: images, videos: videos, pdfs: pdfs)
            }
            return
        }

        let nonEmpty: [([URL], MediaKind)] = [
            (images, .image), (videos, .video), (pdfs, .pdf)
        ].filter { !$0.0.isEmpty }

        if nonEmpty.count > 1 {
            pendingDrop = PendingDrop(images: images, videos: videos, pdfs: pdfs)
        } else if let (urls, kind) = nonEmpty.first {
            append(urls, kind: kind)
        }
    }

    private func append(_ urls: [URL], kind: MediaKind) {
        guard !urls.isEmpty else { return }
        let newItems = urls.map { ImageItem(url: $0, byteSize: fileSize($0), kind: kind) }

        discardStaging()
        for i in items.indices { items[i].status = .idle }
        items.append(contentsOf: newItems)
        activeKind = kind
        if selectedItem == nil { selectedID = items.first?.id }

        let ids = newItems.map { $0.id }
        Task {
            await loadFormatsIfNeeded()
            await loadEncodersIfNeeded()
            await loadMetadata(for: ids)
        }
        syncPDFSessions()
    }

    /// The user's answer to the "images, videos or PDFs?" question.
    func resolveDrop(_ pending: PendingDrop, choose kind: MediaKind) {
        pendingDrop = nil
        let urls: [URL]
        switch kind {
        case .image: urls = pending.images
        case .video: urls = pending.videos
        case .pdf: urls = pending.pdfs
        }
        guard !urls.isEmpty, !isRunning else { return }
        if items.first?.kind == kind {
            append(urls, kind: kind)
        } else {
            replaceAll(with: urls, kind: kind)
        }
    }

    private func replaceAll(with urls: [URL], kind: MediaKind) {
        discardStaging()
        items = []
        selectedID = nil
        cropRects = [:]
        trimRanges = [:]
        frameTimes = [:]
        cropPreview = nil
        action = nil
        videoAction = nil
        pdfAction = nil
        mergeSession = MergeSession()
        pageSelection = PageSelectionSession()
        append(urls, kind: kind)
        purgeUnusedPastedFiles()
    }

    /// Where each finished file went, so the next edit can start from the results.
    var resultOutputs: [URL] {
        let outputs: [URL?] = items.map { item in
            if case .done(let output, _, _, _) = item.status { return output }
            return nil
        }
        return outputs.compactMap { $0 }
    }

    /// Replaces the list with the results, so they can be edited further (for example convert, then crop).
    func continueWithResults() {
        guard !isRunning else { return }
        let collected = MediaFiles.collect(from: resultOutputs)
        if !collected.videos.isEmpty {
            replaceAll(with: collected.videos, kind: .video)
        } else if !collected.images.isEmpty {
            replaceAll(with: collected.images, kind: .image)
        } else if !collected.pdfs.isEmpty {
            replaceAll(with: collected.pdfs, kind: .pdf)
        } else {
            notice = "These results can't be edited further here."
        }
    }

    func remove(_ id: UUID) {
        guard !isRunning else { return }
        cancelEscConfirm()
        discardStaging()
        items.removeAll { $0.id == id }
        purgeUnusedPastedFiles()
        cropRects[id] = nil
        trimRanges[id] = nil
        frameTimes[id] = nil
        if selectedID == id {
            selectedID = items.first(where: { $0.kind == activeKind })?.id ?? items.first?.id
            refreshCropPreview()
        }
        if !items.contains(where: { $0.kind == activeKind }), let first = items.first {
            activeKind = first.kind
        }
        if items.isEmpty {
            action = nil
            videoAction = nil
            pdfAction = nil
        }
        syncPDFSessions()
    }

    /// Esc clears the files. With `confirm`, the first press only arms it and a second press within a few seconds clears.
    /// Returns false when there was nothing to do, so the key press can pass through.
    func handleEscape(confirm: Bool) -> Bool {
        guard !items.isEmpty, !isRunning else { return false }
        if !confirm || escConfirmPending {
            cancelEscConfirm()
            clearAll()
            return true
        }
        escConfirmPending = true
        escConfirmTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.escConfirmPending = false
        }
        return true
    }

    func cancelEscConfirm() {
        escConfirmTask?.cancel()
        escConfirmTask = nil
        escConfirmPending = false
    }

    func clearAll() {
        guard !isRunning else { return }
        discardStaging()
        items = []
        selectedID = nil
        cropRects = [:]
        trimRanges = [:]
        frameTimes = [:]
        cropPreview = nil
        action = nil
        videoAction = nil
        pdfAction = nil
        mergeSession = MergeSession()
        pageSelection = PageSelectionSession()
        rotate = RotateSettings()
        notice = nil
        purgeUnusedPastedFiles()
    }

    /// The window was closed (⌘W or the red button): forget every image and video, so the next time starts clean.
    func resetForClosedWindow() {
        pendingDrop = nil
        toast = nil
        notice = nil
        if isRunning {
            // Don't pull the list out from under a run. It is cleared the moment the run ends.
            clearWhenRunFinishes = true
            cancel()
        } else {
            clearAll()
        }
    }

    /// The window was opened again before a run that was waiting to clear the list had ended.
    func cancelPendingClear() {
        clearWhenRunFinishes = false
    }

    private func finishPendingClear() {
        guard clearWhenRunFinishes else { return }
        clearWhenRunFinishes = false
        clearAll()
    }

    func select(_ id: UUID) {
        guard selectedID != id else { return }
        selectedID = id
        if let item = items.first(where: { $0.id == id }), item.kind != activeKind {
            activeKind = item.kind
        }
        if action == .crop { refreshCropPreview() }
    }

    func choose(_ newAction: ImageAction) {
        action = newAction
        if newAction == .crop {
            refreshCropPreview()
        } else {
            cropPreview = nil     // the large preview isn't needed outside Crop
        }
    }

    func chooseVideo(_ newAction: VideoAction) {
        videoAction = newAction
    }

    func choosePDF(_ newAction: PDFAction) {
        pdfAction = newAction
        syncPDFSessions()
    }

    /// Keeps the Organize and PDF to images pickers in step with the PDFs currently in the window.
    func syncPDFSessions() {
        let urls = items.filter { $0.kind == .pdf }.map { $0.url }
        switch pdfAction {
        case .organize?: mergeSession.sync(with: urls)
        case .toImages?: pageSelection.sync(with: urls)
        default: break
        }
    }

    /// Puts the files and pages in Organize back to how they were added.
    func resetMergeSession() {
        mergeSession.reset(with: items.filter { $0.kind == .pdf }.map { $0.url })
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK { outputFolder = panel.url }
    }

    func revealResults() {
        let outputs: [URL] = items.compactMap {
            guard $0.kind == activeKind else { return nil }
            if case .done(let output, _, _, _) = $0.status { return output }
            return nil
        }
        if !outputs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Metadata, thumbnails, previews

    private func loadFormatsIfNeeded() async {
        guard writableFormats.isEmpty, let runner = app.runner else { return }
        if let listing = try? await runner.run(["-list", "format"]) {
            writableFormats = ImageFiles.writableFormats(from: listing)
        }
    }

    private func loadEncodersIfNeeded() async {
        guard hasVideos, ffmpegEncoders.isEmpty, let ffmpeg = ExternalTool.ffmpeg else { return }
        if let result = try? await MagickRunner(executable: ffmpeg).execute(["-hide_banner", "-encoders"]),
           result.status == 0 {
            ffmpegEncoders = FFmpegCapabilities.encoders(from: result.stdout)
        }
    }

    private func loadMetadata(for ids: [UUID]) async {
        for id in ids {
            guard let item = items.first(where: { $0.id == id }) else { continue }
            if item.kind == .video {
                await loadVideoMetadata(id: id, url: item.url)
                continue
            }
            let url = item.url

            // PDFs can't be read by ImageIO, so use PDFKit for their first page.
            let kind = item.kind
            let box = await Task.detached(priority: .utility) {
                let image = kind == .pdf
                    ? ImagePreview.pdfFirstPage(url: url, maxPixel: 240)
                    : ImagePreview.cgImage(url: url, maxPixel: 240)
                return SendableBox(value: image)
            }.value
            if let cg = box.value, let i = index(of: id) {
                items[i].thumbnail = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }

            if item.kind == .image, let runner = app.runner, let size = await pixelSize(of: url, runner: runner), let i = index(of: id) {
                items[i].pixelSize = size
            }
        }
        if action == .crop { refreshCropPreview() }
    }

    private func loadVideoMetadata(id: UUID, url: URL) async {
        var info: VideoInfo?
        if let ffprobe = ExternalTool.ffprobe {
            info = await VideoProbe.probe(url: url, ffprobe: ffprobe)
            if let info, let i = index(of: id) {
                items[i].video = info
                items[i].pixelSize = CGSize(width: info.width, height: info.height)
            }
        }
        if let ffmpeg = ExternalTool.ffmpeg {
            // A frame a little way in is usually more telling than the very first (often black) one.
            let moment = min(1.0, (info?.duration ?? 2) * 0.1)
            if let cg = await FrameGrabber.frame(url: url, at: moment, maxWidth: 240, ffmpeg: ffmpeg),
               let i = index(of: id) {
                items[i].thumbnail = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
    }

    /// Size after auto-orient, exactly as magick will see it when cropping.
    private func pixelSize(of url: URL, runner: MagickRunner) async -> CGSize? {
        do {
            let output = try await InputResolver.withPaths([url]) { paths in
                try await runner.run([firstFrame(paths[0]), "-auto-orient", "-format", "%w %h", "info:"])
            }
            let numbers = output
                .split(whereSeparator: { $0 == " " || $0 == "\n" })
                .compactMap { Double($0) }
            if numbers.count >= 2, numbers[0] > 0, numbers[1] > 0 {
                return CGSize(width: numbers[0], height: numbers[1])
            }
        } catch {
            return nil
        }
        return nil
    }

    func refreshCropPreview() {
        guard let id = selectedID, let item = items.first(where: { $0.id == id }), item.kind == .image else {
            cropPreview = nil
            return
        }
        let url = item.url
        cropPreview = nil
        Task {
            let box = await Task.detached(priority: .userInitiated) {
                SendableBox(value: ImagePreview.cgImage(url: url, maxPixel: 1800))
            }.value
            var image = box.value
            if image == nil, let runner = app.runner {
                image = await magickPreview(url: url, runner: runner)
            }
            if selectedID == id { cropPreview = image }
        }
    }

    /// Fallback when ImageIO can't decode a file: let magick render a PNG preview.
    private func magickPreview(url: URL, runner: MagickRunner) async -> CGImage? {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("Ringan-preview-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            try await InputResolver.withPaths([url]) { paths in
                try await runner.run([firstFrame(paths[0]), "-auto-orient", "-resize", "1800x1800>", temp.path])
            }
        } catch {
            return nil
        }
        return ImagePreview.cgImage(url: temp, maxPixel: 1800)
    }

    // MARK: - Crop helpers

    /// Called after the aspect ratio changes: reshape the current crop to the new ratio.
    func applyRatioChange() {
        guard let item = selectedItem, let size = item.pixelSize,
              let ratio = cropSettings.ratio(imageSize: size) else { return }
        let bounds = CGRect(origin: .zero, size: size)
        let base = cropRects[item.id] ?? bounds
        cropRects[item.id] = CropGeometry.fit(ratio: ratio, in: base, bounds: bounds)
    }

    /// Swap landscape/portrait: rotate the crop box around its center, then re-fit.
    func swapCropOrientation() {
        cropSettings.swapped.toggle()
        guard let item = selectedItem, let size = item.pixelSize else { return }
        let bounds = CGRect(origin: .zero, size: size)
        guard let current = cropRects[item.id] else { applyRatioChange(); return }

        var w = current.height
        var h = current.width
        let factor = min(1, bounds.width / w, bounds.height / h)
        w *= factor
        h *= factor
        var swapped = CGRect(x: current.midX - w / 2, y: current.midY - h / 2, width: w, height: h)
        swapped = CropGeometry.clampOrigin(swapped, in: bounds)

        if let ratio = cropSettings.ratio(imageSize: size) {
            swapped = CropGeometry.fit(ratio: ratio, in: swapped, bounds: bounds)
        }
        cropRects[item.id] = swapped
    }

    func resetCrop() {
        guard let id = selectedID else { return }
        cropRects[id] = nil
    }

    /// Copies the selected image's crop to every image, proportionally.
    func applyCropToAll() {
        guard let item = selectedItem, let size = item.pixelSize, let r = cropRects[item.id] else { return }
        let n = CGRect(x: r.minX / size.width, y: r.minY / size.height,
                       width: r.width / size.width, height: r.height / size.height)
        for other in items where other.kind == .image {
            guard let s = other.pixelSize else { continue }
            cropRects[other.id] = CGRect(x: n.minX * s.width, y: n.minY * s.height,
                                         width: n.width * s.width, height: n.height * s.height)
        }
    }

    // MARK: - Video helpers

    func trimRange(for item: ImageItem) -> TimeRange {
        let duration = item.video?.duration ?? 0
        return trimRanges[item.id] ?? TimeRange(start: 0, end: duration)
    }

    func setTrim(_ range: TimeRange, for id: UUID) {
        trimRanges[id] = range
    }

    func resetTrim(for id: UUID) {
        trimRanges[id] = nil
    }

    func frameTime(for item: ImageItem) -> Double {
        frameTimes[item.id] ?? min(1, (item.video?.duration ?? 0) * 0.1)
    }

    func setFrameTime(_ time: Double, for item: ImageItem) {
        let duration = item.video?.duration ?? 0
        frameTimes[item.id] = min(max(0, time), max(0, duration - 0.05))
    }

    /// After installing ffmpeg: look for the tools again and read any videos that couldn't be read before.
    func refreshVideoTools() {
        objectWillChange.send()
        Task {
            await loadEncodersIfNeeded()
            let unread = items.filter { $0.kind == .video && $0.video == nil }.map { $0.id }
            await loadMetadata(for: unread)
        }
    }

    // MARK: - Paste from the clipboard

    /// Adds what is on the clipboard: files copied in Finder, or a picture (a screenshot, or "Copy image" in a browser).
    func pasteFromClipboard() {
        guard !isRunning else { return }
        let pasteboard = NSPasteboard.general

        var urls = (pasteboard.readObjects(forClasses: [NSURL.self],
                                           options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        // Results that were copied from this app and pasted back: work on a copy, because the originals are temporary.
        urls = urls.map { isInside($0, Self.stagingRoot) ? (copyToPasted($0) ?? $0) : $0 }

        if urls.isEmpty, let picture = writePastedPicture(from: pasteboard) {
            urls = [picture]
        }
        guard !urls.isEmpty else {
            notice = "The clipboard has no images, videos or PDFs to paste."
            return
        }
        add(urls)
    }

    private func writePastedPicture(from pasteboard: NSPasteboard) -> URL? {
        var png = pasteboard.data(forType: .png)
        if png == nil,
           let tiff = pasteboard.data(forType: .tiff),
           let representation = NSBitmapImageRep(data: tiff) {
            png = representation.representation(using: .png, properties: [:])
        }
        guard let png else { return nil }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        var reserved = Set<String>()
        do {
            try FileManager.default.createDirectory(at: Self.pastedRoot, withIntermediateDirectories: true)
            let url = OutputNaming.uniqueURL(directory: Self.pastedRoot,
                                             stem: "Pasted image \(formatter.string(from: Date()))",
                                             ext: "png",
                                             reserved: &reserved)
            try png.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private func copyToPasted(_ url: URL) -> URL? {
        var reserved = Set<String>()
        do {
            try FileManager.default.createDirectory(at: Self.pastedRoot, withIntermediateDirectories: true)
            let copy = OutputNaming.uniqueURL(directory: Self.pastedRoot,
                                              stem: url.deletingPathExtension().lastPathComponent,
                                              ext: url.pathExtension,
                                              reserved: &reserved)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    private func isInside(_ url: URL, _ folder: URL) -> Bool {
        url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/")
    }

    /// Pasted pictures and results pasted back live in temporary folders, so "next to the original" would be there too.
    private func isTemporary(_ url: URL) -> Bool {
        isInside(url, Self.pastedRoot) || isInside(url, Self.stagingRoot)
    }

    /// Where "Save" puts a result when no folder was chosen. Pasted pictures go to Downloads.
    private func defaultDestination(for original: URL) -> URL {
        guard isTemporary(original),
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        else { return original.deletingLastPathComponent() }
        return downloads
    }

    // MARK: - Results: copy or save

    /// Results are first written to a temporary folder. When the user picks "Copy to clipboard" or "Save",
    /// they are copied or moved from there. So nothing lands next to the originals until the user says so.
    private func beginStagingRun() -> URL {
        let folder = Self.stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        stagingRun = folder
        return folder
    }

    private func stagingFolder(for id: UUID, in runFolder: URL) throws -> URL {
        let folder = runFolder.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Every file an item produced (exporting several frames makes several), with the main one first.
    private func stagedFiles(in folder: URL, main: URL) -> [URL] {
        var files = ((try? FileManager.default.contentsOfDirectory(at: folder,
                                                                   includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if let position = files.firstIndex(where: { $0.lastPathComponent == main.lastPathComponent }), position > 0 {
            files.insert(files.remove(at: position), at: 0)
        }
        return files
    }

    /// The clipboard still points at files in the current run's folder, so they have to stay where they are.
    private var clipboardHoldsStagedResults: Bool {
        guard let current = stagingRun, current == clipboardRun, let count = clipboardChangeCount else { return false }
        return count == NSPasteboard.general.changeCount
    }

    func copyResultsToClipboard() {
        var files: [URL] = []
        for item in items where item.kind == activeKind {
            guard let folder = stagedDirs[item.id], case .done(let output, _, _, _) = item.status else { continue }
            files += stagedFiles(in: folder, main: output)
        }
        guard !files.isEmpty else { return }

        if ResultClipboard.copy(files) {
            clipboardRun = stagingRun
            clipboardChangeCount = NSPasteboard.general.changeCount
            showToast("Copied to clipboard")
        } else {
            showToast("Couldn't copy to the clipboard", symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Puts the results in their final place: the chosen folder, or next to each original.
    func saveResults() {
        guard !isRunning, hasPendingResults else { return }
        let fm = FileManager.default
        // If the clipboard still holds the temporary files, copy instead of move, so a later paste still works.
        let keepStaged = clipboardHoldsStagedResults
        var reserved = Set<String>()
        var savedFolders = Set<String>()
        var lastFolder: URL?
        var failed = 0

        for index in items.indices {
            let item = items[index]
            guard item.kind == activeKind,
                  let staged = stagedDirs[item.id],
                  case .done(let output, let inBytes, let outBytes, let note) = item.status else { continue }

            let destination = outputFolder ?? defaultDestination(for: item.url)
            do {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                var firstFinal: URL?
                for file in stagedFiles(in: staged, main: output) {
                    let final = OutputNaming.uniqueURL(directory: destination,
                                                       stem: file.deletingPathExtension().lastPathComponent,
                                                       ext: file.pathExtension,
                                                       reserved: &reserved)
                    if keepStaged {
                        try fm.copyItem(at: file, to: final)
                    } else {
                        try fm.moveItem(at: file, to: final)
                    }
                    if firstFinal == nil { firstFinal = final }
                }
                if let firstFinal {
                    items[index].status = .done(output: firstFinal, inBytes: inBytes, outBytes: outBytes, note: note)
                    lastFolder = firstFinal.deletingLastPathComponent()
                    savedFolders.insert(firstFinal.deletingLastPathComponent().path)
                }
                stagedDirs[item.id] = nil
            } catch {
                failed += 1
            }
        }

        if !keepStaged, stagedDirs.isEmpty, let current = stagingRun {
            try? fm.removeItem(at: current)
            stagingRun = nil
        }

        if failed > 0 {
            showToast("Couldn't save some results", symbol: "exclamationmark.triangle.fill")
        } else if savedFolders.count == 1, let folder = lastFolder {
            showToast("Saved to \(fm.displayName(atPath: folder.path))")
        } else if !savedFolders.isEmpty {
            showToast("Saved next to the originals")
        }
    }

    /// Throws the waiting results away, so the action can be run again.
    func discardResults() {
        guard !isRunning else { return }
        discardStaging()
    }

    private func discardStaging() {
        let waiting = Set(stagedDirs.keys)
        stagedDirs = [:]
        for i in items.indices where waiting.contains(items[i].id) { items[i].status = .idle }

        if let current = stagingRun {
            if !clipboardHoldsStagedResults { try? FileManager.default.removeItem(at: current) }
            stagingRun = nil
        }
        // An older run that was only kept for the clipboard can go once the clipboard has moved on.
        if let held = clipboardRun, held != stagingRun, clipboardChangeCount != NSPasteboard.general.changeCount {
            try? FileManager.default.removeItem(at: held)
            clipboardRun = nil
            clipboardChangeCount = nil
        }
    }

    func showToast(_ message: String, symbol: String = "checkmark.circle.fill") {
        let newToast = Toast(message: message, symbol: symbol)
        toast = newToast
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast?.id == newToast.id { toast = nil }
        }
    }

    // MARK: - Running

    func run() async {
        switch activeKind {
        case .video: await runVideos()
        case .image: await runImages()
        case .pdf: await runPDFs()
        }
    }

    /// Stops the video that is encoding right now and the rest of the batch.
    func cancel() {
        ffmpegRunner?.cancel()
    }

    private var pdfProcessorSettings: PDFProcessorSettings {
        var settings = PDFProcessorSettings()
        settings.optimize = pdfOptimize
        settings.compress = pdfCompress
        settings.toImages = pdfToImages
        return settings
    }

    private func runImages() async {
        guard let runner = app.runner, let action, !isRunning else { return }
        let indices = items.indices.filter { items[$0].kind == .image }
        guard !indices.isEmpty else { return }

        isRunning = true
        discardStaging()
        for i in indices { items[i].status = .idle }
        let runFolder = beginStagingRun()

        let processor = ImageProcessor(runner: runner, writableFormats: writableFormats)
        let settings = processorSettings
        var reserved = Set<String>()

        for index in indices {
            let item = items[index]
            items[index].status = .running(action == .compress ? "Finding the best fit…"
                                           : (action == .optimize ? "Optimizing…"
                                              : (action == .removeBackground ? "Removing the background…"
                                                 : (action == .beautify ? "Beautifying…" : "Working…"))))
            do {
                // The result waits in a temporary folder until the user copies or saves it.
                let folder = try stagingFolder(for: item.id, in: runFolder)
                let status = try await processor.process(job: job(for: item),
                                                         action: action,
                                                         settings: settings,
                                                         outputDirectory: folder,
                                                         reserved: &reserved)
                items[index].status = status
                if case .done = status { stagedDirs[item.id] = folder }
            } catch let skip as ItemSkip {
                items[index].status = .skipped(skip.message)
            } catch {
                items[index].status = .failed(error.localizedDescription)
            }
        }
        // The rotation was applied, so the next image starts from scratch (the buttons count from zero again).
        if action == .rotate, items.contains(where: { if case .done = $0.status { return true } else { return false } }) {
            rotate = RotateSettings()
        }
        isRunning = false
        finishPendingClear()
    }

    private func runPDFs() async {
        guard let action = pdfAction, !isRunning else { return }
        let indices = items.indices.filter { items[$0].kind == .pdf }
        guard !indices.isEmpty else { return }

        if action == .organize {
            guard let qpdf = ExternalTool.qpdf else { return }
            await runMerge(qpdf: qpdf, indices: indices)
            return
        }

        // Everything else renders or re-compresses with Ghostscript. Only Smart optimize and Compress also use qpdf.
        guard let gs = ExternalTool.gs else { return }
        let qpdf = ExternalTool.qpdf
        if action != .toImages, qpdf == nil { return }

        isRunning = true
        discardStaging()
        for i in indices { items[i].status = .idle }
        let runFolder = beginStagingRun()

        // PDF to images never calls qpdf, so Ghostscript stands in for it there.
        let processor = PDFProcessor(gs: gs, qpdf: qpdf ?? gs, magick: app.runner)
        let settings = pdfProcessorSettings
        var reserved = Set<String>()

        for index in indices {
            let item = items[index]

            // PDF to images: only the pages that were picked. A file with no page picked is skipped.
            var job = PDFJob(url: item.url, byteSize: item.byteSize)
            if action == .toImages, let pages = pageSelection.exportPages(for: item.url) {
                guard !pages.isEmpty else {
                    items[index].status = .skipped("No pages selected.")
                    continue
                }
                job.pages = pages
            }

            items[index].status = .running(runningTitle(for: action))
            do {
                let folder = try stagingFolder(for: item.id, in: runFolder)
                let status = try await processor.process(
                    job: job,
                    action: action,
                    settings: settings,
                    outputDirectory: folder,
                    reserved: &reserved)
                items[index].status = status
                if case .done = status { stagedDirs[item.id] = folder }
            } catch let skip as ItemSkip {
                items[index].status = .skipped(skip.message)
            } catch {
                items[index].status = .failed(error.localizedDescription)
            }
        }
        isRunning = false
        finishPendingClear()
    }

    private func runningTitle(for action: PDFAction) -> String {
        switch action {
        case .optimize: return "Optimizing…"
        case .compress: return "Compressing…"
        case .toImages: return "Rendering pages…"
        case .organize: return "Organizing…"
        }
    }

    private func runMerge(qpdf: URL, indices: [Int]) async {
        // A single PDF is fine too: its pages can be reordered, removed or duplicated.
        let pdfItems = indices.map { items[$0] }
        guard !pdfItems.isEmpty else { return }

        syncPDFSessions()
        let blocks = mergeSession.blocks
        let totalPages = blocks.reduce(0) { $0 + $1.pages.count }
        guard totalPages > 0 else {
            notice = "There are no pages left. Reset the order, or add a copy of a page."
            return
        }

        isRunning = true
        discardStaging()
        for i in indices { items[i].status = .running("Organizing…") }
        let runFolder = beginStagingRun()

        let firstID = pdfItems[0].id
        let totalIn = pdfItems.reduce(Int64(0)) { $0 + $1.byteSize }
        // The new PDF is named after the first file. "_merged" when pages from several files go in, "_organized" otherwise.
        let sources = Set(blocks.flatMap { $0.pages.map { $0.source } })
        let suffix = sources.count > 1 ? "_merged" : "_organized"

        do {
            let folder = try stagingFolder(for: firstID, in: runFolder)
            let baseName = OutputNaming.sanitize(pdfItems[0].url.deletingPathExtension().lastPathComponent)
            let output = folder.appendingPathComponent("\(baseName)\(suffix).pdf")

            var args = ["--empty", "--pages"]
            for block in blocks {
                for page in block.pages {
                    args.append(page.source.path)
                    args.append(String(page.pageIndex + 1))
                }
            }
            args += ["--", output.path]
            try await MagickRunner(executable: qpdf).run(args)

            let outBytes = fileSize(output)
            let note = "\(totalPages) \(totalPages == 1 ? "page" : "pages")"
            for i in indices {
                if items[i].id == firstID {
                    items[i].status = .done(output: output, inBytes: totalIn, outBytes: outBytes, note: note)
                    stagedDirs[items[i].id] = folder
                } else {
                    items[i].status = .skipped("Included in the new PDF")
                }
            }
        } catch {
            for i in indices {
                items[i].status = .failed(error.localizedDescription)
            }
        }

        isRunning = false
        finishPendingClear()
    }

    private func runVideos() async {
        guard let videoAction, let ffmpeg = ExternalTool.ffmpeg, !isRunning else { return }
        var indices = items.indices.filter { items[$0].kind == .video }
        if videoActionIsSingle {
            // One clip at a time: only the selected video.
            indices = indices.filter { items[$0].id == selectedID }
        }
        guard !indices.isEmpty else { return }

        isRunning = true
        discardStaging()
        for i in indices {
            items[i].status = .idle
            items[i].progress = nil
        }
        let runFolder = beginStagingRun()
        await loadEncodersIfNeeded()

        let runner = FFmpegRunner(executable: ffmpeg)
        ffmpegRunner = runner
        let processor = VideoProcessor(ffmpeg: ffmpeg, runner: runner, magick: app.runner,
                                       encoders: ffmpegEncoders, writableFormats: writableFormats)

        var settings = VideoProcessorSettings()
        settings.optimize = videoOptimize
        settings.compress = videoCompress
        settings.downscale = videoDownscale
        settings.convert = videoConvert
        settings.trim = videoTrim
        settings.frame = frameSettings
        settings.frameFormat = frameFormat

        var reserved = Set<String>()
        var cancelled = false

        for index in indices {
            if cancelled { break }
            let item = items[index]

            if videoAction == .trim && !isTrimModified(item) {
                items[index].status = .skipped("No trim range set for this video.")
                continue
            }

            let id = item.id
            items[index].status = .running("Starting…")
            items[index].progress = 0

            let job = VideoJob(url: item.url,
                               byteSize: item.byteSize,
                               info: item.video,
                               trim: trimRanges[id],
                               frameTime: frameTime(for: item))
            do {
                // The result waits in a temporary folder until the user copies or saves it.
                let folder = try stagingFolder(for: id, in: runFolder)
                let status = try await processor.process(
                    job: job,
                    action: videoAction,
                    settings: settings,
                    outputDirectory: folder,
                    reserved: &reserved,
                    progress: { fraction in
                        Task { @MainActor [weak self] in self?.setProgress(fraction, for: id) }
                    })
                items[index].status = status
                if case .done = status { stagedDirs[id] = folder }
            } catch let skip as ItemSkip {
                items[index].status = .skipped(skip.message)
            } catch is VideoCancelled {
                items[index].status = .skipped("Cancelled")
                cancelled = true
            } catch {
                items[index].status = .failed(error.localizedDescription)
            }
            items[index].progress = nil
        }

        ffmpegRunner = nil
        isRunning = false
        finishPendingClear()
    }

    private func setProgress(_ fraction: Double, for id: UUID) {
        guard let i = index(of: id), case .running = items[i].status else { return }
        items[i].progress = fraction
        items[i].status = .running("Encoding \(Int((fraction * 100).rounded()))%")
    }
}
