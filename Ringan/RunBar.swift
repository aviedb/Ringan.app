import SwiftUI
import AppKit

// MARK: - Bottom bar: run, watch the progress, then copy or save

/// Three states: ready to run, running (with overall progress and Cancel), and results waiting to be
/// copied or saved. Uses one row when there is room, and two rows in a narrow window.
struct RunBar: View {
    @EnvironmentObject private var workspace: Workspace
    @EnvironmentObject private var backgroundModel: BackgroundModelStore

    var body: some View {
        Group {
            if workspace.isRunning {
                runningBar
            } else if workspace.hasPendingResults {
                resultsBar
            } else {
                readyBar
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .animation(.smooth(duration: 0.2), value: workspace.isRunning)
        .animation(.smooth(duration: 0.2), value: workspace.hasPendingResults)
    }

    // MARK: Ready

    private var blockedReason: String? {
        if workspace.activeKind == .image, workspace.action == .removeBackground,
           !backgroundModel.isInstalled || backgroundModel.isBusy {
            return backgroundModel.isBusy ? "Wait for the model to finish installing." : "Download the model first."
        }
        return workspace.runBlockedReason
    }

    private var canRun: Bool {
        workspace.hasAction && workspace.runCount > 0 && !workspace.isRunning && workspace.toolsReady
            && workspace.hasWorkToDo && blockedReason == nil
    }

    private var readyBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                SaveDestinationMenu()
                if workspace.hasResults { SavedSummary() }
                Spacer(minLength: 8)
                reasonText
                runButton
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SaveDestinationMenu()
                    if workspace.hasResults { SavedSummary() }
                }
                HStack(spacing: 8) {
                    reasonText
                    Spacer(minLength: 4)
                    runButton
                }
            }
        }
    }

    @ViewBuilder
    private var reasonText: some View {
        if let reason = blockedReason {
            Label(reason, systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private var runButton: some View {
        Button {
            Task { await workspace.run() }
        } label: {
            Text(workspace.runLabel)
                .frame(minWidth: 120)
        }
        .primaryButtonStyle()
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
        .disabled(!canRun)
        .help("Run (↩ or ⌘↩)")
    }

    // MARK: Running

    private var runningBar: some View {
        HStack(spacing: 14) {
            if let batch = workspace.batch {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(batch.total == 1 ? "\(progressVerb(batch))…"
                                              : "\(progressVerb(batch)) \(min(batch.done + 1, batch.total)) of \(batch.total)")
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()
                        Text(batch.currentName)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    ProgressView(value: batch.fraction)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 420)
                }
            } else {
                ProgressView().controlSize(.small)
                Text("Working…").font(.callout)
            }
            Spacer(minLength: 8)
            Button("Cancel") { workspace.cancel() }
                .controlSize(.large)
                .keyboardShortcut(".", modifiers: .command)
                .help("Stop after the current file (⌘.)")
        }
    }

    private func progressVerb(_ batch: BatchProgress) -> String {
        let verb = batch.verb
        switch verb.lowercased() {
        case "optimize": return "Optimizing"
        case "compress": return "Compressing"
        case "convert": return "Converting"
        case "crop": return "Cropping"
        case "resize": return "Resizing"
        case "clean": return "Cleaning"
        case "beautify": return "Beautifying"
        case "downscale": return "Downscaling"
        case "trim": return "Trimming"
        case "export": return "Exporting"
        case "create": return "Creating"
        case "create icons from": return "Creating icons"
        case "update": return "Updating"
        default: return "Working"
        }
    }

    // MARK: Results

    private var resultsBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ResultSummaryView()
                Spacer(minLength: 8)
                SaveDestinationMenu()
                resultButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ResultSummaryView()
                    Spacer(minLength: 4)
                    SaveDestinationMenu()
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 4)
                    resultButtons
                }
            }
        }
    }

    private var resultButtons: some View {
        HStack(spacing: 8) {
            Button("Discard") { workspace.discardResults() }
                .controlSize(.large)
                .help("Throw the results away and go back, for example to change a setting")
            if workspace.canContinueWithResults {
                Button {
                    workspace.continueWithPendingResults()
                } label: {
                    Label("Continue", systemImage: "arrow.uturn.forward")
                }
                .controlSize(.large)
                .help("Replace the files with their results, so you can run another action on them (⇧⌘K)")
            }
            Button {
                workspace.copyResultsToClipboard()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .controlSize(.large)
            .help("Copy the results, to paste them into another app (⇧⌘C)")
            Button {
                workspace.saveResults()
            } label: {
                Text("Save").frame(minWidth: 70)
            }
            .primaryButtonStyle()
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .help(workspace.outputFolder == nil ? "Save next to the original files (⌘S)" : "Save to the chosen folder (⌘S)")
        }
    }
}

// MARK: - Results summary

/// "12 ready · saves 18.4 MB (62%)", plus a button listing anything skipped or failed.
struct ResultSummaryView: View {
    @EnvironmentObject private var workspace: Workspace
    @State private var showProblems = false

    var body: some View {
        if let summary = workspace.runSummary {
            HStack(spacing: 10) {
                Image(systemName: summary.done > 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(summary.done > 0 ? Color.green : Color.orange)
                    .font(.system(size: 16))
                VStack(alignment: .leading, spacing: 1) {
                    Text(headline(summary))
                        .font(.callout.weight(.semibold))
                    if let detail = detail(summary) {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                if !summary.problems.isEmpty {
                    Button {
                        showProblems.toggle()
                    } label: {
                        Pill(text: problemText(summary),
                             symbol: summary.failed > 0 ? "xmark" : "minus",
                             tint: summary.failed > 0 ? .red : .orange)
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .help("Show what was skipped or failed")
                    .popover(isPresented: $showProblems, arrowEdge: .top) {
                        ProblemList(problems: summary.problems)
                    }
                }
            }
            .lineLimit(1)
        }
    }

    private func headline(_ summary: RunSummary) -> String {
        if summary.done == 0 { return "Nothing to save" }
        return summary.done == 1 ? "1 result ready" : "\(summary.done) results ready"
    }

    private func detail(_ summary: RunSummary) -> String? {
        guard summary.done > 0 else { return nil }
        if summary.inBytes == 0 {
            // Icons are new files, so there is no saving to show.
            guard summary.notes.count == 1, let note = summary.notes.first, !note.isEmpty else { return nil }
            return "\(note)\(summary.done > 1 ? " each" : ""), \(formatBytes(summary.outBytes))"
        }
        if summary.savedBytes > 0 {
            return "Saves \(formatBytes(summary.savedBytes)) (\(Int((summary.savedFraction * 100).rounded()))% smaller)"
        }
        return "\(formatBytes(summary.inBytes)) → \(formatBytes(summary.outBytes))"
    }

    private func problemText(_ summary: RunSummary) -> String {
        var parts: [String] = []
        if summary.failed > 0 { parts.append("\(summary.failed) failed") }
        if summary.skipped > 0 { parts.append("\(summary.skipped) skipped") }
        return parts.joined(separator: ", ")
    }
}

/// After saving: a reminder of what happened, with a way to find the files or keep editing them.
private struct SavedSummary: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        HStack(spacing: 8) {
            Label("Saved", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout.weight(.medium))
            Button("Show in Finder") { workspace.revealResults() }
            if workspace.canContinueWithResults {
                Button("Keep editing results") { workspace.continueWithResults() }
                    .help("Replace the list with the saved results, so you can run another action on them")
            }
        }
        .controlSize(.small)
    }
}

/// Every file that was skipped or failed, with its reason, and a button that copies them all.
private struct ProblemList: View {
    let problems: [RunSummary.Problem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(problems) { problem in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: problem.failed ? "xmark.octagon.fill" : "minus.circle.fill")
                                .foregroundStyle(problem.failed ? Color.red : Color.orange)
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
                let text = problems.map { "\($0.name): \($0.message)" }.joined(separator: "\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label("Copy details", systemImage: "doc.on.doc")
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 360)
    }
}

// MARK: - Where results are saved

/// "Save next to originals ▾": next to the originals, a recent folder, or a new one.
struct SaveDestinationMenu: View {
    @EnvironmentObject private var workspace: Workspace

    private var title: String {
        if let folder = workspace.outputFolder {
            return "Save to \(FileManager.default.displayName(atPath: folder.path))"
        }
        return workspace.hasTemporaryOriginals ? "Save next to originals (pasted: Downloads)" : "Save next to originals"
    }

    var body: some View {
        Menu {
            Button {
                workspace.useOutputFolder(nil)
            } label: {
                if workspace.outputFolder == nil {
                    Label("Next to the originals", systemImage: "checkmark")
                } else {
                    Text("Next to the originals")
                }
            }
            if !workspace.recentOutputFolders.isEmpty {
                Section("Recent folders") {
                    ForEach(workspace.recentOutputFolders, id: \.self) { folder in
                        Button {
                            workspace.useOutputFolder(folder)
                        } label: {
                            if folder.standardizedFileURL == workspace.outputFolder?.standardizedFileURL {
                                Label(FileManager.default.displayName(atPath: folder.path), systemImage: "checkmark")
                            } else {
                                Text(FileManager.default.displayName(atPath: folder.path))
                            }
                        }
                        .help(folder.path)
                    }
                }
            }
            Divider()
            Button("Choose Folder…") { workspace.chooseOutputFolder() }
            if !workspace.recentOutputFolders.isEmpty {
                Button("Clear Recent Folders") { workspace.clearRecentOutputFolders() }
            }
        } label: {
            Label(title, systemImage: "folder")
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(workspace.isRunning)
        .help(workspace.outputFolder?.path ?? "Where Save puts the results")
    }
}
