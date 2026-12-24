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
    /// How far each image is turned or mirrored in Rotate & flip. An image that isn't in here stays as it is.
    @Published var rotations: [UUID: RotateSettings] = [:]
    /// The Rotate & flip buttons turn every image, or only the selected one.
    @Published var rotatesAllImages = true
    @Published var beautify = BeautifySettings()
    @Published var icons = IconSetSettings()
    @Published var backgroundRemoval = BackgroundRemovalSettings()
    @Published var cropSettings = CropSettings()
    /// Crop rectangle per image, in oriented image pixels.
    @Published var cropRects: [UUID: CGRect] = [:]
    /// The box each crop started from (drawn by hand, or found by Trim to Content), before a ratio reshaped it.
    /// Every ratio is fitted into this box, so trying several ratios never shrinks the crop step by step.
    private var cropBases: [UUID: CropBase] = [:]
    /// The ratio of each image's crop. An image that isn't in here is on Free.
    @Published private var cropRatios: [UUID: CropRatio] = [:]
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
    /// Export frame: the moment on screen, per video.
    @Published var frameTimes: [UUID: Double] = [:]
    /// Export frame: the moments that were added, per video, from early to late.
    @Published private(set) var addedFrames: [UUID: [Double]] = [:]
    /// The moments each waiting frame result was made from.
    private var exportedFrames: [UUID: [Double]] = [:]

    @Published var pendingDrop: PendingDrop?
    /// Where "Save" puts the results. nil means next to each original.
    @Published var outputFolder: URL?
    @Published var isRunning = false
    /// Finished results wait in a temporary folder (one per file) until the user copies or saves them.
    @Published private(set) var stagedDirs: [UUID: URL] = [:]
    /// What each file's last outcome was made from: the action and its settings, plus the crop, pages or clips. When
    /// this differs from what the window shows now, the waiting result is out of date (see `filesToUpdate`).
    private var resultKeys: [UUID: String] = [:]
    /// The waiting results were copied, so closing the window or quitting doesn't lose them.
    private var resultsWereCopied = false
    /// This run's entry in the history, once any of its results are saved or copied. Keeping more of them, or making
    /// them again, updates that entry instead of adding one.
    private var historyRecordID: UUID?
    /// The files in that entry.
    private var recordedFiles: Set<UUID> = []
    /// The mouse or key press during which something in the window last changed (see `confirmResults`).
    private var lastChangeEvent: TimeInterval?
    /// The run that just ended was cancelled, or a file in it failed or lost its earlier result.
    private var runHadTrouble = false
    /// The run that just ended was stopped with Cancel, even if its last file still got done.
    private var runWasCancelled = false
    /// A run is making files that Save, Copy or Continue asked for, so stopping it now would lose them.
    private var keepsWhenDone = false
    /// What a file's last saved result was made from, and where it is. Saving again in an action that shows its result
    /// live doesn't write the same file twice.
    private var savedCopies: [UUID: (key: String, saved: SavedFiles)] = [:]
    /// The merged PDF or joined video has a row of its own above the files it was made from, and that row is selected.
    /// `selectedID` stays on a file meanwhile.
    @Published private var joinedRowSelected = false
    /// Every file a saved result became (several for PDF pages and frames), for Show in Finder and further edits.
    private var savedFiles: [UUID: SavedFiles] = [:]
    /// The settings the waiting results were made with (see `revertSettings`), and those of the run that's going.
    private var revertPoint: RevertPoint?
    private var startedPoint: RevertPoint?
    /// The small "Copied to clipboard" message.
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
    /// Files made ahead of time wait here until Save, Copy or Continue takes them (see "The exact size, before saving").
    private static let earlyRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("Ringan-early", isDirectory: true)
    @Published private var earlyResults: [UUID: EarlyResult] = [:]
    /// What the files in the making, or made already, are made from.
    private var earlyPlan: [UUID: String] = [:]
    private var earlyWork: Task<Void, Never>?
    private var earlyCheckIsDue = false
    /// Making the files took too long, so the size shows after saving instead.
    private var earlyTookTooLong = false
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

        objectWillChange
            .sink { [weak self] _ in
                self?.lastChangeEvent = NSApp.currentEvent?.timestamp
                self?.checkEarlyResultsSoon()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // The Run button and its hints depend on the clips (not on the playhead, which moves 30 times a second).
        editSession.$clips
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // The same for the pages in Organize and PDF to images: waiting results can be out of date after a change.
        $mergeSession.map { $0.$blocks }.switchToLatest()
            .dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        $pageSelection.map { $0.$files }.switchToLatest()
            .dropFirst()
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
        earlyWork?.cancel()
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

    /// Without any added frames, Export frame saves the one on screen, so it only works on the selected video.
    var videoActionIsSingle: Bool {
        videoAction == .frame && !hasAddedFrames
    }

    /// The action has something to do with this file. An image without a crop, a turn or any metadata, a video
    /// no frame was added from, or a PDF with no page picked, stays out of the run: nothing is wrong with it, so it isn't marked as skipped either. A locked PDF
    /// can't be opened, and its row says so before anything runs.
    private func takesPart(_ item: ImageItem) -> Bool {
        if activeKind == .image, action == .crop { return cropRects[item.id] != nil }
        if activeKind == .image, action == .rotate { return !rotation(of: item).isUnchanged }
        if activeKind == .image, action == .metadata { return item.metadata?.isEmpty != true }
        if activeKind == .video, videoAction == .frame {
            return hasAddedFrames ? addedFrames[item.id]?.isEmpty == false : item.id == selectedID
        }
        if item.kind == .pdf, item.needsPassword { return false }
        if activeKind == .pdf, pdfAction == .toImages { return pageSelection.exportPages(for: item.url)?.isEmpty != true }
        return true
    }

    /// How many files the current action would touch.
    var runCount: Int {
        switch activeKind {
        case .video:
            switch videoAction {
            case .edit?:
                return editSession.clips.isEmpty ? 0 : 1
            case .frame?:
                return items.filter { $0.kind == .video && takesPart($0) }.count
            default:
                return videoCount
            }
        case .image:
            return items.filter { $0.kind == .image && takesPart($0) }.count
        case .pdf:
            // Organize makes one PDF from all of them.
            return pdfAction == .organize ? pdfCount : items.filter { $0.kind == .pdf && takesPart($0) }.count
        }
    }

    /// "1 Image" or "3 PDFs", as written on a button.
    func filesOnButton(_ count: Int) -> String {
        let noun = count == 1 ? runNounSingular : runNounPlural
        return "\(count) \(noun.prefix(1).uppercased())\(noun.dropFirst())"
    }

    /// The text on the Run button.
    var runLabel: String {
        guard hasAction else { return "Choose an action" }
        if isRunning { return "Working…" }
        if activeKind == .video {
            switch videoAction {
            case .edit?: return "Export Video"
            case .frame?: return frameCount == 1 ? "Export Frame" : "Export \(frameCount) Frames"
            default: break
            }
        }
        if activeKind == .pdf, pdfAction == .organize { return "Create PDF" }
        if activeKind == .pdf, pdfAction == .toImages {
            let pages = pageSelection.totalSelected
            return pages == 0 ? runVerb : "\(runVerb) \(pages) \(pages == 1 ? "Image" : "Images")"
        }
        let count = runCount
        if count == 0 { return action == .rotate ? "Apply" : action == .metadata ? "Remove Metadata" : runVerb }
        return "\(runVerb) \(filesOnButton(count))"
    }

    var hasResults: Bool {
        items.contains { item in
            guard item.kind == activeKind else { return false }
            if case .done = item.status { return true }
            return false
        }
    }

    /// Some actions have nothing to do until a choice is made first (Create icons without a platform, or PDF to images
    /// with no page picked).
    var hasWorkToDo: Bool {
        if activeKind == .image, action == .icons { return !icons.platforms.isEmpty }
        if activeKind == .pdf, pdfAction == .toImages { return pageSelection.totalSelected > 0 }
        return true
    }

    /// False when the results are folders of new files (icons), which can't go back into the list as one picture.
    var canContinueWithResults: Bool {
        if activeKind == .image, action == .icons { return false }
        return !items.contains { $0.kind == activeKind && $0.resultIsFolder }
    }

    /// "Continue with Results" can be chosen now.
    var canUseResults: Bool {
        guard canContinueWithResults else { return false }
        return canSaveResults || (hasResults && !isRunning && !updateIsBlocked)
    }

    /// Save and Copy can be chosen now: results are waiting, or this action makes them on the spot.
    var canSaveResults: Bool {
        guard !isRunning else { return false }
        if hasPendingResults { return !updateIsBlocked }
        return canMakeLiveResults && !savedResultsAreCurrent
    }

    /// Discard has nothing to offer in an action that shows its result live: there, Reset undoes the changes.
    var canDiscardResults: Bool { hasPendingResults && !isRunning && !showsResultLive }

    /// Crop, Rotate & flip, Beautify screenshot and Create icons: the picture already is the result, so there is no Run
    /// button. Save, Copy and Continue make the files by themselves.
    var showsResultLive: Bool { activeKind == .image && action?.showsResultLive == true }

    private var canMakeLiveResults: Bool {
        showsResultLive && !isRunning && toolsReady && hasWorkToDo && runCount > 0 && runBlockedReason == nil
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

    private var processorSettings: ProcessorSettings {
        var settings = ProcessorSettings()
        settings.optimize = optimize
        settings.compress = compress
        settings.convert = convert
        settings.resize = resize
        settings.beautify = beautify
        settings.icons = icons
        settings.removeBackground = backgroundRemoval
        return settings
    }

    private func job(for item: ImageItem) -> ImageJob {
        ImageJob(url: item.url, byteSize: item.byteSize, pixelSize: item.pixelSize,
                 cropRect: cropRects[item.id], rotate: rotation(of: item))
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

        // Results that aren't saved yet stay. The new files join them with the next Update.
        if !hasPendingResults {
            // The last turns were already applied and saved, so they aren't applied a second time.
            if hasResults { rotations = [:] }
            discardStaging()
            for i in items.indices { items[i].status = .idle }
        }
        joinedRowSelected = false          // the new files' pages or clips are what to look at now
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
            return
        }
        Task {
            // The other kind replaces the list, so results that aren't saved yet would go with it.
            guard await settleUnsavedResults(), !isRunning else { return }
            replaceAll(with: urls, kind: kind)
        }
    }

    private func replaceAll(with urls: [URL], kind: MediaKind) {
        discardStaging()
        items = []
        selectedID = nil
        cropRects = [:]
        cropBases = [:]
        cropRatios = [:]
        rotations = [:]
        editSession.clear()
        frameTimes = [:]
        addedFrames = [:]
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
    private var resultOutputs: [URL] {
        items.flatMap { item -> [URL] in
            guard item.kind == activeKind, let output = resultURL(of: item) else { return [] }
            return savedFiles[item.id]?.files ?? [output]
        }
    }

    /// Puts the results in the list in place of the files they were made from, so another action can run on them
    /// (for example convert, then crop). Works before and after saving.
    func useResults() {
        if hasPendingResults || (showsResultLive && !savedResultsAreCurrent) {
            continueWithPendingResults()
        } else {
            continueWithSavedResults()
        }
    }

    private func continueWithSavedResults() {
        guard !isRunning, hasResults, canContinueWithResults else { return }
        let collected = MediaFiles.collect(from: resultOutputs)
        if !collected.videos.isEmpty {
            replaceAll(with: collected.videos, kind: .video)
        } else if !collected.images.isEmpty {
            replaceAll(with: collected.images, kind: .image)
        } else if !collected.pdfs.isEmpty {
            replaceAll(with: collected.pdfs, kind: .pdf)
        } else {
            notice = "These results can't be used in another action."
        }
    }

    /// Swaps each file that has a waiting result for that result, so another action can run on it (for example
    /// remove the background, then beautify). The results move out of the run's folder, and Save still puts the
    /// final file next to the original.
    private func continueWithPendingResults() {
        guard !isRunning, canContinueWithResults else { return }
        // The list is replaced, and a file that failed would lose its message. So then the bar shows it first, and
        // Continue goes on without that file when it's pressed again.
        if makesFirst(evenIfSomeFail: false, then: { [weak self] in self?.continueWithPendingResults() }) { return }
        guard hasPendingResults else { return }
        // A merged PDF or an exported edit replaces the files it was made from, not only the one it's listed under.
        let replacesWholeList = isJoiningAction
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
                if !replacesWholeList { newItems.append(item) }
                continue
            }
            let origin = item.originalFolder ?? (isTemporary(item.url) ? nil : item.url.deletingLastPathComponent())
            // The space this run saved counts once the result that comes out in the end is kept.
            let sources = item.joinedResult == nil ? [item] : items
            let saving = sources.reduce(0) { $0 + $1.earlierSaving + spaceSaved(by: $1) }
            let counted = sources.reduce(0) { $0 + $1.countedSaving }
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
                next.isUnsavedResult = true
                if replacement[item.id] == nil {
                    replacement[item.id] = next.id
                    next.earlierSaving = saving
                    next.countedSaving = counted
                }
                newItems.append(next)
            }
        }

        guard !replaced.isEmpty else {
            showToast("These results can't be used in another action.", symbol: "exclamationmark.triangle.fill")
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
            cropBases[id] = nil
            cropRatios[id] = nil
            frameTimes[id] = nil
            addedFrames[id] = nil
        }
        let previousSelection = selectedID
        items = newItems
        activeKind = resultKind
        if let previousSelection, let next = replacement[previousSelection] {
            selectedID = next
        } else if selectedItem == nil {
            selectedID = items.first?.id
        }
        // Back to choosing the next action. Rotate starts unchanged, so a turn isn't applied twice.
        action = nil
        videoAction = nil
        pdfAction = nil
        rotations = [:]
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
        // Only this file's unsaved result goes. The other files keep theirs, and a merged PDF or joined video
        // stays too: it belongs to the whole list.
        handOverJoinedResult(from: id)
        discardStaged(id)
        resultKeys[id] = nil
        savedFiles[id] = nil
        savedCopies[id] = nil
        items.removeAll { $0.id == id }
        purgeUnusedPastedFiles()
        cropRects[id] = nil
        cropBases[id] = nil
        cropRatios[id] = nil
        rotations[id] = nil
        frameTimes[id] = nil
        addedFrames[id] = nil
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
            if !hasPendingResults {
                for i in kept.indices {
                    kept[i].status = .idle
                    kept[i].progress = nil
                }
            }
            clearedSnapshot = ClearedSnapshot(items: kept, selectedID: selectedID, activeKind: activeKind,
                                              action: action, videoAction: videoAction, pdfAction: pdfAction,
                                              cropRects: cropRects, cropBases: cropBases, cropRatios: cropRatios,
                                              editClips: editSession.clips, frameTimes: frameTimes,
                                              addedFrames: addedFrames, exportedFrames: exportedFrames,
                                              mergeSession: mergeSession, pageSelection: pageSelection,
                                              stagedDirs: stagedDirs, stagingRun: stagingRun, resultKeys: resultKeys,
                                              rotations: rotations, resultsWereCopied: resultsWereCopied,
                                              historyRecordID: historyRecordID, revertPoint: revertPoint,
                                              joinedRowSelected: joinedRowSelected)
            // Unsaved results go with the snapshot, so Undo brings them back as well.
            stagedDirs = [:]
            stagingRun = nil
            let count = kept.count
            showToast("Cleared \(count) \(count == 1 ? "file" : "files")", symbol: "trash",
                      duration: 6, actionTitle: "Undo") { [weak self] in self?.undoClear() }
        } else if !undoable {
            dropClearedSnapshot()
        }
        discardStaging()
        items = []
        selectedID = nil
        cropRects = [:]
        cropBases = [:]
        cropRatios = [:]
        rotations = [:]
        editSession.clear()
        frameTimes = [:]
        addedFrames = [:]
        cropPreview = nil
        action = nil
        videoAction = nil
        pdfAction = nil
        mergeSession = MergeSession()
        pageSelection = PageSelectionSession()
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
        cropBases = snapshot.cropBases
        cropRatios = snapshot.cropRatios
        frameTimes = snapshot.frameTimes
        addedFrames = snapshot.addedFrames
        exportedFrames = snapshot.exportedFrames
        mergeSession = snapshot.mergeSession
        pageSelection = snapshot.pageSelection
        stagedDirs = snapshot.stagedDirs
        stagingRun = snapshot.stagingRun
        resultKeys = snapshot.resultKeys
        rotations = snapshot.rotations
        resultsWereCopied = snapshot.resultsWereCopied
        historyRecordID = snapshot.historyRecordID
        revertPoint = snapshot.revertPoint
        joinedRowSelected = snapshot.joinedRowSelected
        syncPDFSessions()
        editSession.restore(snapshot.editClips, sources: editSources)
        if action == .crop { refreshCropPreview() }
        toast = nil
    }

    private func forgetClearedSnapshot() {
        guard clearedSnapshot != nil else { return }
        dropClearedSnapshot()
        purgeUnusedPastedFiles()
    }

    /// Undo is no longer possible: the unsaved results it was holding on to go too.
    private func dropClearedSnapshot() {
        let run = clearedSnapshot?.stagingRun
        clearedSnapshot = nil
        if let run, !clipboardHolds(run) { try? FileManager.default.removeItem(at: run) }
    }

    /// The window was closed (⌘W or the red button): forget every image and video, so the next time starts clean.
    func resetForClosedWindow() {
        dropClearedSnapshot()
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
        if joinedRowSelected { joinedRowSelected = false }
        guard selectedID != id else { return }
        selectedID = id
        if let item = items.first(where: { $0.id == id }), item.kind != activeKind {
            activeKind = item.kind
        }
        if action == .crop { refreshCropPreview() }
    }

    func choose(_ newAction: ImageAction) {
        if newAction != action {
            dropLiveResults()
            forgetLastRun()
        }
        action = newAction
        if newAction == .crop {
            refreshCropPreview()
        } else {
            cropPreview = nil     // the large preview isn't needed outside Crop
        }
    }

    func chooseVideo(_ newAction: VideoAction) {
        if newAction != videoAction { forgetLastRun() }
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
        if newAction != pdfAction { forgetLastRun() }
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

    /// Start Over in Organize has nothing to do.
    var pagesAreUntouched: Bool { mergeSession.isUntouched(items.filter { $0.kind == .pdf }.map { $0.url }) }

    /// ⌘Z: brings back cleared files, or takes back the last page change in Organize.
    var canUndo: Bool {
        guard !isRunning else { return false }
        return clearedSnapshot != nil || canUndoPages
    }

    private var canUndoPages: Bool {
        activeKind == .pdf && pdfAction == .organize && joinedResultOnShow == nil && mergeSession.canUndo
    }

    func undo() {
        guard canUndo else { return }
        if canUndoPages { mergeSession.undo() } else { undoClear() }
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
        // Pages in a folder of their own: show the folder, not one window for each.
        let outputs = items.flatMap { item -> [URL] in
            guard item.kind == activeKind, let output = resultURL(of: item) else { return [] }
            guard let saved = savedFiles[item.id] else { return [output] }
            return saved.folder.map { [$0] } ?? saved.files
        }
        if !outputs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
    }

    /// "report_pages", for the pages of report.pdf.
    static func pagesFolderName(for pdf: URL) -> String {
        OutputNaming.sanitize(pdf.deletingPathExtension().lastPathComponent) + "_pages"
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
            let (box, metadata) = await Task.detached(priority: .utility) {
                let image = kind == .pdf
                    ? ImagePreview.pdfFirstPage(url: url, maxPixel: 240)
                    : ImagePreview.cgImage(url: url, maxPixel: 240)
                return (SendableBox(value: image), kind == .image ? PhotoMetadata.read(url) : nil)
            }.value
            if let i = index(of: id) { items[i].metadata = metadata }
            if let cg = box.value, let i = index(of: id) {
                items[i].thumbnail = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
            if kind == .pdf {
                let locked = await Task.detached(priority: .utility) { PDFLock.isLocked(url) }.value
                if let i = index(of: id), locked { items[i].needsPassword = true }
            }

            if item.kind == .image, let runner = app.runner, let size = await runner.pixelSize(of: url), let i = index(of: id) {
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

    // MARK: - Rotate helpers

    func rotation(of item: ImageItem) -> RotateSettings { rotations[item.id] ?? RotateSettings() }

    /// How the small picture in the list is turned. Only in Rotate & flip: everywhere else it's the file as it is.
    func turnOnShow(for item: ImageItem) -> RotateSettings {
        activeKind == .image && action == .rotate ? rotation(of: item) : RotateSettings()
    }

    /// That turn in words, for VoiceOver.
    func turnDescription(for item: ImageItem) -> String {
        let turn = turnOnShow(for: item)
        return turn.isUnchanged ? "" : turn.summary
    }

    /// The images the Rotate & flip buttons change.
    var imagesToRotate: [ImageItem] {
        let images = items.filter { $0.kind == .image }
        return rotatesAllImages ? images : images.filter { $0.id == selectedID }
    }

    /// Turns or resets `imagesToRotate`. Each image goes on from its own turn.
    func rotate(_ change: (inout RotateSettings) -> Void) {
        var changed = rotations
        for item in imagesToRotate { change(&changed[item.id, default: RotateSettings()]) }
        rotations = changed
    }

    // MARK: - Crop helpers

    /// The ratio of this image's crop: Free until one is picked for it.
    func cropRatio(for id: UUID) -> CropRatio { cropRatios[id] ?? CropRatio() }

    /// The crop box was drawn, moved or resized by hand. Ratios picked after this are fitted into this box.
    func setCrop(_ rect: CGRect?, for id: UUID) {
        cropRects[id] = rect
        cropBases[id] = rect.map { CropBase(rect: $0, swapped: cropRatio(for: id).swapped) }
    }

    /// Changes the ratio of the selected image and reshapes its crop to it.
    private func changeCropRatio(_ change: (inout CropRatio) -> Void) {
        guard let item = selectedItem, let size = item.pixelSize else { return }
        var chosen = cropRatio(for: item.id)
        change(&chosen)
        cropRatios[item.id] = chosen
        guard let ratio = chosen.ratio(imageSize: size) else { return }
        let bounds = CGRect(origin: .zero, size: size)
        // Always from the box the crop started from (the whole picture until one is drawn), not from the last
        // ratio's box, which would get smaller with every ratio that is tried.
        cropRects[item.id] = cropBases[item.id]?.crop(ratio: ratio, swapped: chosen.swapped, bounds: bounds)
            ?? CropGeometry.fit(ratio: ratio, in: bounds, bounds: bounds)
    }

    func setCropKind(_ kind: CropRatioKind) {
        changeCropRatio { chosen in
            if kind == .custom, chosen.kind != .custom {
                // Starts from the numbers typed last. A 0 left behind would pick Custom without a crop.
                let isUsable = cropSettings.customWidth > 0 && cropSettings.customHeight > 0
                chosen.customWidth = isUsable ? cropSettings.customWidth : 1
                chosen.customHeight = isUsable ? cropSettings.customHeight : 1
            }
            chosen.kind = kind
        }
    }

    func setCustomCropRatio(width: Double, height: Double) {
        cropSettings.customWidth = width
        cropSettings.customHeight = height
        changeCropRatio { $0.customWidth = width; $0.customHeight = height }
    }

    /// Swap landscape/portrait: turn the crop box around its center, then re-fit.
    func swapCropOrientation() {
        changeCropRatio { $0.swapped.toggle() }
    }

    /// Sets the crop to the object in the picture, cutting away the plain border around it (a solid color or
    /// transparency), so the object runs edge to edge. With a ratio chosen, the box grows around the object to
    /// keep that ratio. Trimming all images gives them all the ratio of the selected one.
    func trimCropToContent(allImages: Bool = false) {
        guard !isRunning, !isTrimmingCrop, let runner = app.runner else { return }
        let targets = allImages ? items.filter { $0.kind == .image }
                                : items.filter { $0.id == selectedID && $0.kind == .image }
        guard !targets.isEmpty else { return }
        isTrimmingCrop = true
        let chosen = selectedID.map(cropRatio(for:)) ?? CropRatio()
        Task {
            var unchanged = 0
            for item in targets {
                guard let size = item.pixelSize,
                      let found = await contentBounds(of: item.url, runner: runner),
                      found.width >= 1, found.height >= 1 else {
                    unchanged += 1
                    continue
                }
                let bounds = CGRect(origin: .zero, size: size)
                var rect = found.intersection(bounds)
                let pad = (max(rect.width, rect.height) * cropSettings.trimPadding / 100).rounded()
                if pad > 0 {
                    rect = rect.insetBy(dx: -pad, dy: -pad).intersection(bounds)
                }
                let content = rect
                if let ratio = chosen.ratio(imageSize: size) {
                    rect = CropGeometry.cover(ratio: ratio, around: rect, bounds: bounds)
                }
                if rect.integral == bounds.integral {
                    unchanged += 1
                } else {
                    cropRects[item.id] = rect
                    cropRatios[item.id] = chosen
                    cropBases[item.id] = CropBase(rect: content, swapped: chosen.swapped, isContent: true)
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

    /// Back to how the image started: no crop, on Free.
    func resetCrop() {
        guard let id = selectedID else { return }
        cropRatios[id] = nil
        setCrop(nil, for: id)
    }

    /// Gives every image the crop and the ratio of the selected one. A free crop is copied in proportion, so its
    /// shape follows each image's shape; with a ratio, every image keeps that ratio.
    func applyCropToAll() {
        guard let item = selectedItem, let size = item.pixelSize, let r = cropRects[item.id] else { return }
        let chosen = cropRatio(for: item.id)
        for other in items where other.kind == .image && other.id != item.id {
            guard let s = other.pixelSize else { continue }
            cropRatios[other.id] = chosen
            if let ratio = chosen.ratio(imageSize: s) {
                let rect = CropGeometry.carryOver(r, from: size, to: s, ratio: ratio)
                cropRects[other.id] = rect
                // Without a box drawn by hand, the next ratio starts from the whole picture there too.
                cropBases[other.id] = cropBases[item.id].map { _ in CropBase(rect: rect, swapped: chosen.swapped) }
            } else {
                let x = s.width / size.width, y = s.height / size.height
                setCrop(CGRect(x: r.minX * x, y: r.minY * y, width: r.width * x, height: r.height * y), for: other.id)
            }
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

    // MARK: Export frame

    var hasAddedFrames: Bool { addedFrames.values.contains { !$0.isEmpty } }

    /// How many images Export frame makes: the added frames of every video, or else the one on screen.
    var frameCount: Int { hasAddedFrames ? addedFrames.values.reduce(0) { $0 + $1.count } : 1 }

    /// The moments that are exported from this video. (Without added frames, only the selected video is used.)
    private func framesToExport(from item: ImageItem) -> [Double] {
        hasAddedFrames ? addedFrames[item.id] ?? [] : [frameTime(for: item)]
    }

    /// The added frame that is the same picture as the one at `time`.
    func addedFrame(at time: Double, in item: ImageItem) -> Double? {
        let halfFrame = 0.5 / max(item.video?.fps ?? 30, 1)
        return addedFrames[item.id]?.first { abs($0 - time) < halfFrame }
    }

    func addFrames(_ times: [Double], from item: ImageItem) {
        // The frame on screen was exported, but not saved yet. It counts as added, so it isn't lost with the next one.
        if !hasAddedFrames {
            for item in items where item.kind == .video && stagedDirs[item.id] != nil {
                addedFrames[item.id] = exportedFrames[item.id]
            }
        }
        let end = max(0, (item.video?.duration ?? 0) - 0.05)
        for time in times.map({ min(max(0, $0), end) }) where addedFrame(at: time, in: item) == nil {
            addedFrames[item.id, default: []].append(time)
        }
        addedFrames[item.id]?.sort()
    }

    func removeFrame(_ time: Double, from item: ImageItem) {
        addedFrames[item.id]?.removeAll { $0 == time }
    }

    func removeAllFrames(from item: ImageItem) {
        addedFrames[item.id] = nil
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
        // A folder of its own every time: when a result is made again, the earlier one stays until the new one is ready.
        let folder = runFolder.appendingPathComponent("\(id.uuidString)-\(UUID().uuidString.prefix(8))", isDirectory: true)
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
        stagingRun.map(clipboardHolds) ?? false
    }

    private func clipboardHolds(_ run: URL) -> Bool {
        guard run == clipboardRun, let count = clipboardChangeCount else { return false }
        return count == NSPasteboard.general.changeCount
    }

    func copyResultsToClipboard() {
        guard !isRunning else { return }
        if makesFirst(then: { [weak self] in self?.copyResultsToClipboard() }) { return }
        var files: [URL] = []
        for item in items where item.kind == activeKind {
            guard let folder = stagedDirs[item.id], case .done(let output, _, _, _) = item.status else { continue }
            files += stagedFiles(in: folder, main: output)
        }
        guard !files.isEmpty else { return }

        if ResultClipboard.copy(files) {
            clipboardRun = stagingRun
            clipboardChangeCount = NSPasteboard.general.changeCount
            resultsWereCopied = true
            let copied = items.filter { $0.kind == activeKind && stagedDirs[$0.id] != nil }
            copied.forEach(markKept)
            recordKept(Set(copied.map(\.id)))
            showToast("Copied to clipboard")
        } else {
            showToast("Couldn't copy to the clipboard", symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Puts the results in their final place: the chosen folder, or next to each original.
    func saveResults() {
        guard !isRunning, hasPendingResults || showsResultLive else { return }
        if makesFirst(then: { [weak self] in self?.saveResults() }) { return }
        guard hasPendingResults else { return }
        let fm = FileManager.default
        // If the clipboard still holds the temporary files, copy instead of move, so a later paste still works.
        let keepStaged = clipboardHoldsStagedResults
        var reserved = Set<String>()
        var saved = Set<UUID>()
        var failed = 0

        for index in items.indices {
            let item = items[index]
            guard item.kind == activeKind,
                  let staged = stagedDirs[item.id],
                  case .done(let output, let inBytes, let outBytes, let note) = item.status else { continue }

            let place = outputFolder ?? defaultDestination(for: item)
            // Crop one picture, save, crop the next, save: the first one is already there.
            if let copy = savedCopy(of: item), let first = copy.files.first {
                if !keepStaged { try? fm.removeItem(at: staged) }
                items[index].status = .done(output: first, inBytes: inBytes, outBytes: outBytes, note: note)
                savedFiles[item.id] = copy
                stagedDirs[item.id] = nil
                markKept(item)
                continue
            }
            do {
                try fm.createDirectory(at: place, withIntermediateDirectories: true)
                let files = stagedFiles(in: staged, main: output)
                // A hundred pages would bury everything else in the folder, so they get one of their own.
                var destination = place
                if item.kind == .pdf, pdfAction == .toImages, files.count > 1 {
                    destination = OutputNaming.uniqueURL(directory: place, stem: Self.pagesFolderName(for: item.url),
                                                         ext: "", reserved: &reserved)
                    try fm.createDirectory(at: destination, withIntermediateDirectories: false)
                }
                var finals: [URL] = []
                for file in files {
                    // A folder has no extension, even when its name has a dot in it ("logo-v1.2_icons").
                    let isFolder = item.resultIsFolder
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
                    finals.append(final)
                }
                if let first = finals.first {
                    items[index].status = .done(output: first, inBytes: inBytes, outBytes: outBytes, note: note)
                    let files = SavedFiles(files: finals, place: place, folder: destination == place ? nil : destination)
                    savedFiles[item.id] = files
                    savedCopies[item.id] = resultKeys[item.id].map { ($0, files) }
                }
                stagedDirs[item.id] = nil
                markKept(item)
                saved.insert(item.id)
            } catch {
                failed += 1
            }
        }

        recordKept(saved)

        if !keepStaged, stagedDirs.isEmpty, let current = stagingRun {
            try? fm.removeItem(at: current)
            stagingRun = nil
        }

        if failed > 0 {
            showToast("Couldn't save some results", symbol: "exclamationmark.triangle.fill")
        } else if !savedResultsAreCurrent {
            // The bar says where they were saved, except when Export frame has another video selected: then it's
            // already about that one.
            if let folder = outputFolder {
                showToast("Saved to \(fm.displayName(atPath: folder.path))")
            } else {
                showToast("Saved next to originals")
            }
        }
    }

    /// This file's saved result, when saving it now would write the same one to the same place again.
    private func savedCopy(of item: ImageItem) -> SavedFiles? {
        guard showsResultLive, let copy = savedCopies[item.id],
              copy.key == resultKey(for: item, settings: settingsKey),
              copy.saved.place.standardizedFileURL == (outputFolder ?? defaultDestination(for: item)).standardizedFileURL,
              copy.saved.files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return copy.saved
    }

    /// How many of the files this action applies to are saved already, and stay as they are when Save is pressed.
    var alreadySavedCount: Int {
        guard showsResultLive else { return 0 }
        return items.filter { $0.kind == activeKind && takesPart($0) && savedCopy(of: $0) != nil }.count
    }

    /// The folders the saved results are in. Empty when they're all next to their originals.
    var savedElsewhere: Set<URL> {
        var folders = Set<URL>()
        var allNextToOriginals = true
        for item in items where item.kind == activeKind {
            guard let result = resultURL(of: item) else { continue }
            let folder = (savedFiles[item.id]?.place ?? result.deletingLastPathComponent()).standardizedFileURL
            folders.insert(folder)
            let original = item.originalFolder ?? item.url.deletingLastPathComponent()
            if folder != original.standardizedFileURL { allNextToOriginals = false }
        }
        return allNextToOriginals ? [] : folders
    }

    /// Where Save puts the results when no folder was chosen and every file was pasted, so none has a folder of its
    /// own: Downloads. nil means next to the originals.
    var folderForPastedFiles: URL? {
        let files = items.filter { $0.kind == activeKind }
        guard let first = files.first,
              files.allSatisfy({ isTemporary($0.url) && $0.originalFolder == nil }) else { return nil }
        return defaultDestination(for: first)
    }

    // MARK: Results that are out of date

    private func text<T: Encodable>(_ settings: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(settings)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The current action's settings as text, so two moments can be compared.
    private var settingsKey: String {
        switch activeKind {
        case .image:
            guard let action else { return "" }
            switch action {
            case .optimize: return "optimize" + text(optimize)
            case .compress: return "compress" + text(compress)
            case .convert: return "convert" + text(convert)
            case .resize: return "resize" + text(resize)
            case .removeBackground: return "removeBackground" + text(backgroundRemoval)
            case .beautify: return "beautify" + text(beautify)
            case .icons:
                // A set has no order of its own, so its text could differ while nothing changed.
                var rest = icons
                rest.platforms = []
                return "icons\(icons.platforms.map(\.rawValue).sorted())" + text(rest)
            case .crop, .rotate, .metadata: return action.rawValue
            }
        case .video:
            guard let videoAction else { return "" }
            switch videoAction {
            case .optimize: return "optimize" + text(videoOptimize)
            case .compress: return "compress" + text(videoCompress)
            case .downscale: return "downscale" + text(videoDownscale)
            case .convert: return "convert" + text(videoConvert)
            case .frame: return "frame" + text(frameFormat)
            case .edit:
                var clips = Hasher()
                for clip in editSession.clips {
                    clips.combine(clip.url)
                    clips.combine(clip.start)
                    clips.combine(clip.end)
                }
                return "edit" + text(videoEdit) + "\(clips.finalize())"
            }
        case .pdf:
            guard let pdfAction else { return "" }
            switch pdfAction {
            case .optimize: return "optimize" + text(pdfOptimize)
            case .compress: return "compress" + text(pdfCompress)
            case .toImages: return "toImages" + text(pdfToImages)
            case .organize:
                var pages = Hasher()
                for page in mergeSession.blocks.flatMap(\.pages) {
                    pages.combine(page.source)
                    pages.combine(page.pageIndex)
                }
                return "organize" + text(pdfOrganize) + "\(pages.finalize())"
            }
        }
    }

    /// Everything that shapes one file's result: the action's settings, and what is set for this file alone.
    private func resultKey(for item: ImageItem, settings: String) -> String {
        if activeKind == .image, action == .crop {
            guard let rect = cropRects[item.id] else { return settings + " none" }
            let sides = [rect.minX, rect.minY, rect.width, rect.height].map { Int($0.rounded()) }
            return settings + " \(sides)"
        }
        if activeKind == .image, action == .rotate {
            // Turning all the way round changes nothing.
            let turn = rotation(of: item)
            return settings + " \(turn.normalizedAngle) \(turn.mirrored)"
        }
        if activeKind == .video, videoAction == .frame { return settings + " \(framesToExport(from: item))" }
        if activeKind == .pdf, pdfAction == .toImages {
            return settings + " \(pageSelection.exportPages(for: item.url).map { "\($0)" } ?? "all")"
        }
        return settings
    }

    /// Organize and video Edit make one result from the whole list.
    private var isJoiningAction: Bool {
        (activeKind == .pdf && pdfAction == .organize) || (activeKind == .video && videoAction == .edit)
    }

    /// Files whose waiting result isn't what the window shows any more, and files that were added after the run.
    private var filesToUpdate: Set<UUID> {
        guard hasPendingResults else { return [] }
        let settings = settingsKey
        return Set(items.filter { item in
            guard item.kind == activeKind else { return false }
            if let made = resultKeys[item.id] { return made != resultKey(for: item, settings: settings) }
            // Added since. A frame is exported from one video only, and joined files share one result.
            if isJoiningAction || (activeKind == .video && videoActionIsSingle) { return false }
            return takesPart(item)
        }.map(\.id))
    }

    /// The waiting results don't match the settings, crop, pages, clips or files in the window any more.
    var resultsNeedUpdate: Bool { !filesToUpdate.isEmpty }

    /// How many files were added after the run, when that is the only thing that changed. Otherwise 0.
    private var filesWaitingToJoin: Int {
        let ids = filesToUpdate
        return ids.allSatisfy { resultKeys[$0] == nil } ? ids.count : 0
    }

    /// What makes the waiting results out of date, for the bar.
    enum ResultChange {
        case addedFiles(Int), removedFiles, pages, clips, frames, settings
    }

    var resultChange: ResultChange {
        if activeKind == .video, videoAction == .frame {
            // The same format as before, so it's the moments that changed.
            let settings = settingsKey
            return filesToUpdate.allSatisfy { resultKeys[$0]?.hasPrefix(settings) ?? true } ? .frames : .settings
        }
        guard isJoiningAction, let revertPoint else {
            let added = filesWaitingToJoin
            return added > 0 ? .addedFiles(added) : .settings
        }
        let files = Set(items.filter { $0.kind == activeKind }.map(\.id))
        let added = files.subtracting(revertPoint.keys.keys).count
        if added > 0 { return .addedFiles(added) }
        if files.count < revertPoint.keys.count { return .removedFiles }
        if revertPoint.joinedSettings != joinedSettings { return .settings }
        return activeKind == .pdf ? .pages : .clips
    }

    /// How many results an update makes again.
    var updateCount: Int { filesToUpdate.count }

    /// The last run still matches the window: the same action and settings, and the same crop, pages or clips.
    var lastRunIsCurrent: Bool {
        let settings = settingsKey
        return items.allSatisfy { item in
            guard item.kind == activeKind else { return true }
            // Left out of the run. It's still up to date unless there is something to do with it now.
            guard let made = resultKeys[item.id] else { return isJoiningAction || !takesPart(item) }
            return made == resultKey(for: item, settings: settings)
        }
    }

    /// The bar can keep saying "Saved": running again would make the same files. False once anything changed, when
    /// Export frame has another video selected, and when the saved files are gone.
    var savedResultsAreCurrent: Bool {
        guard !hasPendingResults, hasResults, lastRunIsCurrent else { return false }
        if activeKind == .video, videoActionIsSingle, selectedItem.flatMap(resultURL(of:)) == nil { return false }
        return resultOutputs.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The results have to be made again before they can be judged and saved. Actions that show every change on the
    /// picture right away don't need that: there Save simply applies them.
    var needsUpdateBeforeSaving: Bool {
        guard resultsNeedUpdate, !showsResultLive else { return false }
        // Once the cutout is made, its edges and background change live. A new file has no cutout yet.
        if activeKind == .image, action == .removeBackground { return filesWaitingToJoin > 0 }
        return true
    }

    /// Why results that are out of date can't be made again yet, in words. Until then they can't be saved, copied or
    /// continued with.
    var updateBlockedReason: String? {
        guard resultsNeedUpdate else { return nil }
        return runBlockedReason ?? (failedFileStopsMerge ? "Remove the failed file to update" : nil)
    }

    var updateIsBlocked: Bool { updateBlockedReason != nil }

    /// A PDF that couldn't be merged still has pages in the new PDF, so updating would fail the same way again.
    private var failedFileStopsMerge: Bool {
        guard activeKind == .pdf, pdfAction == .organize else { return false }
        let sources = Set(mergeSession.blocks.flatMap { $0.pages.map(\.source) })
        return items.contains { item in
            guard case .failed = item.status else { return false }
            return sources.contains(item.url)
        }
    }

    /// Makes the results that are out of date again, with the current settings. Each earlier result is kept until its
    /// new one is ready. Returns false when it was cancelled or something went wrong, so nothing is saved unseen.
    @discardableResult
    func updateResults() async -> Bool {
        let ids = filesToUpdate
        guard !isRunning, !ids.isEmpty else { return false }
        runHadTrouble = true          // stays true if the run can't even start
        switch activeKind {
        case .image: await runImages(updating: ids)
        case .video: await runVideos(updating: ids)
        case .pdf: await runPDFs(updating: ids)
        }
        return !runHadTrouble && !runWasCancelled && hasPendingResults && !resultsNeedUpdate
    }

    /// Makes the files of an action that shows its result live, or only the ones that changed since they were copied.
    /// Returns false when there is nothing to go on with. After Cancel everything is as it was before.
    private func makeLiveResults(evenIfSomeFail: Bool) async -> Bool {
        guard !isRunning else { return false }
        runHadTrouble = false
        runWasCancelled = false
        keepsWhenDone = true
        defer { keepsWhenDone = false }
        if hasPendingResults { await updateResults() } else { await run() }
        if runWasCancelled {
            discardResults()
            return false
        }
        return hasPendingResults && !resultsNeedUpdate && (evenIfSomeFail || !runHadTrouble)
    }

    /// Save, Copy and Continue always use what the window shows. When the results are out of date, or not made yet in an
    /// action that shows them live, they are made first and `next` follows by itself. Returns true when that was needed.
    private func makesFirst(evenIfSomeFail: Bool = true, then next: @escaping () -> Void) -> Bool {
        finishTyping()
        if showsResultLive {
            guard !hasPendingResults || resultsNeedUpdate else { return false }
            guard canMakeLiveResults else { NSSound.beep(); return true }
            Task { if await makeLiveResults(evenIfSomeFail: evenIfSomeFail) { next() } }
            return true
        }
        guard resultsNeedUpdate else { return false }
        guard !isRunning, !updateIsBlocked else { NSSound.beep(); return true }
        Task { if await updateResults() { next() } }
        return true
    }

    /// The main button while results wait: Save, or Update when the results have to be made again first.
    func confirmResults() {
        // Return in a text field also presses this button. Then it only confirms what was typed: saving there would
        // write files the user hasn't seen yet.
        let event = NSApp.currentEvent
        let typing = event?.type == .keyDown && event?.timestamp == lastChangeEvent
        finishTyping()
        if typing, showsResultLive { return }
        if needsUpdateBeforeSaving || (typing && resultsNeedUpdate) {
            guard !updateIsBlocked else { NSSound.beep(); return }
            Task { await updateResults() }
        } else {
            saveResults()
        }
    }

    /// ⌘↩: runs the action, or makes the waiting results again after a change.
    var canRunOrUpdate: Bool {
        guard !isRunning, hasAction, !showsResultLive, runBlockedReason == nil else { return false }
        return hasPendingResults ? needsUpdateBeforeSaving && !updateIsBlocked : runCount > 0
    }

    func runOrUpdate() async {
        if hasPendingResults { await updateResults() } else { await run() }
    }

    // MARK: Revert

    /// Settings of Organize or Edit, without their pages or clips.
    private var joinedSettings: String {
        switch activeKind {
        case .pdf where pdfAction == .organize: return text(pdfOrganize)
        case .video where videoAction == .edit: return text(videoEdit)
        default: return ""
        }
    }

    private func makeRevertPoint() -> RevertPoint {
        func keep<T>(_ path: ReferenceWritableKeyPath<Workspace, T>) -> (Workspace) -> Void {
            let value = self[keyPath: path]
            return { $0[keyPath: path] = value }
        }
        let restore: [(Workspace) -> Void]
        switch activeKind {
        case .image:
            switch action {
            case .optimize?: restore = [keep(\.optimize)]
            case .compress?: restore = [keep(\.compress)]
            case .convert?: restore = [keep(\.convert)]
            case .resize?: restore = [keep(\.resize)]
            case .crop?: restore = [keep(\.cropRects), keep(\.cropBases), keep(\.cropRatios)]
            case .removeBackground?: restore = [keep(\.backgroundRemoval)]
            case .beautify?: restore = [keep(\.beautify)]
            case .icons?: restore = [keep(\.icons)]
            case .rotate?: restore = [keep(\.rotations)]
            case .metadata?, nil: restore = []
            }
        case .video:
            switch videoAction {
            case .optimize?: restore = [keep(\.videoOptimize)]
            case .compress?: restore = [keep(\.videoCompress)]
            case .downscale?: restore = [keep(\.videoDownscale)]
            case .convert?: restore = [keep(\.videoConvert)]
            case .frame?: restore = [keep(\.frameFormat), keep(\.frameTimes), keep(\.addedFrames)]
            case .edit?:
                let clips = editSession.clips
                restore = [keep(\.videoEdit), { $0.editSession.restore(clips, sources: $0.editSources) }]
            case nil: restore = []
            }
        case .pdf:
            switch pdfAction {
            case .optimize?: restore = [keep(\.pdfOptimize)]
            case .compress?: restore = [keep(\.pdfCompress)]
            case .toImages?:
                let files = pageSelection.files
                restore = [keep(\.pdfToImages), { $0.pageSelection.restore(files) }]
            case .organize?:
                let blocks = mergeSession.blocks
                restore = [keep(\.pdfOrganize), { $0.mergeSession.blocks = blocks }]
            case nil: restore = []
            }
        }
        let settings = settingsKey
        let files = items.filter { $0.kind == activeKind }
        return RevertPoint(keys: Dictionary(uniqueKeysWithValues: files.map { ($0.id, resultKey(for: $0, settings: settings)) }),
                           joinedSettings: joinedSettings, restore: restore)
    }

    /// Every waiting result was made with these settings.
    private func waitingResultsMatch(_ point: RevertPoint) -> Bool {
        items.allSatisfy { stagedDirs[$0.id] == nil || resultKeys[$0.id] == point.keys[$0.id] }
    }

    /// The results are only out of date because of a setting, so going back to the old one makes them right again.
    /// With files added there is nothing to go back to, and a merged PDF needs all the files it was made from.
    var canRevert: Bool {
        guard hasPendingResults, let revertPoint, waitingResultsMatch(revertPoint) else { return false }
        let files = Set(items.filter { $0.kind == activeKind }.map(\.id))
        return isJoiningAction ? files == Set(revertPoint.keys.keys) : files.isSubset(of: revertPoint.keys.keys)
    }

    /// Puts back the settings the waiting results were made with, so they can be saved as they are.
    func revertSettings() {
        finishTyping()
        guard !isRunning, canRevert, let revertPoint else { return }
        for step in revertPoint.restore { step(self) }
        syncPDFSessions()
        syncEditSession()
    }

    /// Ends editing in a text field, so a number that was typed but not confirmed counts.
    private func finishTyping() {
        guard let window = NSApp.keyWindow, window.firstResponder is NSText else { return }
        window.makeFirstResponder(nil)
    }

    /// Some results would be lost if the list went away now. Results that were copied are safe on the clipboard.
    var hasUnsavedResults: Bool { unsavedResultCount > 0 }

    /// Waiting results that weren't copied either (also those being updated right now), plus results the user continued
    /// with and hasn't saved since.
    var unsavedResultCount: Int {
        let waiting = resultsWereCopied ? 0 : stagedDirs.count
        return max(waiting, keepsWhenDone ? batch?.total ?? 1 : 0) + unsavedContinuations.count
    }

    /// Results the user continued with that nothing newer stands in for. A waiting merged PDF or joined video holds
    /// everything in the list, so then there are none.
    private var unsavedContinuations: [ImageItem] {
        guard !(hasPendingResults && isJoiningAction) else { return [] }
        return items.filter { $0.isUnsavedResult && stagedDirs[$0.id] == nil }
    }

    /// This file's result was saved or copied, so the unsaved file it was made from doesn't matter any more.
    private func markKept(_ item: ImageItem) {
        for i in items.indices where items[i].id == item.id || item.joinedResult != nil {
            items[i].isUnsavedResult = false
        }
    }

    /// Saves the results the user continued with, as they are. They stay in the list too.
    func saveContinuations() {
        let fm = FileManager.default
        var reserved = Set<String>()
        var folders = Set<URL>()
        var failed = 0
        for item in unsavedContinuations {
            let destination = outputFolder ?? defaultDestination(for: item)
            do {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                let final = OutputNaming.uniqueURL(directory: destination,
                                                   stem: item.url.deletingPathExtension().lastPathComponent,
                                                   ext: item.url.pathExtension,
                                                   reserved: &reserved)
                try fm.copyItem(at: item.url, to: final)
                folders.insert(destination)
                markKept(item)
                countSavedSpace([item.id])
            } catch {
                failed += 1
            }
        }
        if failed > 0 {
            showToast("Couldn't save some results", symbol: "exclamationmark.triangle.fill")
        } else if let folder = folders.first {
            showToast(folders.count == 1 ? "Saved to \(fm.displayName(atPath: folder.path))" : "Saved next to originals")
        }
    }

    /// The user chose not to save them, so don't ask again.
    func forgetContinuations() {
        for i in items.indices { items[i].isUnsavedResult = false }
    }

    /// Throws the waiting results away, so the action can be run again.
    func discardResults() {
        guard !isRunning else { return }
        discardStaging()
        forgetProblems()
    }

    /// Clears the "skipped" and "failed" marks of an earlier run.
    private func forgetProblems() {
        for i in items.indices {
            switch items[i].status {
            case .skipped, .failed: items[i].status = .idle
            default: break
            }
        }
    }

    /// An action that shows its result live never locks the action menu. What it still holds was copied already, or
    /// couldn't be saved, and can be made again.
    func dropLiveResults() {
        if showsResultLive, !isRunning { discardStaging() }
    }

    /// Another action was chosen: what the last one did (saved results included) isn't about this one.
    private func forgetLastRun() {
        forgetProblems()
        for i in items.indices where stagedDirs[items[i].id] == nil {
            if case .done = items[i].status { items[i].status = .idle }
            resultKeys[items[i].id] = nil
            savedFiles[items[i].id] = nil
        }
    }

    // MARK: The merged PDF or joined video

    /// Stands for the merged result's own row wherever a file's id is expected.
    static let joinedRowID = UUID()

    /// The file the merged PDF or joined video is kept with: one of those it was made from.
    var joinedOwner: ImageItem? {
        items.first { $0.kind == activeKind && $0.joinedResult != nil && resultURL(of: $0) != nil }
    }

    private var showsJoinedResult: Bool { joinedRowSelected && joinedOwner != nil }

    /// The merged PDF or joined video to show in the middle, while its row is selected.
    var joinedResultOnShow: URL? { showsJoinedResult ? joinedOwner.flatMap(resultURL(of:)) : nil }

    /// What the list highlights: a file, or the merged result's own row.
    var selectedRow: UUID? { showsJoinedResult ? Self.joinedRowID : selectedID }

    func selectRow(_ id: UUID) {
        if id == Self.joinedRowID { joinedRowSelected = true } else { select(id) }
    }

    /// The title above the files: "Made from 3 PDFs" while the merged result holds all of them, otherwise "3 PDFs".
    var filesTitle: String {
        guard let joined = joinedOwner?.joinedResult, lastRunIsCurrent,
              joined.sources == items.filter({ $0.kind == activeKind }).count else { return countText }
        return "Made from \(countText)"
    }

    /// Takes the merged PDF or joined video out of the list. An unsaved one is thrown away; a saved file stays on disk.
    func removeJoinedResult() {
        guard !isRunning, let id = joinedOwner?.id, let i = index(of: id) else { return }
        if isStaged(id) { return discardResults() }
        items[i].status = .idle
        resultKeys[id] = nil
        savedFiles[id] = nil
        joinedRowSelected = false
    }

    /// When the file that a merged PDF or joined video is kept with leaves the list, the result moves to another one.
    private func handOverJoinedResult(from id: UUID) {
        guard let from = index(of: id), items[from].joinedResult != nil, resultURL(of: items[from]) != nil else { return }
        let others = items.indices.filter { items[$0].id != id && items[$0].kind == items[from].kind }
        // Not to a file that failed, if there's a choice: its reason would disappear.
        guard let to = others.first(where: { if case .idle = items[$0].status { return true } else { return false } })
                ?? others.first else { return }
        let next = items[to].id
        items[to].status = items[from].status
        items[to].joinedResult = items[from].joinedResult
        resultKeys[next] = resultKeys[id]
        savedFiles[next] = savedFiles[id]
        stagedDirs[next] = stagedDirs[id]
        stagedDirs[id] = nil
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
        resultKeys = [:]
        savedFiles = [:]
        resultsWereCopied = false
        historyRecordID = nil
        recordedFiles = []
        revertPoint = nil
        joinedRowSelected = false
        for i in items.indices where waiting.contains(items[i].id) { items[i].status = .idle }

        if let current = stagingRun {
            if !clipboardHoldsStagedResults { try? FileManager.default.removeItem(at: current) }
            stagingRun = nil
        }
        // An older run that was only kept for the clipboard can go once the clipboard has moved on.
        if let held = clipboardRun, held != stagingRun, held != clearedSnapshot?.stagingRun,
           clipboardChangeCount != NSPasteboard.general.changeCount {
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
        finishTyping()
        guard runBlockedReason == nil else { return }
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

    /// Starts a run and returns the folder its results go to. A new run throws earlier results away. An update keeps
    /// them, and replaces each one when its new version is ready (see `finish`).
    private func startRun(updating: Bool) -> URL {
        isRunning = true
        stopEarlyWork()
        runHadTrouble = false
        startedPoint = makeRevertPoint()
        if updating, let current = stagingRun { return current }
        discardStaging()
        for i in items.indices where items[i].kind == activeKind {
            items[i].status = .idle
            items[i].progress = nil
        }
        return beginStagingRun()
    }

    /// Puts one file's outcome in the list. `key` is what it was made from (nil when that doesn't matter).
    private func finish(_ item: ImageItem, _ status: ItemStatus, in folder: URL? = nil, key: String?,
                        joined: JoinedResult? = nil) {
        guard let i = index(of: item.id) else { return }
        let earlier = stagedDirs[item.id]
        items[i].status = status
        items[i].progress = nil
        items[i].joinedResult = joined
        resultKeys[item.id] = key
        if case .done = status {
            stagedDirs[item.id] = folder
            resultsWereCopied = false
        } else {
            stagedDirs[item.id] = nil
            if earlier != nil { runHadTrouble = true }
        }
        if case .failed = status { runHadTrouble = true }
        if let earlier, earlier != folder, !clipboardHoldsStagedResults {
            try? FileManager.default.removeItem(at: earlier)
        }
    }

    /// The run was cancelled before this file was done. An update puts the earlier result back.
    private func cancelFile(_ item: ImageItem, key: String, updating: Bool) {
        runHadTrouble = true
        guard updating else { return finish(item, .skipped("Cancelled"), key: key) }
        putBack(item)
    }

    /// Back to how the file was before the run touched it.
    private func putBack(_ item: ImageItem) {
        guard let i = index(of: item.id) else { return }
        items[i].status = item.status
        items[i].progress = nil
    }

    /// An update found that this file isn't part of the action any more: its crop was removed, or all its pages were
    /// turned off. Its earlier result goes, which is what the user asked for.
    private func leaveOut(_ item: ImageItem) {
        let hadTrouble = runHadTrouble
        finish(item, .idle, key: nil)
        runHadTrouble = hadTrouble
    }

    /// Organize and Edit make one result, kept with `owner`. Any other file that still carries an earlier one
    /// gives it up, and the files that went in stay as they are: nothing was skipped.
    private func finishJoined(_ owner: ImageItem, _ status: ItemStatus, in folder: URL, key: String,
                              joined: JoinedResult?) {
        for item in items where item.kind == activeKind && item.id != owner.id {
            finish(item, .idle, key: nil)
        }
        runHadTrouble = false
        finish(owner, status, in: folder, key: key, joined: joined)
        joinedRowSelected = joined != nil
    }

    /// Starts the batch counter. Every run calls this first.
    private func beginBatch(total: Int, updating: Bool) {
        cancelRequested = false
        if !updating {
            historyRecordID = nil
            recordedFiles = []
        }
        batch = BatchProgress(verb: updating && !showsResultLive ? "Update" : runVerb, total: total)
    }

    private func advanceBatch(to name: String, done: Int) {
        batch?.currentName = name
        batch?.done = done
        batch?.currentFraction = 0
    }

    private func endBatch(updating: Bool) {
        batch = nil
        runWasCancelled = cancelRequested
        cancelRequested = false
        // An update that was cancelled halfway leaves results of both the old and the new settings. Then neither is
        // right for all of them.
        if let startedPoint, waitingResultsMatch(startedPoint) { revertPoint = startedPoint }
        startedPoint = nil
        if NSApp.isActive == false, let summary = runSummary, summary.done + summary.failed > 0 {
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    /// These files' results were just saved or copied. Now they count: in the total, and in the history the empty
    /// window shows. Results that are thrown away never do.
    private func recordKept(_ kept: Set<UUID>) {
        guard let history, history.isEnabled, !kept.isEmpty, let action = currentActionSummary else { return }
        countSavedSpace(kept)
        recordedFiles.formUnion(kept)
        var urls: [URL] = []
        var inBytes: Int64 = 0
        var outBytes: Int64 = 0
        var notes = Set<String>()
        for item in items where recordedFiles.contains(item.id) {
            guard case .done(_, let itemIn, let itemOut, let note) = item.status else { continue }
            notes.insert(note)
            // A result the user kept editing lives in a temporary folder; name it after where it came from.
            urls.append(item.originalFolder.map { $0.appendingPathComponent(item.name) } ?? item.url)
            inBytes += itemIn
            outBytes += itemOut
        }
        guard !urls.isEmpty else { return }
        var made = inBytes == 0 && notes.count == 1 ? notes.first : nil
        // A merged PDF or joined video isn't a smaller version of one file: "alpha_merged.pdf", "New PDF, 9 pages".
        if let owner = joinedOwner, let joined = owner.joinedResult, let output = resultURL(of: owner) {
            urls = [output]
            made = "\(joined.title), \(joined.detail)"
            inBytes = 0
        }
        let record = JobRecord(name: JobHistory.jobName(for: urls),
                               fileCount: urls.count,
                               kind: activeKind.rawValue,
                               actionTitle: action.title,
                               actionSymbol: action.symbol,
                               inBytes: inBytes,
                               outBytes: outBytes,
                               made: made)
        if let historyRecordID {
            history.replace(historyRecordID, with: record)
        } else {
            history.record(record)
            historyRecordID = record.id
        }
    }

    /// Adds what these files saved to the total, minus what they already added.
    private func countSavedSpace(_ kept: Set<UUID>) {
        guard let history, history.isEnabled else { return }
        // A merged PDF or joined video stands for every file in the list.
        let isJoined = joinedOwner.map { kept.contains($0.id) } ?? false
        var bytes: Int64 = 0
        var files = 0
        for i in items.indices where isJoined || kept.contains(items[i].id) {
            let saving = items[i].earlierSaving + spaceSaved(by: items[i])
            guard saving > items[i].countedSaving else { continue }
            bytes += saving - items[i].countedSaving
            if items[i].countedSaving == 0 { files += 1 }
            items[i].countedSaving = saving
        }
        history.addSavedSpace(bytes, files: files)
    }

    /// How much smaller this file's result is, if that's what the action is for.
    private func spaceSaved(by item: ImageItem) -> Int64 {
        guard savesSpace, case .done(_, let inBytes, let outBytes, _) = item.status else { return 0 }
        return max(0, inBytes - outBytes)
    }

    private var savesSpace: Bool {
        switch activeKind {
        case .image: return action?.savesSpace == true
        case .video: return videoAction?.savesSpace(convertingTo: videoConvert.format) == true
        case .pdf: return pdfAction?.savesSpace == true
        }
    }

    private var pdfProcessorSettings: PDFProcessorSettings {
        var settings = PDFProcessorSettings()
        settings.optimize = pdfOptimize
        settings.compress = pdfCompress
        settings.toImages = pdfToImages
        return settings
    }

    /// Runs the image action on every image, or only on `updating` to bring waiting results up to date.
    private func runImages(updating: Set<UUID>? = nil) async {
        guard let runner = app.runner, let action, !isRunning else { return }
        let chosen = items.indices.filter { items[$0].kind == .image && updating?.contains(items[$0].id) ?? true }
        let indices = chosen.filter { takesPart(items[$0]) }
        guard !indices.isEmpty || updating != nil else { return }

        let isUpdate = updating != nil
        let runFolder = startRun(updating: isUpdate)
        for index in chosen where !takesPart(items[index]) { leaveOut(items[index]) }

        let processor = ImageProcessor(runner: runner, writableFormats: writableFormats)
        let settings = processorSettings
        let settingsKey = settingsKey
        var reserved = Set<String>()
        beginBatch(total: indices.count, updating: isUpdate)

        for (position, index) in indices.enumerated() {
            let item = items[index]
            let key = resultKey(for: item, settings: settingsKey)
            if cancelRequested {
                cancelFile(item, key: key, updating: isUpdate)
                continue
            }
            advanceBatch(to: item.name, done: position)
            items[index].status = .running(runningTitle(for: action))
            do {
                // The result waits in a temporary folder until the user copies or saves it.
                let folder = try stagingFolder(for: item.id, in: runFolder)
                if let status = takeEarlyResult(of: item, key: key, into: folder) {
                    finish(item, status, in: folder, key: key)
                    continue
                }
                let status = try await processor.process(job: job(for: item),
                                                         action: action,
                                                         settings: settings,
                                                         outputDirectory: folder,
                                                         reserved: &reserved)
                if action == .metadata, case .done(let output, _, _, _) = status {
                    let left = await Task.detached(priority: .userInitiated) { PhotoMetadata.read(output) }.value
                    if let i = self.index(of: item.id) { items[i].metadataLeft = left }
                }
                finish(item, status, in: folder, key: key)
            } catch let skip as ItemSkip {
                finish(item, .skipped(skip.message), key: key)
            } catch {
                finish(item, .failed(error), key: key)
            }
        }
        endBatch(updating: isUpdate)
        tidyStagingAfterRun()
        isRunning = false
        finishPendingClear()
    }

    private func runPDFs(updating: Set<UUID>? = nil) async {
        guard let action = pdfAction, !isRunning else { return }
        let isUpdate = updating != nil

        if action == .organize {
            guard let qpdf = ExternalTool.qpdf else { return }
            await runMerge(qpdf: qpdf, updating: isUpdate)
            return
        }
        let chosen = items.indices.filter { items[$0].kind == .pdf && updating?.contains(items[$0].id) ?? true }
        let indices = chosen.filter { takesPart(items[$0]) }
        guard !indices.isEmpty || isUpdate else { return }

        // Everything else renders or re-compresses with Ghostscript. Only Smart optimize and Compress also use qpdf.
        guard let gs = ExternalTool.gs else { return }
        let qpdf = ExternalTool.qpdf
        if action != .toImages, qpdf == nil { return }

        let runFolder = startRun(updating: isUpdate)
        for index in chosen where !takesPart(items[index]) { leaveOut(items[index]) }

        // PDF to images never calls qpdf, so Ghostscript stands in for it there.
        let processor = PDFProcessor(gs: gs, qpdf: qpdf ?? gs, magick: app.runner)
        let settings = pdfProcessorSettings
        let settingsKey = settingsKey
        var reserved = Set<String>()
        beginBatch(total: indices.count, updating: isUpdate)

        for (position, index) in indices.enumerated() {
            let item = items[index]
            let key = resultKey(for: item, settings: settingsKey)
            if cancelRequested {
                cancelFile(item, key: key, updating: isUpdate)
                continue
            }
            advanceBatch(to: item.name, done: position)

            // PDF to images: only the pages that were picked.
            var job = PDFJob(url: item.url, byteSize: item.byteSize)
            if action == .toImages, let pages = pageSelection.exportPages(for: item.url) { job.pages = pages }

            items[index].status = .running(runningTitle(for: action))
            do {
                let folder = try stagingFolder(for: item.id, in: runFolder)
                let status = try await processor.process(
                    job: job,
                    action: action,
                    settings: settings,
                    outputDirectory: folder,
                    reserved: &reserved)
                finish(item, status, in: folder, key: key)
            } catch let skip as ItemSkip {
                finish(item, .skipped(skip.message), key: key)
            } catch {
                finish(item, .failed(error), key: key)
            }
        }
        endBatch(updating: isUpdate)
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

    private func runMerge(qpdf: URL, updating: Bool) async {
        // A single PDF is fine too: its pages can be reordered, removed or duplicated.
        let indices = items.indices.filter { items[$0].kind == .pdf }
        guard !indices.isEmpty else { return }

        syncPDFSessions()
        let blocks = mergeSession.blocks
        let totalPages = blocks.reduce(0) { $0 + $1.pages.count }
        guard totalPages > 0 else {
            notice = "No pages left. Start over to bring them back."
            return
        }

        let runFolder = startRun(updating: updating)
        let key = settingsKey
        let pdfItems = indices.map { items[$0] }
        let owner = pdfItems[0]
        // During an update the merged PDF's own row shows the progress, and the earlier one stays until it's replaced.
        if !updating { for i in indices { items[i].status = .running("Organizing…") } }
        beginBatch(total: 1, updating: updating)
        advanceBatch(to: owner.name, done: 0)

        let totalIn = pdfItems.reduce(Int64(0)) { $0 + $1.byteSize }
        // The new PDF is named after the first file. "_merged" when pages from several files go in, "_organized" otherwise.
        let sources = Set(blocks.flatMap { $0.pages.map { $0.source } })
        let suffix = sources.count > 1 ? "_merged" : "_organized"

        // One PDF with a password stops the whole merge, so say which one it is and leave the others alone.
        let locked = await Task.detached(priority: .userInitiated) {
            sources.filter { PDFLock.isLocked($0) }
        }.value

        do {
            guard locked.isEmpty else {
                for item in pdfItems {
                    putBack(item)
                    if locked.contains(item.url) { finish(item, .failed(ToolErrorText.lockedPDF), key: nil) }
                }
                runHadTrouble = true
                endBatch(updating: true)
                tidyStagingAfterRun()
                isRunning = false
                finishPendingClear()
                return
            }
            let folder = try stagingFolder(for: owner.id, in: runFolder)
            let baseName = OutputNaming.sanitize(owner.url.deletingPathExtension().lastPathComponent)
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
            finishJoined(owner, .done(output: output, inBytes: totalIn, outBytes: outBytes, note: note),
                         in: folder, key: key,
                         joined: JoinedResult(title: "New PDF", detail: note, sources: sources.count))
        } catch {
            for item in pdfItems { putBack(item) }
            finish(owner, .failed(error), key: key)
        }

        endBatch(updating: updating)
        tidyStagingAfterRun()
        isRunning = false
        finishPendingClear()
    }

    private func runVideos(updating: Set<UUID>? = nil) async {
        guard let videoAction, let ffmpeg = ExternalTool.ffmpeg, !isRunning else { return }
        let isUpdate = updating != nil
        if videoAction == .edit {
            await runVideoEdit(ffmpeg: ffmpeg, updating: isUpdate)
            return
        }
        let chosen = items.indices.filter { items[$0].kind == .video && updating?.contains(items[$0].id) ?? true }
        // A frame that was exported from the screen can be updated while another video is selected.
        let indices = chosen.filter { takesPart(items[$0]) || (isUpdate && videoActionIsSingle && chosen.count == 1) }
        guard !indices.isEmpty || isUpdate else { return }

        let runFolder = startRun(updating: isUpdate)
        for index in chosen where !indices.contains(index) { leaveOut(items[index]) }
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
        settings.frameFormat = frameFormat

        let settingsKey = settingsKey
        var reserved = Set<String>()
        beginBatch(total: indices.count, updating: isUpdate)

        for (position, index) in indices.enumerated() {
            let item = items[index]
            let key = resultKey(for: item, settings: settingsKey)
            if cancelRequested {
                cancelFile(item, key: key, updating: isUpdate)
                continue
            }
            advanceBatch(to: item.name, done: position)

            let id = item.id
            items[index].status = .running("Starting…")
            items[index].progress = 0

            let job = VideoJob(url: item.url, byteSize: item.byteSize, info: item.video,
                               frameTimes: framesToExport(from: item))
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
                exportedFrames[id] = videoAction == .frame ? job.frameTimes : nil
                finish(item, status, in: folder, key: key)
            } catch let skip as ItemSkip {
                finish(item, .skipped(skip.message), key: key)
            } catch is VideoCancelled {
                cancelRequested = true
                cancelFile(item, key: key, updating: isUpdate)
            } catch {
                finish(item, .failed(error), key: key)
            }
        }

        ffmpegRunner = nil
        endBatch(updating: isUpdate)
        tidyStagingAfterRun()
        isRunning = false
        finishPendingClear()
    }

    /// Exports every clip of the Edit as one video. The result belongs to the video the first clip comes from.
    private func runVideoEdit(ffmpeg: URL, updating: Bool) async {
        syncEditSession()
        let clips = editSession.clips
        let indices = items.indices.filter { items[$0].kind == .video }
        guard let first = clips.first, editSession.hasEdits,
              let ownerIndex = indices.first(where: { items[$0].id == first.sourceID }) else { return }

        let runFolder = startRun(updating: updating)
        let key = settingsKey
        let usedSources = Set(clips.map(\.sourceID))
        await loadEncodersIfNeeded()

        let runner = FFmpegRunner(executable: ffmpeg)
        ffmpegRunner = runner
        let processor = VideoProcessor(ffmpeg: ffmpeg, runner: runner, magick: app.runner,
                                       encoders: ffmpegEncoders, writableFormats: writableFormats)
        let owner = items[ownerIndex]
        let ownerID = owner.id
        beginBatch(total: 1, updating: updating)
        advanceBatch(to: owner.name, done: 0)
        // During an update the joined video's own row shows the progress, and the earlier one stays until it's replaced.
        if !updating || owner.joinedResult == nil {
            items[ownerIndex].status = .running("Starting…")
            items[ownerIndex].progress = 0
        }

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
            finishJoined(owner, .done(output: produced.url, inBytes: inBytes, outBytes: fileSize(produced.url),
                                      note: produced.note),
                         in: folder, key: key,
                         joined: usedSources.count > 1
                            ? JoinedResult(title: "New video",
                                           detail: formatDuration(clips.reduce(0) { $0 + $1.length }),
                                           sources: usedSources.count)
                            : nil)
        } catch is VideoCancelled {
            cancelFile(owner, key: key, updating: updating)
        } catch {
            finish(owner, .failed(error), key: key)
        }

        ffmpegRunner = nil
        endBatch(updating: updating)
        tidyStagingAfterRun()
        isRunning = false
        finishPendingClear()
    }

    private func setProgress(_ fraction: Double, for id: UUID) {
        guard let i = index(of: id) else { return }
        if case .running = items[i].status {
            items[i].progress = fraction
            items[i].status = .running("Encoding \(Int((fraction * 100).rounded()))%")
        } else if items[i].joinedResult == nil {
            return          // a late report about a file that's done
        }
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

/// Where one file's saved result went.
struct SavedFiles {
    /// Every file it became, the main one first.
    let files: [URL]
    /// The folder the user chose, or the original's.
    let place: URL
    /// Several pages from one PDF get a folder of their own inside `place`.
    let folder: URL?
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
    let cropBases: [UUID: CropBase]
    let cropRatios: [UUID: CropRatio]
    let editClips: [VideoClip]
    let frameTimes: [UUID: Double]
    let addedFrames: [UUID: [Double]]
    let exportedFrames: [UUID: [Double]]
    let mergeSession: MergeSession
    let pageSelection: PageSelectionSession
    // Results that weren't saved yet, still in their temporary folder.
    let stagedDirs: [UUID: URL]
    let stagingRun: URL?
    let resultKeys: [UUID: String]
    let rotations: [UUID: RotateSettings]
    let resultsWereCopied: Bool
    let historyRecordID: UUID?
    let revertPoint: RevertPoint?
    let joinedRowSelected: Bool
}

/// The settings a run was made with, so Revert can bring them back after a change.
struct RevertPoint {
    /// Every file that was in the list, and what its result was made from.
    let keys: [UUID: String]
    /// The settings of Organize or Edit without their pages or clips, to tell which of the two changed.
    let joinedSettings: String
    let restore: [(Workspace) -> Void]
}

/// What the last run did, for the bar at the bottom.
struct RunSummary: Equatable {
    struct Problem: Identifiable, Equatable {
        enum Kind { case failed, skipped, overTarget }

        let id: UUID
        let name: String
        let message: String
        let kind: Kind
        /// The tool's own words, for Copy details.
        var details: String? = nil
    }

    var done = 0
    var skipped = 0
    var failed = 0
    var inBytes: Int64 = 0
    var outBytes: Int64 = 0
    var problems: [Problem] = []
    /// How many files came out, for actions that make several from one: frames, PDF pages and icons.
    var filesMade = 0
    /// How many details Remove metadata took out.
    var detailsRemoved = 0
    var joinedResult: JoinedResult?
}

/// A file that was made before Save was pressed, to know its exact size.
struct EarlyResult {
    /// What it was made from: the settings, and this file's own crop or turn.
    let key: String
    /// When the original was last changed. If that's different by the time of saving, the file is made again.
    let originalDate: Date?
    let folder: URL
    let status: ItemStatus
}

/// What the bar can say about the size before saving.
enum LiveSize: Equatable {
    /// It would take too much work, or a file can't be made. Then the size shows after saving.
    case unknown
    case calculating
    case exact(RunSummary)
}

// MARK: - The exact size, before saving

/// Crop, Rotate & flip, Beautify screenshot and Create icons have no Run button, so there would be no size to show until
/// the files are saved. That's why their files are made quietly as soon as the user stops adjusting. They aren't results:
/// nothing waits to be saved, and nothing is locked. Save, Copy and Continue use them if nothing changed since.
extension Workspace {
    private enum EarlyLimits {
        /// Longer lists would keep the Mac busy for seconds after every change.
        static let files = 20
        /// A 90-megapixel photo takes 1.7 GB of memory while it's being made.
        static let pixels: CGFloat = 40_000_000
        static let pause = Duration.milliseconds(500)
        /// Pixels don't say everything: a 36-megapixel photo takes under a second as JPG, and 20 seconds as PNG.
        static let time = Duration.seconds(10)
    }

    /// The files the size is made of, or nil when it isn't worked out before saving.
    private var earlyFiles: [ImageItem]? {
        guard canMakeLiveResults, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return nil }
        let files = items.filter { $0.kind == .image && takesPart($0) }
        guard files.count <= EarlyLimits.files,
              files.allSatisfy({ item in
                  guard let size = item.pixelSize else { return false }
                  return size.width * size.height <= EarlyLimits.pixels
              }) else { return nil }
        return files
    }

    /// This file's result as it would be saved now, if there is one already.
    private func currentResult(of item: ImageItem, key: String) -> ItemStatus? {
        if resultKeys[item.id] == key {
            switch item.status {
            case .done, .failed, .skipped: return item.status
            case .idle, .running: break
            }
        }
        guard let early = earlyResults[item.id], early.key == key else { return nil }
        return early.status
    }

    var liveSize: LiveSize {
        guard let files = earlyFiles else { return .unknown }
        let settings = settingsKey
        let results = files.map { currentResult(of: $0, key: resultKey(for: $0, settings: settings)) }
        var summary = RunSummary()
        for case let status? in results {
            guard case .done(_, let inBytes, let outBytes, let note) = status else { return .unknown }
            summary.done += 1
            summary.filesMade += Int(note.prefix { $0.isNumber }) ?? 1
            summary.inBytes += inBytes
            summary.outBytes += outBytes
        }
        guard results.contains(where: { $0 == nil }) else { return .exact(summary) }
        return earlyTookTooLong ? .unknown : .calculating
    }

    /// Anything in the window changed, maybe many times in a row. One look afterwards is enough.
    private func checkEarlyResultsSoon() {
        guard !earlyCheckIsDue else { return }
        earlyCheckIsDue = true
        DispatchQueue.main.async { [weak self] in
            self?.earlyCheckIsDue = false
            self?.checkEarlyResults()
        }
    }

    /// Throws away what no longer matches the window, and starts on what's missing.
    private func checkEarlyResults() {
        // A run takes the files it can use, and what is left is looked at when it ends.
        guard !isRunning else { return }
        let settings = settingsKey
        var plan: [UUID: String] = [:]
        for item in earlyFiles ?? [] {
            let key = resultKey(for: item, settings: settings)
            if let early = earlyResults[item.id], early.key == key, resultKeys[item.id] != key {
                plan[item.id] = key
            } else if currentResult(of: item, key: key) == nil {
                plan[item.id] = key
            }
        }
        for (id, early) in earlyResults where plan[id] != early.key {
            earlyResults[id] = nil
            try? FileManager.default.removeItem(at: early.folder)
        }
        guard plan != earlyPlan else { return }
        stopEarlyWork()
        earlyPlan = plan
        earlyTookTooLong = false
        guard plan.keys.contains(where: { earlyResults[$0] == nil }) else { return }

        let earlier = earlyWork
        earlyWork = Task { [weak self] in
            // One at a time, also when the last one takes a moment to stop.
            await earlier?.value
            try? await Task.sleep(for: EarlyLimits.pause)
            guard !Task.isCancelled else { return }
            let limit = Task { [weak self] in
                try await Task.sleep(for: EarlyLimits.time)
                self?.giveUpOnEarlyResults()
            }
            while !Task.isCancelled, await self?.makeNextEarlyResult() == true {}
            limit.cancel()
        }
    }

    /// The files that are done stay, so saving still goes faster. The next change tries again.
    private func giveUpOnEarlyResults() {
        earlyWork?.cancel()
        earlyTookTooLong = true
        objectWillChange.send()
    }

    private func stopEarlyWork() {
        earlyWork?.cancel()
        earlyPlan = [:]
    }

    /// Returns false when there is nothing left to make.
    private func makeNextEarlyResult() async -> Bool {
        guard !isRunning, var runner = app.runner, let action,
              let item = items.first(where: { earlyPlan[$0.id] != nil && earlyResults[$0.id] == nil }),
              let key = earlyPlan[item.id] else { return false }
        runner.inBackground = true
        let folder = Self.earlyRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let date = Self.changeDate(of: item.url)
        let status: ItemStatus
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var reserved = Set<String>()
            status = try await ImageProcessor(runner: runner, writableFormats: writableFormats)
                .process(job: job(for: item), action: action, settings: processorSettings,
                         outputDirectory: folder, reserved: &reserved)
        } catch {
            // Saving tries again, and says what's wrong.
            status = .failed(error)
        }
        guard !Task.isCancelled, earlyPlan[item.id] == key else {
            try? FileManager.default.removeItem(at: folder)
            return !Task.isCancelled
        }
        earlyResults[item.id] = EarlyResult(key: key, originalDate: date, folder: folder, status: status)
        return true
    }

    /// Moves a file that was made ahead of time to where a run would have put it. Returns nil when there is none, or
    /// when anything changed since.
    private func takeEarlyResult(of item: ImageItem, key: String, into folder: URL) -> ItemStatus? {
        guard let early = earlyResults[item.id], early.key == key,
              case .done(let output, let inBytes, let outBytes, let note) = early.status,
              early.originalDate == Self.changeDate(of: item.url),
              FileManager.default.fileExists(atPath: output.path) else { return nil }
        let moved = folder.appendingPathComponent(output.lastPathComponent, isDirectory: output.hasDirectoryPath)
        do { try FileManager.default.moveItem(at: output, to: moved) } catch { return nil }
        earlyResults[item.id] = nil
        try? FileManager.default.removeItem(at: early.folder)
        return .done(output: moved, inBytes: inBytes, outBytes: outBytes, note: note)
    }

    private static func changeDate(of url: URL) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.modificationDate] as? Date
    }
}

extension Workspace {
    /// The waiting results, or once everything is saved, the saved ones.
    var runSummary: RunSummary? {
        var summary = RunSummary()
        var any = false
        let pending = hasPendingResults
        for item in items where item.kind == activeKind {
            switch item.status {
            case .done(_, let inBytes, let outBytes, let note):
                if pending && !isStaged(item.id) { continue }
                summary.done += 1
                // For new files the note starts with their number: "39 files".
                summary.filesMade += Int(note.prefix { $0.isNumber }) ?? 1
                summary.detailsRemoved += item.metadata?.count ?? 0
                if let joined = item.joinedResult { summary.joinedResult = joined }
                summary.inBytes += inBytes
                summary.outBytes += outBytes
                if item.status.isOverTarget {
                    summary.problems.append(.init(id: item.id, name: item.name,
                                                  message: "\(formatBytes(outBytes)) is as small as it gets, and still over the target.",
                                                  kind: .overTarget))
                }
                any = true
            case .skipped(let message):
                summary.skipped += 1
                summary.problems.append(.init(id: item.id, name: item.name, message: message, kind: .skipped))
                any = true
            case .failed(let message, let details):
                summary.failed += 1
                summary.problems.append(.init(id: item.id, name: item.name, message: message, kind: .failed,
                                              details: details))
                any = true
            case .idle where item.needsPassword:
                // Left out of the run, which is worth a mention next to the result.
                summary.problems.append(.init(id: item.id, name: item.name, message: ToolErrorText.lockedPDF, kind: .skipped))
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
            switch action {
            case .compress? where compress.targetBytes <= 0: return InputProblem.noTarget
            case .convert?: return convert.problem(writableFormats: writableFormats)
            case .resize?:
                if resize.mode == .percent { return resize.percent.rounded() == 100 ? "At 100% nothing changes." : nil }
                return resize.width < 1 && resize.height < 1 ? InputProblem.noSize : nil
            case .rotate? where runCount == 0:
                return imageCount == 1 ? "Rotate or flip the image first." : "Rotate or flip an image first."
            case .metadata? where runCount == 0:
                return imageCount == 1 ? "This image has no metadata." : "These images have no metadata."
            case .icons? where icons.platforms.isEmpty: return "Choose at least one platform."
            default: break
            }
        case .video:
            if runCount == 0 && videoAction != .edit { return "Select a video in the list." }
            switch videoAction {
            case .edit?:
                if editSession.clips.isEmpty { return "No clips left. Start over to bring them back." }
                if !editSession.hasEdits { return "Trim the video, split it, or add more videos to join." }
            case .compress? where videoCompress.targetBytes <= 0: return InputProblem.noTarget
            case .downscale? where videoDownscale.useCustom && videoDownscale.customHeight < 16:
                return "Enter a height of 16 px or more."
            case .convert? where videoConvert.format.group == .audio:
                let videos = items.filter { $0.kind == .video }
                if videos.allSatisfy({ $0.video?.hasAudio == false }) {
                    return videos.count == 1 ? "This video has no sound to extract." : "These videos have no sound to extract."
                }
            case .frame?: return frameFormat.problem(writableFormats: writableFormats)
            default: break
            }
        case .pdf:
            let locked = items.filter { $0.kind == .pdf && $0.needsPassword }.count
            if locked > 0, locked == pdfCount {
                return locked == 1 ? "This PDF needs a password." : "These PDFs need a password."
            }
            switch pdfAction {
            case .compress? where pdfCompress.targetBytes <= 0: return InputProblem.noTarget
            case .toImages?:
                if pageSelection.totalSelected == 0 { return "Pick at least one page." }
                return pdfToImages.format.problem(writableFormats: writableFormats)
            case .organize?:
                if locked > 0 {
                    return locked == 1 ? "1 PDF needs a password. Remove it first."
                                       : "\(locked) PDFs need a password. Remove them first."
                }
                if mergeSession.totalPages == 0 {
                    return mergeSession.blocks.allSatisfy { $0.pageCount == 0 }
                        ? "Can't read this PDF. It may be damaged." : "No pages left. Start over to bring them back."
                }
                if pdfOrganize.pageSize == .original, mergeSession.blocks.count == 1, mergeSession.blocks[0].isWhole {
                    return "Move, copy or remove a page, or add more PDFs."
                }
            default: break
            }
        }
        return nil
    }

    func selectNext() { moveSelection(by: 1) }
    func selectPrevious() { moveSelection(by: -1) }

    private func moveSelection(by step: Int) {
        guard !items.isEmpty else { return }
        let rows = (joinedOwner == nil ? [] : [Self.joinedRowID]) + items.map(\.id)
        let current = rows.firstIndex { $0 == selectedRow } ?? (step > 0 ? -1 : rows.count)
        selectRow(rows[min(max(current + step, 0), rows.count - 1)])
    }

    /// Quick Look the selected file: its result if there is one, otherwise the original. Again to close.
    func toggleQuickLook() {
        if quickLookURL != nil {
            quickLookURL = nil
            return
        }
        guard let item = selectedItem else { return }
        // A merged PDF has a row of its own, so the row of the file it's kept with shows that file.
        let result = joinedResultOnShow ?? (item.joinedResult == nil ? resultURL(of: item) : nil)
        if let output = result, !item.resultIsFolder, FileManager.default.fileExists(atPath: output.path) {
            quickLookURL = output
        } else {
            quickLookURL = item.url
        }
    }

    func requestAddFiles() {
        guard !isRunning else { return }
        showFileImporter = true
    }

    /// Removes the selected file, or the merged result, from the list (⌫ in the list).
    func removeSelected() {
        if joinedResultOnShow != nil { return removeJoinedResult() }
        guard let id = selectedID else { return }
        remove(id)
    }
}
