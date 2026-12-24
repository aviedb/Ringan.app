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
    @Published var icons = IconSetSettings()
    @Published var backgroundRemoval = BackgroundRemovalSettings()
    /// The Remove background settings the waiting results were made with. When the settings change after a run,
    /// the results are made again (from the kept mattes, so quickly) before they are copied or saved.
    private var cutoutSettingsInResults: BackgroundRemovalSettings?
    @Published var cropSettings = CropSettings()
    /// Crop rectangle per image, in oriented image pixels.
    @Published var cropRects: [UUID: CGRect] = [:]
    @Published var cropPreview: CGImage?
    /// Looking for the object's edges (Trim to Content).
    @Published var isTrimmingCrop = false

    // Video actions
    @Published var videoAction: VideoAction?
    @Published var videoOptimize = VideoOptimizeSettings()
    @Published var videoCompress = VideoCompressSettings()
    @Published var videoDownscale = VideoDownscaleSettings()
    @Published var videoConvert = VideoConvertSettings()
    @Published var videoEdit = VideoEditSettings()
    @Published var frameSettings = FrameSettings()
    @Published var frameFormat = ConvertSettings(target: "png", useOther: false, otherExtension: "", quality: 90)

    // PDF actions
    @Published var pdfAction: PDFAction?
    @Published var pdfOptimize = PDFOptimizeSettings()
    @Published var pdfCompress = PDFCompressSettings()
    @Published var pdfToImages = PDFToImagesSettings()
    @Published var pdfOrganize = PDFOrganizeSettings()
    /// Drag-and-drop order for the Organize action.
    @Published var mergeSession = MergeSession()
    /// Which pages of each PDF become images (PDF to images).
    @Published var pageSelection = PageSelectionSession()

    /// The clips of the Edit action. Kept for the whole session, so switching actions doesn't lose an edit.
    let editSession = VideoEditSession()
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
    /// Where finished runs are recorded for the empty window. Set by AppContext.
    var history: JobHistory?
    /// True for a couple of seconds after the first Esc, while a second Esc will clear the files.
    @Published private(set) var escConfirmPending = false
    private var escConfirmTask: Task<Void, Never>?
    @Published private(set) var writableFormats: Set<String> = []
    @Published private(set) var ffmpegEncoders: Set<String> = []

    /// The whole batch while a run is going: how many files are done, and which one is being worked on.
    @Published private(set) var batch: BatchProgress? {
        didSet { DockProgress.shared.show(batch?.fraction) }
    }
    /// The file shown in Quick Look (⌘Y or Space), or nil when Quick Look is closed.
    @Published var quickLookURL: URL?
    /// Shows the "Add files" open panel (⌘O).
    @Published var showFileImporter = false
    /// Folders results were recently saved to, newest first, for the "Save to" menu.
    @Published private(set) var recentOutputFolders: [URL] = []
    /// The files from just before Clear, so Clear can be undone (⌘Z) until new files are added.
    @Published private(set) var clearedSnapshot: ClearedSnapshot?
    private var cancelRequested = false
    private var cancellables = Set<AnyCancellable>()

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
        recentOutputFolders = Self.loadRecentFolders()

        // Every action remembers its settings between launches.
        remember(\.optimize, $optimize, key: "optimize")
        remember(\.compress, $compress, key: "compress")
        remember(\.convert, $convert, key: "convert")
        remember(\.resize, $resize, key: "resize")
        remember(\.beautify, $beautify, key: "beautify")
        remember(\.icons, $icons, key: "icons")
        remember(\.backgroundRemoval, $backgroundRemoval, key: "removeBackground")
        remember(\.cropSettings, $cropSettings, key: "crop")
        remember(\.videoOptimize, $videoOptimize, key: "videoOptimize")
        remember(\.videoCompress, $videoCompress, key: "videoCompress")
        remember(\.videoDownscale, $videoDownscale, key: "videoDownscale")
        remember(\.videoConvert, $videoConvert, key: "videoConvert")
        remember(\.videoEdit, $videoEdit, key: "videoEdit")
        remember(\.frameSettings, $frameSettings, key: "frameSettings")
        remember(\.frameFormat, $frameFormat, key: "frameFormat")
        remember(\.pdfOptimize, $pdfOptimize, key: "pdfOptimize")
        remember(\.pdfCompress, $pdfCompress, key: "pdfCompress")
        remember(\.pdfToImages, $pdfToImages, key: "pdfToImages")
        remember(\.pdfOrganize, $pdfOrganize, key: "pdfOrganize")

        // The Run button and its hints depend on the clips (not on the playhead, which moves 30 times a second).
        editSession.$clips
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    // MARK: - Remembered settings

    /// Loads a setting saved by an earlier launch, then saves it again shortly after every change.
    private func remember<T: Codable>(_ keyPath: ReferenceWritableKeyPath<Workspace, T>,
                                      _ publisher: Published<T>.Publisher,
                                      key: String) {
        let defaultsKey = "workspace.settings.\(key)"
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode(T.self, from: data) {
            self[keyPath: keyPath] = saved
        }
        publisher
            .dropFirst()
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { value in
                if let data = try? JSONEncoder().encode(value) {
                    UserDefaults.standard.set(data, forKey: defaultsKey)
                }
            }
            .store(in: &cancellables)
    }

    /// Puts every action's settings back to how they were when the app was installed.
    func resetAllSettings() {
        optimize = OptimizeSettings()
        compress = CompressSettings()
        convert = ConvertSettings()
        resize = ResizeSettings()
        beautify = BeautifySettings()
        icons = IconSetSettings()
        cropSettings = CropSettings()
        videoOptimize = VideoOptimizeSettings()
        videoCompress = VideoCompressSettings()
        videoDownscale = VideoDownscaleSettings()
        videoConvert = VideoConvertSettings()
        videoEdit = VideoEditSettings()
        frameSettings = FrameSettings()
        frameFormat = ConvertSettings(target: "png", useOther: false, otherExtension: "", quality: 90)
        pdfOptimize = PDFOptimizeSettings()
        pdfCompress = PDFCompressSettings()
        pdfToImages = PDFToImagesSettings()
        pdfOrganize = PDFOrganizeSettings()
    }

    // MARK: - Recent "Save to" folders

    private static let recentFoldersKey = "recentOutputFolders"

    private static func loadRecentFolders() -> [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: recentFoldersKey) ?? []
        return paths
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Where Save puts the results: a folder, or nil for next to each original. A folder is added to the recents.
    func useOutputFolder(_ folder: URL?) {
        outputFolder = folder
        guard let folder else { return }
        var recents = recentOutputFolders.filter { $0.standardizedFileURL != folder.standardizedFileURL }
        recents.insert(folder, at: 0)
        recentOutputFolders = Array(recents.prefix(5))
        UserDefaults.standard.set(recentOutputFolders.map { $0.path }, forKey: Self.recentFoldersKey)
    }

    func clearRecentOutputFolders() {
        recentOutputFolders = []
        UserDefaults.standard.removeObject(forKey: Self.recentFoldersKey)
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
        // Files that Undo Clear could bring back are still needed.
        for item in clearedSnapshot?.items ?? [] { inUse.insert(item.url.resolvingSymlinksInPath().path) }
        if let pending = pendingDrop {
            for url in pending.images + pending.videos + pending.pdfs { inUse.insert(url.resolvingSymlinksInPath().path) }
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

    /// Export frame works on ONE clip, so only on the selected video.
    var videoActionIsSingle: Bool {
        videoAction == .frame
    }

    /// How many files the current action would touch.
    var runCount: Int {
        switch activeKind {
        case .video:
            switch videoAction {
            case .edit?:
                return editSession.clips.isEmpty ? 0 : 1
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
            case .edit?: return editSession.clips.count > 1 ? "Export the edit" : "Export the trimmed video"
            case .frame?: return frameSettings.evenly ? "Export \(frameSettings.count) frames" : "Export this frame"
            default: break
            }
        }
        if activeKind == .pdf, pdfAction == .organize { return "Create PDF" }
        let count = runCount
        if count == 0 { return action == .crop ? "Crop" : runVerb }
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
        if activeKind == .image, action == .icons { return !icons.platforms.isEmpty }
        if activeKind == .pdf, pdfAction == .toImages { return pageSelection.totalSelected > 0 }
        return true
    }

    /// False when the results are folders of new files (icons), which can't go back into the list as one picture.
    var canContinueWithResults: Bool {
        !items.contains { $0.kind == activeKind && $0.status.isNewFiles }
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
        items.contains { $0.kind == activeKind && isTemporary($0.url) && $0.originalFolder == nil }
    }

    private var processorSettings: ProcessorSettings {
        var settings = ProcessorSettings()
        settings.optimize = optimize
        settings.compress = compress
        settings.convert = convert
        settings.resize = resize
        settings.rotate = rotate
        settings.beautify = beautify
        settings.icons = icons
        settings.removeBackground = backgroundRemoval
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
        // Only after the new files are in the list: forgetting the snapshot purges pasted pictures that aren't
        // in the list, and a picture that was just pasted would otherwise be deleted before it was added.
        forgetClearedSnapshot()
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
        editSession.clear()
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
        // Unsaved results live in the temporary folder, which replacing the list would delete. Save them first.
        guard !isRunning, !hasPendingResults, canContinueWithResults else { return }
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

    /// Swaps each file that has a waiting result for that result, so another action can run on it (for example
    /// remove the background, then beautify). The results move out of the run's folder, and Save still puts the
    /// final file next to the original.
    func continueWithPendingResults() {
        guard !isRunning, hasPendingResults, canContinueWithResults else { return }
        if cutoutResultsNeedUpdate {
            Task {
                await updateCutoutResults()
                continueWithPendingResults()
            }
            return
        }
        let fm = FileManager.default
        // If the clipboard still points at the temporary files, copy them so a later paste still works.
        let keepStaged = clipboardHoldsStagedResults
        var reserved = Set<String>()
        var newItems: [ImageItem] = []
        var replacement: [UUID: UUID] = [:]
        var replaced = Set<UUID>()
        var failed = 0

        do {
            try fm.createDirectory(at: Self.pastedRoot, withIntermediateDirectories: true)
        } catch {
            showToast("Couldn't continue with the results", symbol: "exclamationmark.triangle.fill")
            return
        }

        for item in items {
            guard item.kind == activeKind,
                  let staged = stagedDirs[item.id],
                  case .done(let output, _, _, _) = item.status else {
                newItems.append(item)
                continue
            }
            let origin = item.originalFolder ?? (isTemporary(item.url) ? nil : item.url.deletingLastPathComponent())
            var moved: [URL] = []
            for file in stagedFiles(in: staged, main: output) {
                let target = OutputNaming.uniqueURL(directory: Self.pastedRoot,
                                                    stem: file.deletingPathExtension().lastPathComponent,
                                                    ext: file.pathExtension,
                                                    reserved: &reserved)
                do {
                    if keepStaged {
                        try fm.copyItem(at: file, to: target)
                    } else {
                        try fm.moveItem(at: file, to: target)
                    }
                    moved.append(target)
                } catch {
                    failed += 1
                }
            }
            let collected = MediaFiles.collect(from: moved)
            let results = collected.images.map { ($0, MediaKind.image) }
                + collected.videos.map { ($0, MediaKind.video) }
                + collected.pdfs.map { ($0, MediaKind.pdf) }
            guard !results.isEmpty else {
                // Nothing usable came out: keep the original in the list.
                var kept = item
                kept.status = .idle
                newItems.append(kept)
                continue
            }
            replaced.insert(item.id)
            for (url, kind) in results {
                var next = ImageItem(url: url, byteSize: fileSize(url), kind: kind)
                next.originalFolder = origin
                if replacement[item.id] == nil { replacement[item.id] = next.id }
                newItems.append(next)
            }
        }

        guard !replaced.isEmpty else {
            showToast("These results can't be edited further here.", symbol: "exclamationmark.triangle.fill")
            return
        }

        // Everything moved out, so the run's folder can go (the status is reset for files without a result).
        discardStaging()

        // A result can be another kind of file (a frame from a video, pages of a PDF). Ringan works with one kind at
        // a time, so the results' kind wins.
        let resultKind = newItems.first { item in replacement.values.contains(item.id) }?.kind ?? activeKind
        newItems = newItems.filter { $0.kind == resultKind }
        for i in newItems.indices { newItems[i].status = .idle; newItems[i].progress = nil }

        for id in replaced {
            cropRects[id] = nil
            frameTimes[id] = nil
        }
        let previousSelection = selectedID
        items = newItems
        activeKind = resultKind
        if let previousSelection, let next = replacement[previousSelection] {
            selectedID = next
        } else if selectedItem == nil {
            selectedID = items.first?.id
        }
        // Back to choosing the next action. Rotate starts unchanged, so the turn isn't applied twice.
        action = nil
        videoAction = nil
        pdfAction = nil
        rotate = RotateSettings()
        cropPreview = nil
        forgetClearedSnapshot()
        purgeUnusedPastedFiles()

        let ids = items.filter { $0.thumbnail == nil || $0.pixelSize == nil }.map { $0.id }
        Task {
            await loadFormatsIfNeeded()
            await loadEncodersIfNeeded()
            await loadMetadata(for: ids)
        }
        syncPDFSessions()

        if failed > 0 {
            showToast("Couldn't keep some results", symbol: "exclamationmark.triangle.fill")
        } else {
            let count = replaced.count
            showToast("Continuing with \(count == 1 ? "the result" : "\(count) results")", symbol: "arrow.uturn.forward")
        }
    }

    func remove(_ id: UUID) {
        guard !isRunning else { return }
        cancelEscConfirm()
        // Only this file's unsaved result goes. The other files keep theirs.
        discardStaged(id)
        items.removeAll { $0.id == id }
        purgeUnusedPastedFiles()
        cropRects[id] = nil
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
        syncEditSession()
    }

    /// Esc clears the files. With `confirm`, the first press only arms it and a second press within a few seconds clears.
    /// Returns false when there was nothing to do, so the key press can pass through.
    func handleEscape(confirm: Bool) -> Bool {
        guard !items.isEmpty, !isRunning else { return false }
        if !confirm || escConfirmPending {
            cancelEscConfirm()
            clearAll(undoable: true)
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

    /// Empties the list. With `undoable`, the files can be brought back with Undo (⌘Z) until new files are added.
    func clearAll(undoable: Bool = false) {
        guard !isRunning else { return }
        if undoable && !items.isEmpty {
            var kept = items
            for i in kept.indices {
                kept[i].status = .idle
                kept[i].progress = nil
            }
            clearedSnapshot = ClearedSnapshot(items: kept, selectedID: selectedID, activeKind: activeKind,
                                              action: action, videoAction: videoAction, pdfAction: pdfAction,
                                              cropRects: cropRects, editClips: editSession.clips, frameTimes: frameTimes)
            let count = kept.count
            showToast("Cleared \(count) \(count == 1 ? "file" : "files")", symbol: "trash",
                      duration: 6, actionTitle: "Undo") { [weak self] in self?.undoClear() }
        } else if !undoable {
            clearedSnapshot = nil
        }
        discardStaging()
        items = []
        selectedID = nil
        cropRects = [:]
        editSession.clear()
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

    /// Brings back the files from just before Clear.
    func undoClear() {
        guard let snapshot = clearedSnapshot, !isRunning else { return }
        clearedSnapshot = nil
        items = snapshot.items
        activeKind = snapshot.activeKind
        selectedID = snapshot.selectedID ?? items.first?.id
        action = snapshot.action
        videoAction = snapshot.videoAction
        pdfAction = snapshot.pdfAction
        cropRects = snapshot.cropRects
        frameTimes = snapshot.frameTimes
        syncPDFSessions()
        editSession.restore(snapshot.editClips, sources: editSources)
        if action == .crop { refreshCropPreview() }
        toast = nil
    }

    private func forgetClearedSnapshot() {
        guard clearedSnapshot != nil else { return }
        clearedSnapshot = nil
        purgeUnusedPastedFiles()
    }

    /// The window was closed (⌘W or the red button): forget every image and video, so the next time starts clean.
    func resetForClosedWindow() {
        clearedSnapshot = nil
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
        syncEditSession()
    }

    /// The videos that can go on the Edit timeline (their length is known).
    var editSources: [EditSource] {
        items.compactMap { item in
            guard item.kind == .video, let info = item.video, info.duration > 0 else { return nil }
            return EditSource(id: item.id, url: item.url, info: info)
        }
    }

    /// Keeps the Edit clips in step with the videos in the list.
    func syncEditSession() {
        editSession.sync(with: editSources)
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
        if panel.runModal() == .OK, let url = panel.url { useOutputFolder(url) }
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
                syncEditSession()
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

    /// Sets the crop to the object in the picture, cutting away the plain border around it (a solid color or
    /// transparency), so the object runs edge to edge. With a ratio chosen, the box grows around the object to
    /// keep that ratio.
    func trimCropToContent(allImages: Bool = false) {
        guard !isRunning, !isTrimmingCrop, let runner = app.runner else { return }
        let targets = allImages ? items.filter { $0.kind == .image }
                                : items.filter { $0.id == selectedID && $0.kind == .image }
        guard !targets.isEmpty else { return }
        isTrimmingCrop = true
        Task {
            var unchanged = 0
            for item in targets {
                guard let size = item.pixelSize,
                      let content = await contentBounds(of: item.url, runner: runner),
                      content.width >= 1, content.height >= 1 else {
                    unchanged += 1
                    continue
                }
                let bounds = CGRect(origin: .zero, size: size)
                var rect = content.intersection(bounds)
                let pad = (max(rect.width, rect.height) * cropSettings.trimPadding / 100).rounded()
                if pad > 0 {
                    rect = rect.insetBy(dx: -pad, dy: -pad).intersection(bounds)
                }
                if let ratio = cropSettings.ratio(imageSize: size) {
                    rect = CropGeometry.cover(ratio: ratio, around: rect, bounds: bounds)
                }
                if rect.integral == bounds.integral {
                    unchanged += 1
                } else {
                    cropRects[item.id] = rect
                }
            }
            isTrimmingCrop = false
            if unchanged == targets.count {
                showToast(targets.count == 1 ? "No border to trim in this image"
                                             : "No border to trim in these images",
                          symbol: "info.circle")
            } else if unchanged > 0 {
                showToast("\(unchanged) of \(targets.count) images had no border to trim", symbol: "info.circle")
            }
        }
    }

    /// The box around everything that isn't the background, in the same pixels as the crop (after auto-orient).
    /// magick guesses the background from the corners; the fuzz lets JPEG noise and soft edges count as background.
    private func contentBounds(of url: URL, runner: MagickRunner) async -> CGRect? {
        do {
            let output = try await InputResolver.withPaths([url]) { paths in
                try await runner.run([firstFrame(paths[0]), "-auto-orient", "-fuzz", "8%", "-format", "%@", "info:"])
            }
            // "WxH+X+Y"; a blank image gives "0x0+…".
            let numbers = output.split(whereSeparator: { "x+\n ".contains($0) }).compactMap { Double($0) }
            guard numbers.count >= 4, numbers[0] > 0, numbers[1] > 0 else { return nil }
            return CGRect(x: numbers[2], y: numbers[3], width: numbers[0], height: numbers[1])
        } catch {
            return nil
        }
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
    private func defaultDestination(for item: ImageItem) -> URL {
        if let folder = item.originalFolder { return folder }
        let original = item.url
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
        if cutoutResultsNeedUpdate {
            Task {
                await updateCutoutResults()
                copyResultsToClipboard()
            }
            return
        }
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
        if cutoutResultsNeedUpdate {
            Task {
                await updateCutoutResults()
                saveResults()
            }
            return
        }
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

            let destination = outputFolder ?? defaultDestination(for: item)
            do {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                var firstFinal: URL?
                for file in stagedFiles(in: staged, main: output) {
                    // A folder has no extension, even when its name has a dot in it ("logo-v1.2_icons").
                    let isFolder = item.status.isNewFiles
                    let final = OutputNaming.uniqueURL(directory: destination,
                                                       stem: isFolder ? file.lastPathComponent
                                                           : file.deletingPathExtension().lastPathComponent,
                                                       ext: isFolder ? "" : file.pathExtension,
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

    // MARK: Remove background: settings changed after the run

    /// The waiting Remove background results were made with other settings than the current ones.
    var cutoutResultsNeedUpdate: Bool {
        activeKind == .image && action == .removeBackground && hasPendingResults
            && cutoutSettingsInResults != nil && cutoutSettingsInResults != backgroundRemoval
    }

    /// Makes the waiting Remove background results again with the current settings, in place. The model doesn't
    /// run again: every picture's matte was kept from the run.
    func updateCutoutResults() async {
        guard !isRunning, cutoutResultsNeedUpdate else { return }
        let settings = backgroundRemoval
        let targets = items.indices.filter { index in
            guard items[index].kind == .image, stagedDirs[items[index].id] != nil,
                  case .done = items[index].status else { return false }
            return true
        }
        guard !targets.isEmpty else { return }

        isRunning = true
        cancelRequested = false
        batch = BatchProgress(verb: "Update", total: targets.count)
        var failed = 0
        for (position, index) in targets.enumerated() {
            let item = items[index]
            guard case .done(let output, let inBytes, _, _) = item.status else { continue }
            advanceBatch(to: item.name, done: position)
            do {
                let png = try await BackgroundRemovalEngine.shared.cutoutPNG(from: item.url, settings: settings)
                try png.write(to: output, options: .atomic)
                items[index].status = .done(output: output, inBytes: inBytes, outBytes: Int64(png.count),
                                            note: ImageProcessor.cutoutNote(settings))
            } catch {
                failed += 1
            }
        }
        cutoutSettingsInResults = settings
        batch = nil
        isRunning = false
        if failed > 0 {
            showToast("Couldn't update \(failed) \(failed == 1 ? "result" : "results")",
                      symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Throws the waiting results away, so the action can be run again.
    func discardResults() {
        guard !isRunning else { return }
        discardStaging()
    }

    /// Deletes one file's unsaved result. When it was the last one, the run's folder goes too.
    private func discardStaged(_ id: UUID) {
        guard let folder = stagedDirs.removeValue(forKey: id) else { return }
        let fm = FileManager.default
        guard !clipboardHoldsStagedResults else { return }
        try? fm.removeItem(at: folder)
        if stagedDirs.isEmpty, let run = stagingRun {
            try? fm.removeItem(at: run)
            stagingRun = nil
        }
    }

    /// After a run: deletes the folders of files that were skipped, failed or cancelled (they can hold half-written
    /// output), and the whole run folder when nothing is waiting to be saved.
    private func tidyStagingAfterRun() {
        guard let run = stagingRun, !clipboardHoldsStagedResults else { return }
        let fm = FileManager.default
        let kept = Set(stagedDirs.values.map { $0.standardizedFileURL.path })
        let folders = (try? fm.contentsOfDirectory(at: run, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where !kept.contains(folder.standardizedFileURL.path) {
            try? fm.removeItem(at: folder)
        }
        if stagedDirs.isEmpty {
            try? fm.removeItem(at: run)
            stagingRun = nil
        }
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

    func showToast(_ message: String, symbol: String = "checkmark.circle.fill", duration: Double = 2.2,
                   actionTitle: String? = nil, action: (() -> Void)? = nil) {
        let newToast = Toast(message: message, symbol: symbol, actionTitle: actionTitle, action: action)
        toast = newToast
        Task {
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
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
        guard isRunning else { return }
        cancelRequested = true
        ffmpegRunner?.cancel()
    }

    /// Starts the batch counter. Every run calls this first.
    private func beginBatch(total: Int) {
        cancelRequested = false
        batch = BatchProgress(verb: runVerb, total: total)
    }

    private func advanceBatch(to name: String, done: Int) {
        batch?.currentName = name
        batch?.done = done
        batch?.currentFraction = 0
    }

    private func endBatch() {
        batch = nil
        cancelRequested = false
        recordFinishedRun()
        if NSApp.isActive == false, let summary = runSummary, summary.done + summary.failed > 0 {
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    /// Adds the run that just ended to the history the empty window shows. Only files that finished count.
    private func recordFinishedRun() {
        guard let history, let action = currentActionSummary else { return }
        var urls: [URL] = []
        var inBytes: Int64 = 0
        var outBytes: Int64 = 0
        var notes = Set<String>()
        for item in items where item.kind == activeKind {
            guard case .done(_, let itemIn, let itemOut, let note) = item.status else { continue }
            notes.insert(note)
            // A result the user kept editing lives in a temporary folder; name it after where it came from.
            urls.append(item.originalFolder.map { $0.appendingPathComponent(item.name) } ?? item.url)
            inBytes += itemIn
            outBytes += itemOut
        }
        guard !urls.isEmpty else { return }
        history.record(JobRecord(name: JobHistory.jobName(for: urls),
                                 fileCount: urls.count,
                                 kind: activeKind.rawValue,
                                 actionTitle: action.title,
                                 actionSymbol: action.symbol,
                                 inBytes: inBytes,
                                 outBytes: outBytes,
                                 made: inBytes == 0 && notes.count == 1 ? notes.first : nil))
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
        beginBatch(total: indices.count)

        for (position, index) in indices.enumerated() {
            let item = items[index]
            if cancelRequested {
                items[index].status = .skipped("Cancelled")
                continue
            }
            advanceBatch(to: item.name, done: position)
            items[index].status = .running(runningTitle(for: action))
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
        cutoutSettingsInResults = action == .removeBackground ? settings.removeBackground : nil
        // The rotation was applied, so the next image starts from scratch (the buttons count from zero again).
        if action == .rotate, items.contains(where: { if case .done = $0.status { return true } else { return false } }) {
            rotate = RotateSettings()
        }
        endBatch()
        tidyStagingAfterRun()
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
        beginBatch(total: indices.count)

        for (position, index) in indices.enumerated() {
            let item = items[index]
            if cancelRequested {
                items[index].status = .skipped("Cancelled")
                continue
            }
            advanceBatch(to: item.name, done: position)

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
        endBatch()
        tidyStagingAfterRun()
        isRunning = false
        finishPendingClear()
    }

    private func runningTitle(for action: ImageAction) -> String {
        switch action {
        case .compress: return "Finding the best fit…"
        case .optimize: return "Optimizing…"
        case .removeBackground: return "Removing the background…"
        case .beautify: return "Beautifying…"
        case .icons: return "Creating icons…"
        default: return "Working…"
        }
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
        beginBatch(total: 1)
        advanceBatch(to: pdfItems[0].name, done: 0)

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
            if pdfOrganize.pageSize == .sameWidth {
                // qpdf merges into a temporary file first, then every page is scaled to one width.
                let merged = folder.appendingPathComponent("\(baseName)\(suffix)-unscaled.pdf")
                args += ["--", merged.path]
                try await MagickRunner(executable: qpdf).run(args)
                let reference = pdfOrganize.widthReference
                try await Task.detached(priority: .userInitiated) {
                    try PDFPageScaler.scaleToSameWidth(input: merged, output: output, reference: reference)
                }.value
                try? FileManager.default.removeItem(at: merged)
            } else {
                args += ["--", output.path]
                try await MagickRunner(executable: qpdf).run(args)
            }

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

        endBatch()
        tidyStagingAfterRun()
        isRunning = false
        finishPendingClear()
    }

    private func runVideos() async {
        guard let videoAction, let ffmpeg = ExternalTool.ffmpeg, !isRunning else { return }
        if videoAction == .edit {
            await runVideoEdit(ffmpeg: ffmpeg)
            return
        }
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
        settings.frame = frameSettings
        settings.frameFormat = frameFormat

        var reserved = Set<String>()
        var cancelled = false
        beginBatch(total: indices.count)

        for (position, index) in indices.enumerated() {
            let item = items[index]
            if cancelled || cancelRequested {
                items[index].status = .skipped("Cancelled")
                continue
            }
            advanceBatch(to: item.name, done: position)

            let id = item.id
            items[index].status = .running("Starting…")
            items[index].progress = 0

            let job = VideoJob(url: item.url,
                               byteSize: item.byteSize,
                               info: item.video,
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
        endBatch()
        tidyStagingAfterRun()
        isRunning = false
        finishPendingClear()
    }

    /// Exports every clip of the Edit as one video. The result belongs to the video the first clip comes from.
    private func runVideoEdit(ffmpeg: URL) async {
        syncEditSession()
        let clips = editSession.clips
        let indices = items.indices.filter { items[$0].kind == .video }
        guard let first = clips.first, editSession.hasEdits,
              let ownerIndex = indices.first(where: { items[$0].id == first.sourceID }) else { return }

        isRunning = true
        discardStaging()
        let usedSources = Set(clips.map(\.sourceID))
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
        let owner = items[ownerIndex]
        let ownerID = owner.id
        beginBatch(total: 1)
        advanceBatch(to: owner.name, done: 0)
        items[ownerIndex].status = .running("Starting…")
        items[ownerIndex].progress = 0

        let inBytes = items.filter { usedSources.contains($0.id) }.reduce(Int64(0)) { $0 + $1.byteSize }
        do {
            let folder = try stagingFolder(for: ownerID, in: runFolder)
            let produced = try await processor.processEdit(
                clips: clips,
                settings: videoEdit,
                baseName: owner.url.deletingPathExtension().lastPathComponent,
                outputDirectory: folder,
                progress: { fraction in
                    Task { @MainActor [weak self] in self?.setProgress(fraction, for: ownerID) }
                })
            for i in indices {
                if items[i].id == ownerID {
                    items[i].status = .done(output: produced.url, inBytes: inBytes, outBytes: fileSize(produced.url),
                                            note: produced.note)
                    stagedDirs[ownerID] = folder
                }
                // The other videos went into the result. They stay as they are, not "skipped": nothing went wrong.
            }
        } catch is VideoCancelled {
            if let i = index(of: ownerID) { items[i].status = .skipped("Cancelled") }
        } catch {
            if let i = index(of: ownerID) { items[i].status = .failed(error.localizedDescription) }
        }
        if let i = index(of: ownerID) { items[i].progress = nil }

        ffmpegRunner = nil
        endBatch()
        tidyStagingAfterRun()
        isRunning = false
        finishPendingClear()
    }

    private func setProgress(_ fraction: Double, for id: UUID) {
        guard let i = index(of: id), case .running = items[i].status else { return }
        items[i].progress = fraction
        items[i].status = .running("Encoding \(Int((fraction * 100).rounded()))%")
        batch?.currentFraction = fraction
    }
}

// MARK: - Batch progress, results summary, navigation

/// The whole batch while a run is going.
struct BatchProgress: Equatable {
    let verb: String
    let total: Int
    var done = 0
    var currentName = ""
    /// 0…1 for the file being worked on, when the tool reports it (videos).
    var currentFraction: Double = 0

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, (Double(done) + currentFraction) / Double(total))
    }
}

/// Everything about the list that Undo Clear needs to put back.
struct ClearedSnapshot {
    let items: [ImageItem]
    let selectedID: UUID?
    let activeKind: MediaKind
    let action: ImageAction?
    let videoAction: VideoAction?
    let pdfAction: PDFAction?
    let cropRects: [UUID: CGRect]
    let editClips: [VideoClip]
    let frameTimes: [UUID: Double]
}

/// What the last run did, for the bar at the bottom.
struct RunSummary {
    struct Problem: Identifiable {
        let id: UUID
        let name: String
        let message: String
        let failed: Bool
    }

    var done = 0
    var skipped = 0
    var failed = 0
    var inBytes: Int64 = 0
    var outBytes: Int64 = 0
    var problems: [Problem] = []
    /// What each result says about itself, such as "39 files".
    var notes = Set<String>()

    /// Bytes saved (positive) or added (negative).
    var savedBytes: Int64 { inBytes - outBytes }
    var savedFraction: Double { inBytes > 0 ? Double(savedBytes) / Double(inBytes) : 0 }
}

extension Workspace {
    var runSummary: RunSummary? {
        var summary = RunSummary()
        var any = false
        for item in items where item.kind == activeKind {
            switch item.status {
            case .done(_, let inBytes, let outBytes, let note):
                summary.done += 1
                summary.notes.insert(note)
                summary.inBytes += inBytes
                summary.outBytes += outBytes
                any = true
            case .skipped(let message):
                summary.skipped += 1
                summary.problems.append(.init(id: item.id, name: item.name, message: message, failed: false))
                any = true
            case .failed(let message):
                summary.failed += 1
                summary.problems.append(.init(id: item.id, name: item.name, message: message, failed: true))
                any = true
            default:
                break
            }
        }
        return any ? summary : nil
    }

    /// Why the Run button can't be pressed yet, in words, or nil when it can.
    var runBlockedReason: String? {
        guard hasAction, !isRunning else { return nil }
        if !toolsReady {
            switch activeKind {
            case .image: return "ImageMagick is needed. See the note at the top."
            case .video: return "Install ffmpeg to work with videos."
            case .pdf: return "Install the PDF tools shown in the settings."
            }
        }
        switch activeKind {
        case .image:
            if action == .crop && runCount == 0 { return "Drag on the picture to draw a crop." }
            if action == .rotate && rotate.isUnchanged { return "Rotate or flip the picture first." }
            if action == .icons && icons.platforms.isEmpty { return "Choose at least one platform." }
        case .video:
            if videoAction == .edit {
                if editSession.clips.isEmpty { return "No clips left. Reset the edit to start over." }
                if !editSession.hasEdits { return "Trim the video, split it, or add more videos to join." }
            }
            if runCount == 0 { return "Select a video in the list." }
        case .pdf:
            if pdfAction == .toImages && pageSelection.totalSelected == 0 { return "Pick at least one page." }
        }
        return nil
    }

    func selectNext() { moveSelection(by: 1) }
    func selectPrevious() { moveSelection(by: -1) }

    private func moveSelection(by step: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedID } ?? (step > 0 ? -1 : items.count)
        let next = min(max(current + step, 0), items.count - 1)
        select(items[next].id)
    }

    /// Quick Look the selected file: its result if there is one, otherwise the original. Again to close.
    func toggleQuickLook() {
        if quickLookURL != nil {
            quickLookURL = nil
            return
        }
        guard let item = selectedItem else { return }
        if case .done(let output, _, _, _) = item.status, !item.status.isNewFiles,
           FileManager.default.fileExists(atPath: output.path) {
            quickLookURL = output
        } else {
            quickLookURL = item.url
        }
    }

    func requestAddFiles() {
        guard !isRunning else { return }
        showFileImporter = true
    }

    /// Removes the selected file from the list (⌫ in the list).
    func removeSelected() {
        guard let id = selectedID else { return }
        remove(id)
    }
}
