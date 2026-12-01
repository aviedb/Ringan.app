import Foundation
import Combine

/// The PDF counterpart of `WatchManager` and `VideoWatchManager`. PDFs have their own folder list and queue.
@MainActor
final class PDFWatchManager: ObservableObject {
    @Published private(set) var activity: [ActivityEntry] = []
    @Published private(set) var totalSavedBytes: Int64 = 0
    @Published private(set) var activeFolderCount = 0
    @Published private(set) var isProcessing = false
    /// Mirrors the "Pause folder watching" switch (set by `AppContext`).
    @Published var isPaused = false {
        didSet { sync(rules: store.rules) }
    }

    private let store: PDFRuleStore
    private var watchers: [UUID: FolderWatcher] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var queue: [(rule: PDFWatchRule, url: URL)] = []
    private var isDraining = false

    init(store: PDFRuleStore) {
        self.store = store

        store.$rules
            .sink { [weak self] rules in
                guard let self else { return }
                Task { @MainActor in self.sync(rules: rules) }
            }
            .store(in: &cancellables)
    }

    // MARK: Syncing watchers with the saved rules

    private func sync(rules: [PDFWatchRule]) {
        var wanted: [UUID: PDFWatchRule] = [:]
        if !isPaused {
            for rule in rules where rule.enabled { wanted[rule.id] = rule }
        }

        for (id, watcher) in Array(watchers) {
            if let rule = wanted[id], rule.path == watcher.path { continue }
            watcher.stop()
            watchers[id] = nil
        }

        for (id, rule) in wanted where watchers[id] == nil {
            let watcher = FolderWatcher(path: rule.path,
                                        extensions: ["pdf"],
                                        stableSeconds: 1.0) { [weak self] url in
                self?.fileReady(ruleID: id, url: url)
            }
            watchers[id] = watcher
            watcher.start()
        }
        activeFolderCount = watchers.count
    }

    private func fileReady(ruleID: UUID, url: URL) {
        guard let rule = store.rules.first(where: { $0.id == ruleID }) else { return }
        enqueue(rule, url)
    }

    /// "Process existing PDFs now" in Settings.
    func processExisting(in rule: PDFWatchRule) {
        for url in FolderWatcher.existingFiles(in: rule.folderURL, extensions: ["pdf"]) {
            enqueue(rule, url)
        }
    }

    // MARK: Queue

    private func enqueue(_ rule: PDFWatchRule, _ url: URL) {
        queue.append((rule, url))
        if !isDraining {
            Task { await drain() }
        }
    }

    private func drain() async {
        isDraining = true
        defer { isDraining = false }
        while !queue.isEmpty {
            let next = queue.removeFirst()
            await handle(rule: next.rule, url: next.url)
        }
    }

    // MARK: Processing one PDF

    private func handle(rule: PDFWatchRule, url: URL) async {
        let name = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path), !ProcessedMarker.isMarked(url) else { return }

        guard let gs = ExternalTool.gs, let qpdf = ExternalTool.qpdf else {
            let card = FloatingPreview.shared.begin(url: nil, name: name, title: rule.task.workingTitle)
            let message = "Ghostscript and qpdf are needed for PDFs. Run \"brew install ghostscript qpdf\" in Terminal."
            log(name, message, success: false)
            FloatingPreview.shared.finish(card, .failed(message))
            return
        }

        let card = FloatingPreview.shared.begin(url: url, name: name, title: rule.task.workingTitle)

        isProcessing = true
        defer { isProcessing = false }

        var settings = PDFProcessorSettings()
        settings.optimize = rule.optimize
        settings.compress = rule.compress

        let processor = PDFProcessor(gs: gs, qpdf: qpdf)
        let job = PDFJob(url: url, byteSize: fileSize(url))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Ringan-pdfwatch", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            var reserved = Set<String>()
            let status = try await processor.process(
                job: job,
                action: rule.task.action,
                settings: settings,
                outputDirectory: tempDir,
                reserved: &reserved)
            guard case .done(let output, let inBytes, let outBytes, let note) = status else {
                FloatingPreview.shared.finish(card, .unchanged("Nothing to do"))
                return
            }

            let onlyIfSmaller = rule.onlyIfSmaller && outBytes >= inBytes
            if onlyIfSmaller {
                log(name, "Already as small as it can get.", success: true)
                FloatingPreview.shared.finish(card, .unchanged("Already as small as it gets"))
                return
            }

            let finalURL = try InPlaceFinalizer.finalize(original: url,
                                                          processed: output,
                                                          handling: rule.originalHandling)
            watchers[rule.id]?.noteWritten(finalURL)

            let saved = inBytes - outBytes
            if saved > 0 { totalSavedBytes += saved }

            var message = "\(formatBytes(inBytes)) → \(formatBytes(outBytes))"
            if !note.isEmpty { message += " (\(note))" }
            log(name, message, success: true)
            FloatingPreview.shared.finish(card, .saved(inBytes: inBytes, outBytes: outBytes,
                                                       detail: note, reveal: finalURL))
        } catch let skip as ItemSkip {
            log(name, skip.message, success: true)
            FloatingPreview.shared.finish(card, .unchanged(skip.message))
        } catch {
            log(name, error.localizedDescription, success: false)
            FloatingPreview.shared.finish(card, .failed(error.localizedDescription))
        }
    }

    private func log(_ name: String, _ message: String, success: Bool) {
        activity.insert(ActivityEntry(name: name, message: message, success: success), at: 0)
        if activity.count > 50 { activity.removeLast(activity.count - 50) }
    }
}
