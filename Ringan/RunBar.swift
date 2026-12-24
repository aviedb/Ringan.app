import SwiftUI
import AppKit

// MARK: - Bottom bar: run, watch the progress, then copy or save

/// Fills `ResultsBar` with what the window holds right now.
struct RunBar: View {
    @EnvironmentObject private var workspace: Workspace
    @EnvironmentObject private var backgroundModel: BackgroundModelStore

    var body: some View {
        let state = state
        ResultsBar(state: state,
                   destination: destination(for: state),
                   places: places,
                   problem: workspace.isRunning ? nil : problem,
                   canUseResults: workspace.canContinueWithResults,
                   actions: .init(run: { Task { await workspace.run() } },
                                  cancel: { workspace.cancel() },
                                  update: { workspace.confirmResults() },
                                  revert: { workspace.revertSettings() },
                                  discard: { workspace.discardResults() },
                                  copy: { workspace.copyResultsToClipboard() },
                                  save: { workspace.confirmResults() },
                                  choose: { workspace.useOutputFolder($0) },
                                  chooseFolder: { workspace.chooseOutputFolder() },
                                  clearRecentFolders: { workspace.clearRecentOutputFolders() },
                                  showInFinder: { workspace.revealResults() },
                                  useResults: { workspace.useResults() }))
    }

    private var state: ResultsBarState {
        if workspace.isRunning { return running }
        if workspace.showsResultLive { return workspace.savedResultsAreCurrent ? .saved(outcome) : live }
        if workspace.hasPendingResults {
            if workspace.needsUpdateBeforeSaving || workspace.updateIsBlocked { return outdated }
            if workspace.resultsNeedUpdate { return .appliedOnSave }
            return .unsaved(outcome, source: source)
        }
        if workspace.savedResultsAreCurrent { return .saved(outcome) }
        return ready
    }

    // MARK: Ready

    private var ready: ResultsBarState {
        let canRun = workspace.hasAction && workspace.runCount > 0 && workspace.toolsReady && workspace.hasWorkToDo
            && blockedReason == nil
        return .ready(scope: blockedReason ?? (nothingToSave ? "Nothing to save" : scope),
                      run: workspace.runLabel, canRun: canRun)
    }

    /// Actions that show their result on the picture have no Run button: Save, Copy and Continue make the files.
    private var live: ResultsBarState {
        let saved = workspace.alreadySavedCount
        let applies = saved == 0 ? scope : "\(scope), \(saved == workspace.runCount ? "" : "\(saved) ")already saved"
        guard blockedReason == nil, !nothingToSave else {
            return .live(scope: blockedReason ?? "Nothing to save", canSave: workspace.canSaveResults)
        }
        let size: ResultsBarState.Size
        switch workspace.liveSize {
        case .unknown: size = .none
        case .calculating: size = .calculating
        case .exact(let summary): size = .exact(outcome(of: summary))
        }
        return .live(scope: applies, size: size, canSave: workspace.canSaveResults)
    }

    private var blockedReason: String? {
        if workspace.activeKind == .image, workspace.action == .removeBackground,
           !backgroundModel.isInstalled || backgroundModel.isBusy {
            return backgroundModel.isBusy ? "Wait for the model to finish installing." : "Download the model first."
        }
        return workspace.runBlockedReason
    }

    /// The last run made nothing: every file was skipped or failed.
    private var nothingToSave: Bool {
        guard let summary = workspace.runSummary else { return false }
        return summary.done == 0 && workspace.lastRunIsCurrent
    }

    /// Which files the action applies to.
    private var scope: String {
        switch workspace.activeKind {
        case .image: return appliesTo(workspace.runCount, of: workspace.imageCount)
        case .video:
            if workspace.videoAction == .frame { return frameScope }
            guard workspace.videoAction == .edit else { return appliesTo(workspace.videoCount, of: workspace.videoCount) }
            let used = Set(workspace.editSession.clips.map(\.sourceID)).count
            return used > 1 ? "Makes one video from \(used) videos" : appliesTo(used, of: workspace.videoCount)
        case .pdf:
            switch workspace.pdfAction {
            case .organize?:
                let used = Set(workspace.mergeSession.blocks.flatMap { $0.pages.map(\.source) }).count
                return used > 1 ? "Makes one PDF from \(used) files" : "Makes a new PDF from this file"
            case .toImages?:
                let pages = workspace.pageSelection.totalSelected
                let used = workspace.pageSelection.files.filter { !$0.selected.isEmpty }.count
                return "Makes \(count(pages, "image", "images")) from \(workspace.pdfCount == 1 ? "this PDF" : count(used, "PDF", "PDFs"))"
            default: return appliesTo(workspace.runCount, of: workspace.pdfCount)
            }
        }
    }

    private var frameScope: String {
        guard workspace.hasAddedFrames else { return "Exports the frame on screen" }
        let frames = count(workspace.frameCount, "frame", "frames")
        guard workspace.runCount == 1 else { return "Exports \(frames) from \(workspace.runCount) videos" }
        let video = workspace.items.first { workspace.addedFrames[$0.id]?.isEmpty == false }
        return "Exports \(frames) from \(workspace.videoCount == 1 ? "this video" : video?.name ?? "1 video")"
    }

    private func appliesTo(_ used: Int, of total: Int) -> String {
        if total == 1 { return "Applies to this \(workspace.runNounSingular)" }
        return "Applies to \(used == total ? "all" : "\(used) of") \(total) \(workspace.runNounPlural)"
    }

    // MARK: Running

    private var running: ResultsBarState {
        guard let batch = workspace.batch else { return .running(title: "Starting…", file: "", fraction: 0) }
        let verb = progressVerb(batch)
        let title = batch.total == 1 ? "\(verb)…" : "\(verb) \(min(batch.done + 1, batch.total)) of \(batch.total)"
        return .running(title: title, file: batch.currentName, fraction: batch.fraction)
    }

    private func progressVerb(_ batch: BatchProgress) -> String {
        switch batch.verb.lowercased() {
        case "optimize": return "Optimizing"
        case "compress": return "Compressing"
        case "convert": return "Converting"
        case "crop": return "Cropping"
        case "resize": return "Resizing"
        case "apply to": return "Rotating"
        case "remove metadata from": return "Removing metadata"
        case "remove background from": return "Removing background"
        case "beautify": return "Beautifying"
        case "downscale": return "Downscaling"
        case "export", "export frames from": return "Exporting"
        case "create": return "Creating"
        case "create icons from": return "Creating icons"
        case "update": return "Updating"
        default: return "Working"
        }
    }

    // MARK: Results

    /// PDF pages, frames and icons are new files, so their size isn't compared with the original's.
    private var makesNewFiles: Bool {
        switch workspace.activeKind {
        case .image: return workspace.action == .icons
        case .video: return workspace.videoAction == .frame
        case .pdf: return workspace.pdfAction == .toImages
        }
    }

    private var outcome: RunOutcome { outcome(of: workspace.runSummary ?? RunSummary()) }

    private func outcome(of summary: RunSummary) -> RunOutcome {
        if let joined = summary.joinedResult {
            return .created("\(joined.title), \(joined.detail)", bytes: summary.outBytes)
        }
        if workspace.activeKind == .image, workspace.action == .metadata {
            // The size barely changes. What's gone is what counts.
            return .created(summary.detailsRemoved > 0 ? "\(count(summary.detailsRemoved, "detail", "details")) removed" : "Metadata removed")
        }
        guard makesNewFiles else { return .resized(from: summary.inBytes, to: summary.outBytes) }
        let made: String
        switch workspace.activeKind {
        case .image: made = count(summary.filesMade, "file", "files")
        case .video: made = count(summary.filesMade, "frame", "frames")
        case .pdf: made = count(summary.filesMade, "image", "images")
        }
        return .created(made, bytes: summary.outBytes)
    }

    /// "3 images", or "From 3 files" when the results are something new.
    private var source: String {
        let summary = workspace.runSummary ?? RunSummary()
        if let joined = summary.joinedResult { return "From \(count(joined.sources, "file", "files"))" }
        let files = count(summary.done, workspace.runNounSingular, workspace.runNounPlural)
        return makesNewFiles ? "From \(files)" : files
    }

    private var outdated: ResultsBarState {
        let joined = workspace.runSummary?.joinedResult != nil
        let single = workspace.pendingCount == 1
        var title = "Settings changed"
        var detail = single ? "The result still uses the old settings" : "The results still use the old settings"
        var update = updateLabel
        switch workspace.resultChange {
        case .addedFiles(let added):
            title = added == 1 ? "1 new file isn't included yet" : "\(added) new files aren't included yet"
            detail = added == 1 ? "Update to include it" : "Update to include them"
            if !joined { update = "Update" }
        case .removedFiles:
            title = "Files changed"
            detail = "The result still has the files you removed"
        case .pages:
            title = "Pages changed"
            detail = "The new PDF still has the old pages"
        case .clips:
            title = "Clips changed"
            detail = "The new video still has the old clips"
        case .frames:
            title = workspace.frameCount == 1 ? "Frame changed" : "Frames changed"
            detail = (workspace.runSummary?.filesMade ?? 1) == 1 ? "The result still has the old frame" : "The results still have the old frames"
        case .settings: break
        }
        return .outdated(title, detail: workspace.updateBlockedReason ?? detail, update: update,
                         canUpdate: !workspace.updateIsBlocked, canRevert: workspace.canRevert)
    }

    private var updateLabel: String {
        switch workspace.activeKind {
        case .video where workspace.videoAction == .edit: return "Update Video"
        case .video where workspace.videoAction == .frame: return workspace.frameCount == 1 ? "Update Frame" : "Update Frames"
        case .pdf where workspace.pdfAction == .organize: return "Update PDF"
        case .pdf where workspace.pdfAction == .toImages: return "Update Images"
        default: return "Update \(workspace.filesOnButton(workspace.updateCount))"
        }
    }

    // MARK: Problems

    /// "1 couldn't be read", "2 already optimized" or, for a mix of reasons, "3 failed".
    private var problem: ResultsBar.Problem? {
        guard let files = workspace.runSummary?.problems, !files.isEmpty else { return nil }
        let failed = files.filter { $0.kind == .failed }
        let locked = files.filter { $0.kind == .skipped && $0.message == ToolErrorText.lockedPDF }.count
        let skipped = files.filter { $0.kind == .skipped && $0.message != ToolErrorText.lockedPDF }
        let overTarget = files.filter { $0.kind == .overTarget }.count
        var failure: String?
        if !failed.isEmpty {
            if failed.allSatisfy({ $0.message == ToolErrorText.lockedPDF }) {
                failure = failed.count == 1 ? "1 needs a password" : "\(failed.count) need a password"
            } else {
                let unreadable = failed.allSatisfy { $0.message.hasPrefix("Can't read") }
                failure = "\(failed.count) \(unreadable ? "couldn't be read" : "failed")"
            }
        }
        var parts: [String] = []
        if !skipped.isEmpty {
            // "Already optimized", "Already under the target": nothing is wrong with these.
            let isSmall = skipped.allSatisfy { $0.message.hasPrefix("Already") || $0.message.hasPrefix("WebP is already") }
            let isCancelled = skipped.allSatisfy { $0.message == "Cancelled" }
            parts.append("\(skipped.count) \(isSmall ? alreadySmall : isCancelled ? "cancelled" : "skipped")")
        }
        if overTarget > 0 { parts.append("\(overTarget) still over the target") }
        if locked > 0 { parts.append(locked == 1 ? "1 needs a password" : "\(locked) need a password") }
        let note = parts.isEmpty ? nil : parts.joined(separator: ", ")
        if let failure { return .init(text: failure, note: note, files: files) }
        return .init(text: note ?? "", isFailure: false, files: files)
    }

    private var alreadySmall: String {
        let optimizes = workspace.action == .optimize || workspace.videoAction == .optimize || workspace.pdfAction == .optimize
        return optimizes ? "already optimized" : "already small enough"
    }

    // MARK: Where Save puts them

    private func destination(for state: ResultsBarState) -> SaveDestination {
        if case .saved = state {
            let folders = workspace.savedElsewhere
            guard let folder = folders.first else { return .nextToOriginals }
            return .folder(folders.count == 1 ? folderName(folder) : "\(folders.count) folders")
        }
        guard let folder = workspace.outputFolder ?? workspace.folderForPastedFiles else { return .nextToOriginals }
        return .folder(folderName(folder))
    }

    private var places: [ResultsBar.Place] {
        let current = workspace.outputFolder?.standardizedFileURL
        let standard = workspace.folderForPastedFiles.map(folderName) ?? "Next to Originals"
        let recents = workspace.recentOutputFolders
        return [.init(name: standard, isCurrent: current == nil)] + recents.map { folder in
            let name = folderName(folder)
            // Two folders with the same name are told apart by the folder they're in.
            let isUnique = recents.filter { folderName($0) == name }.count == 1
            return .init(url: folder,
                         name: isUnique ? name : "\(name) (in \(folderName(folder.deletingLastPathComponent())))",
                         isCurrent: folder.standardizedFileURL == current)
        }
    }

    private func folderName(_ folder: URL) -> String { FileManager.default.displayName(atPath: folder.path) }

    private func count(_ number: Int, _ singular: String, _ plural: String) -> String {
        "\(number) \(number == 1 ? singular : plural)"
    }
}

// MARK: - Problems

/// Every file that was skipped or failed or is still too large, with the reason, and a button that copies them all.
struct ProblemList: View {
    let problems: [RunSummary.Problem]

    private func icon(_ kind: RunSummary.Problem.Kind) -> some View {
        switch kind {
        case .failed: return Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.red)
        case .skipped: return Image(systemName: "minus.circle.fill").foregroundStyle(Color.secondary)
        case .overTarget: return Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(problems) { problem in
                        HStack(alignment: .top, spacing: 8) {
                            icon(problem.kind)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(problem.name).font(.callout.weight(.medium))
                                Text(problem.message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 260)
            Divider()
            Button {
                // The tool's own words go along here, for whoever helps to solve it.
                let text = problems.map { problem in
                    "\(problem.name): \(problem.message)" + (problem.details.map { "\n\($0)" } ?? "")
                }.joined(separator: "\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label("Copy Details", systemImage: "doc.on.doc")
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 360)
    }
}
