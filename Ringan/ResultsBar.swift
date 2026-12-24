import SwiftUI

// MARK: - The bottom bar's looks (RunBar fills it with what the window holds)

/// What a run did, in numbers: "48 MB → 6 MB (87% smaller)", or "New PDF, 9 pages, 10.4 MB" for a file that
/// didn't exist before, where comparing sizes means nothing.
enum RunOutcome: Equatable {
    case resized(from: Int64, to: Int64)
    /// Without a size when that would only confuse: "14 details removed, 8 MB" sounds like 8 MB were removed.
    case created(String, bytes: Int64? = nil)

    var text: String {
        switch self {
        case .resized(let from, let to): return "\(formatBytes(from)) → \(formatBytes(to)) (\(change(from, to)))"
        case .created(let what, let bytes): return bytes.map { "\(what), \(formatBytes($0))" } ?? what
        }
    }

    /// VoiceOver would read the arrow as "right arrow".
    var spokenText: String {
        switch self {
        case .resized(let from, let to): return "\(formatBytes(from)) to \(formatBytes(to)), \(change(from, to))"
        case .created: return text
        }
    }

    private func change(_ from: Int64, _ to: Int64) -> String {
        guard from > 0 else { return "new" }
        let percent = percentChange(from: from, to: to)
        if percent == 0 { return "same size" }
        return "\(percent)% \(to < from ? "smaller" : "larger")"
    }
}

/// Where Save puts the results. The Save button's title always names it.
enum SaveDestination: Equatable {
    case nextToOriginals
    case folder(String)

    var saveTitle: String {
        switch self {
        case .nextToOriginals: return "Save Next to Originals"
        case .folder(let name): return "Save to \(shortened(name))"
        }
    }

    var savedTitle: String {
        switch self {
        case .nextToOriginals: return "Saved next to originals"
        case .folder(let name): return "Saved to \(shortened(name))"
        }
    }

    /// Cut in the middle, so a long folder name can't push the numbers out of the bar.
    private func shortened(_ name: String) -> String {
        name.count <= 24 ? name : "\(name.prefix(11))…\(name.suffix(11))"
    }
}

/// Everything the bar can say. Each state has one main button at most.
enum ResultsBarState: Equatable {
    /// Before a run. `scope` says which files it applies to, or why it can't run yet.
    case ready(scope: String, run: String, canRun: Bool = true)
    /// Before a run, in an action that already shows its result on the picture, such as Crop: no Run button, because
    /// Save, Copy and Continue make the files by themselves. `size` is how big those files will be.
    case live(scope: String, size: Size = .none, canSave: Bool = true)
    case running(title: String, file: String, fraction: Double)
    case unsaved(RunOutcome, source: String)
    /// Settings changed after the run. Revert goes back to the settings the results were made with; it isn't
    /// offered when files were added, because there is no setting to go back to. When the results can't be made again
    /// yet, `detail` says why.
    case outdated(String, detail: String, update: String, canUpdate: Bool = true, canRevert: Bool)
    /// Settings changed that show on the result right away, such as a cutout's edges: Save applies them by itself.
    case appliedOnSave
    case saved(RunOutcome)

    /// The size before saving. It's the real one, from files made in the background, so it can take a moment.
    enum Size: Equatable {
        /// Not worked out before saving.
        case none
        case calculating
        case exact(RunOutcome)
    }

    /// Which of the states it is. The numbers in it change all the time during a run.
    fileprivate var kind: Int {
        switch self {
        case .ready: return 0
        case .running: return 1
        case .unsaved: return 2
        case .outdated: return 3
        case .appliedOnSave: return 4
        case .saved: return 5
        case .live: return 6
        }
    }
}

/// The bar under every action. It leads with the outcome in numbers, says whether it is saved, and has one main
/// button. Uses one row when there is room, two rows in a narrow window, and three when the folder's name is long too.
struct ResultsBar: View {
    struct Problem: Equatable {
        let text: String
        /// Something went wrong, as opposed to a file that had nothing to do.
        var isFailure = true
        /// The files that had nothing to do, next to a failure: "2 already optimized".
        var note: String?
        /// Every file it's about, with the reason.
        var files: [RunSummary.Problem] = []
    }

    /// A line in the menu that changes where Save puts the results. The first one is the default.
    struct Place: Identifiable, Equatable {
        /// nil is the default place.
        var url: URL?
        let name: String
        var isCurrent = false
        var id: String { url?.path ?? "" }
    }

    struct Actions {
        var run: () -> Void = {}
        var cancel: () -> Void = {}
        var update: () -> Void = {}
        var revert: () -> Void = {}
        var discard: () -> Void = {}
        var copy: () -> Void = {}
        var save: () -> Void = {}
        var choose: (URL?) -> Void = { _ in }
        var chooseFolder: () -> Void = {}
        var clearRecentFolders: () -> Void = {}
        var showInFinder: () -> Void = {}
        var useResults: () -> Void = {}
    }

    let state: ResultsBarState
    var destination = SaveDestination.nextToOriginals
    var places = [Place(name: "Next to Originals", isCurrent: true)]
    var problem: Problem?
    /// False for icons: a folder of files can't go through another action.
    var canUseResults = true
    var actions = Actions()
    @State private var showProblems = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                message
                Spacer(minLength: 12)
                problemLink
                allButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                messageRow
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    allButtons
                }
            }
            VStack(alignment: .trailing, spacing: 8) {
                messageRow
                otherButtons
                mainButtons
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        // The same height in every state, so the picture above doesn't move when a run ends.
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(.bar)
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: state.kind)
    }

    private var messageRow: some View {
        HStack(spacing: 12) {
            message
            Spacer(minLength: 8)
            problemLink
        }
    }

    private var allButtons: some View {
        HStack(spacing: 8) {
            otherButtons
            mainButtons
        }
    }

    // MARK: Left: what happened

    @ViewBuilder
    private var message: some View {
        switch state {
        case .ready(let scope, _, _):
            Text(scope).lineLimit(2)
        case .live(let scope, let size, _):
            ZStack(alignment: .leading) {
                // Keeps the room for a size, so the picture above doesn't move while the user is still adjusting.
                lines(" ", RunOutcome.resized(from: 888_800_000, to: 888_800_000).text)
                    .hidden()
                    .accessibilityHidden(true)
                switch size {
                case .none: Text(scope).lineLimit(2)
                case .calculating: lines(scope, "Calculating size…")
                case .exact(let outcome): lines(scope, outcome.text, spokenDetail: outcome.spokenText)
                }
            }
        case .running(let title, let file, let fraction):
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).fontWeight(.medium).monospacedDigit().layoutPriority(1)
                    Text(file).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                ProgressView(value: fraction).progressViewStyle(.linear).controlSize(.small).frame(maxWidth: 420)
            }
        case .unsaved(let outcome, let source):
            lines(outcome.text, "\(source), not saved yet", spoken: outcome.spokenText)
        case .outdated(let title, let detail, _, _, _):
            lines(title, detail)
        case .appliedOnSave:
            lines("Settings changed", "Save applies them")
        case .saved(let outcome):
            lines(destination.savedTitle, outcome.text, spokenDetail: outcome.spokenText)
        }
    }

    private func lines(_ title: String, _ detail: String,
                       spoken: String? = nil, spokenDetail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).fontWeight(.medium)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()          // goes to two rows instead of cutting the numbers
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(spoken ?? title). \(spokenDetail ?? detail)")
    }

    /// "1 couldn't be read": opens the list with every reason.
    @ViewBuilder
    private var problemLink: some View {
        if let problem {
            Button { showProblems.toggle() } label: {
                HStack(spacing: 0) {
                    Text(problem.text).foregroundStyle(problem.isFailure ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    if let note = problem.note { Text(", \(note)").foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([problem.text, problem.note].compactMap { $0 }.joined(separator: ", "))
            .lineLimit(1)
            .fixedSize()
            .pointerCursor()
            .help("Show which files, and why")
            .popover(isPresented: $showProblems, arrowEdge: .top) { ProblemList(problems: problem.files) }
        }
    }

    // MARK: Right: what to do next

    /// Whether results are waiting to be saved. Another action can't be chosen until they are gone.
    private var resultsWait: Bool {
        switch state {
        case .unsaved, .outdated, .appliedOnSave: return true
        case .ready, .live, .running, .saved: return false
        }
    }

    /// The ways on without saving: throw the results away, or run another action on them.
    @ViewBuilder
    private var otherButtons: some View {
        if case .live(_, _, let canSave) = state {
            if canUseResults { continueButton.controlSize(.large).fixedSize().disabled(!canSave) }
        } else if resultsWait {
            HStack(spacing: 8) {
                // No border, and farthest from the main button, so it isn't taken for it.
                Button("Discard", action: actions.discard)
                    .buttonStyle(.borderless)
                    .padding(.trailing, 4)
                    .help("Delete these results without saving them. Your originals stay as they are.")
                    .accessibilityLabel("Discard Results")
                if canContinue { continueButton }
            }
            .controlSize(.large)
            .fixedSize()
        }
    }

    private var continueButton: some View {
        Button("Continue", action: actions.useResults)
            .help("Replace the files with their results, so you can run another action on them (⇧⌘K)")
            .accessibilityLabel("Continue with Results")
    }

    /// Not while the results are out of date: updating them comes first.
    private var canContinue: Bool {
        if case .outdated = state { return false }
        return canUseResults
    }

    private var mainButtons: some View {
        HStack(spacing: 8) {
            switch state {
            case .ready(_, let run, let canRun):
                Button(run, action: actions.run)
                    .primaryButtonStyle()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canRun)
                    .help("Run (↩ or ⌘↩)")
            case .running:
                Button("Cancel", action: actions.cancel)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop after the current file (⌘.)")
            case .unsaved, .appliedOnSave:
                copyButton
                saveButton
            case .live(_, _, let canSave):
                Group {
                    copyButton
                    saveButton
                }
                .disabled(!canSave)
            case .outdated(_, _, let update, let canUpdate, let canRevert):
                if canRevert {
                    Button("Revert", action: actions.revert)
                        .help("Go back to the settings these results were made with")
                }
                Button(update, action: actions.update)
                    .primaryButtonStyle()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canUpdate)
                    .help("Make the results again with what's in the window now (↩ or ⌘↩)")
            case .saved:
                Button("Show in Finder", action: actions.showInFinder)
                    .buttonStyle(.link)
                    .padding(.trailing, 4)
                if canUseResults {
                    Button("Continue with Results", action: actions.useResults)
                        .help("Replace the list with the results, so you can run another action on them (⇧⌘K)")
                }
            }
        }
        .controlSize(.large)
        .fixedSize()
    }

    private var copyButton: some View {
        Button("Copy", action: actions.copy)
            .help("Copy the results, to paste them into another app (⇧⌘C)")
    }

    /// Saves with one click; the arrow next to it changes where. Two controls, because macOS draws a split button
    /// in plain gray even when it is the main one.
    private var saveButton: some View {
        HStack(spacing: 4) {
            Button(destination.saveTitle, action: actions.save)
                .primaryButtonStyle()
                .keyboardShortcut(.defaultAction)
                .help("Save the results (↩ or ⌘S)")
            Menu {
                ForEach(places.prefix(1)) { placeButton($0) }
                if places.count > 1 {
                    Section("Recent Folders") {
                        ForEach(places.dropFirst()) { placeButton($0) }
                    }
                }
                Divider()
                Button("Choose Folder…", action: actions.chooseFolder)
                if places.count > 1 {
                    Button("Clear Recent Folders", action: actions.clearRecentFolders)
                }
            } label: {
                Text(Image(systemName: "chevron.down"))          // as text, it gets the same height as Save
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .help("Change where the results are saved")
            .accessibilityLabel("Where to save")
        }
    }

    private func placeButton(_ place: Place) -> some View {
        Button {
            actions.choose(place.url)
        } label: {
            if place.isCurrent {
                Label(place.name, systemImage: "checkmark")
            } else {
                Text(place.name)
            }
        }
    }
}

// MARK: - Previews

#if DEBUG
/// One bar for every state, with made-up files.
enum ResultsBarSamples {
    static let photos = RunOutcome.resized(from: 48_000_000, to: 6_100_000)

    static let main: [(name: String, bar: ResultsBar)] = [
        ("Before running", ResultsBar(state: .ready(scope: "Applies to all 3 images", run: "Optimize 3 Images"))),
        ("Running", ResultsBar(state: .running(title: "Optimizing 2 of 3", file: "city.png", fraction: 0.45))),
        ("Finished, not saved", ResultsBar(state: .unsaved(photos, source: "3 images"))),
        ("Setting changed after running",
         ResultsBar(state: .outdated("Settings changed", detail: "The results still use the old settings",
                                     update: "Update 3 Images", canRevert: true))),
        ("One file had a problem",
         ResultsBar(state: .unsaved(.resized(from: 44_000_000, to: 5_300_000), source: "2 images"),
                    problem: .init(text: "1 couldn't be read"))),
        ("Saved", ResultsBar(state: .saved(photos), destination: .folder("Photos"))),
        ("After merging PDFs",
         ResultsBar(state: .unsaved(.created("New PDF, 9 pages", bytes: 10_400_000), source: "From 3 files"))),
    ]

    /// Actions whose picture already is the result, without a Run button.
    static let live: [(name: String, bar: ResultsBar)] = [
        ("Crop, nothing drawn yet",
         ResultsBar(state: .live(scope: "Drag on the picture to draw a crop.", canSave: false))),
        ("Crop, still adjusting", ResultsBar(state: .live(scope: "Applies to 2 of 6 images", size: .calculating))),
        ("Crop", ResultsBar(state: .live(scope: "Applies to 2 of 6 images",
                                         size: .exact(.resized(from: 8_020_000, to: 3_100_000))))),
        ("Rotate & flip, more than 20 files", ResultsBar(state: .live(scope: "Applies to all 64 images"))),
        ("Beautify screenshot", ResultsBar(state: .live(scope: "Applies to this image",
                                                        size: .exact(.resized(from: 88_000, to: 108_000))))),
        ("Create icons", ResultsBar(state: .live(scope: "Applies to this image",
                                                 size: .exact(.created("7 files", bytes: 84_000))), canUseResults: false)),
        ("While saving", ResultsBar(state: .running(title: "Cropping 1 of 2", file: "IMG_2041.jpg", fraction: 0.4))),
        ("Saved", ResultsBar(state: .saved(.resized(from: 8_020_000, to: 3_100_000)))),
    ]

    static let more: [(name: String, bar: ResultsBar)] = [
        ("Crop, set on one image only",
         ResultsBar(state: .ready(scope: "Applies to 1 of 3 images", run: "Crop 1 Image"))),
        ("Can't run yet",
         ResultsBar(state: .ready(scope: "Enter a width or height first", run: "Resize 3 Images", canRun: false))),
        ("Cutout changed after running", ResultsBar(state: .appliedOnSave)),
        ("File added while results wait",
         ResultsBar(state: .outdated("1 new file isn't included yet", detail: "Update to include it",
                                     update: "Update", canRevert: false))),
        ("Every file failed",
         ResultsBar(state: .ready(scope: "Nothing to save", run: "Optimize 3 Images"),
                    problem: .init(text: "3 couldn't be read"))),
        ("Result is larger", ResultsBar(state: .unsaved(.resized(from: 380_000, to: 520_000), source: "1 image"))),
        ("One failed, others were already small",
         ResultsBar(state: .unsaved(photos, source: "3 images"),
                    problem: .init(text: "1 couldn't be read", note: "2 already optimized"))),
        ("Some files were already small",
         ResultsBar(state: .unsaved(photos, source: "3 images"),
                    problem: .init(text: "2 already optimized", isFailure: false))),
        ("PDF pages as images, saved to a chosen folder",
         ResultsBar(state: .unsaved(.created("15 images", bytes: 22_000_000), source: "From 3 PDFs"),
                    destination: .folder("Client handover 2026"))),
        ("Long folder name",
         ResultsBar(state: .unsaved(photos, source: "3 images"),
                    destination: .folder("Client handover 2026, final pictures for print"))),
    ]
}

struct ResultsBarGallery: View {
    let bars: [(name: String, bar: ResultsBar)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(bars, id: \.name) { sample in
                VStack(alignment: .leading, spacing: 4) {
                    Text(sample.name).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 16)
                    sample.bar.overlay(Rectangle().strokeBorder(.separator))
                }
            }
        }
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The bar in a window after merging three PDFs: the new PDF has its own row and is the one on show.
struct MergedPDFWindowSample: View {
    var saved = false
    @State private var selection: String? = "alpha_merged.pdf"

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Result") { row("alpha_merged.pdf", "9 pages · \(formatBytes(10_400_000))") }
                Section("Made from 3 PDFs") {
                    row("alpha.pdf", "3 pages · \(formatBytes(3_400_000))")
                    row("beta.pdf", "3 pages · \(formatBytes(3_600_000))")
                    row("gamma.pdf", "3 pages · \(formatBytes(3_400_000))")
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(250)
        } detail: {
            VStack(spacing: 0) {
                ActionLayout {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 16)], spacing: 16) {
                        ForEach(1..<10) { page in
                            Text("\(page)")
                                .foregroundStyle(.black.opacity(0.5))
                                .frame(width: 100, height: 134)
                                .background(.white)
                                .border(Color.primary.opacity(0.15))
                        }
                    }
                    .padding(24)
                    .frame(maxHeight: .infinity, alignment: .top)
                } inspector: {
                    InspectorHeader(symbol: "square.3.layers.3d", title: "Organize",
                                    subtitle: "Reorder, remove or duplicate pages, and merge PDFs into one.")
                }
                Divider()
                ResultsBar(state: saved ? .saved(outcome) : .unsaved(outcome, source: "From 3 files"))
            }
            .navigationTitle("Ringan")
        }
    }

    private var outcome: RunOutcome { .created("New PDF, 9 pages", bytes: 10_400_000) }

    private func row(_ name: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.richtext")
                .foregroundStyle(.secondary)
                .frame(width: 38, height: 38)
                .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 7.6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .tag(name)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Bar · Main states", traits: .fixedLayout(width: 880, height: 720)) {
    ResultsBarGallery(bars: ResultsBarSamples.main)
}
#Preview("Bar · Main states, dark", traits: .fixedLayout(width: 880, height: 720)) {
    ResultsBarGallery(bars: ResultsBarSamples.main).preferredColorScheme(.dark)
}
#Preview("Bar · Other states", traits: .fixedLayout(width: 880, height: 880)) {
    ResultsBarGallery(bars: ResultsBarSamples.more)
}
#Preview("Bar · Other states, dark", traits: .fixedLayout(width: 880, height: 880)) {
    ResultsBarGallery(bars: ResultsBarSamples.more).preferredColorScheme(.dark)
}
#Preview("Bar · Without a Run button", traits: .fixedLayout(width: 880, height: 680)) {
    ResultsBarGallery(bars: ResultsBarSamples.live)
}
#Preview("Bar · Without a Run button, narrow", traits: .fixedLayout(width: 520, height: 820)) {
    ResultsBarGallery(bars: ResultsBarSamples.live)
}
#Preview("Bar · Narrow window", traits: .fixedLayout(width: 460, height: 900)) {
    ResultsBarGallery(bars: ResultsBarSamples.main)
}
#Preview("Window · Merged PDF", traits: .fixedLayout(width: 1080, height: 640)) {
    MergedPDFWindowSample()
}
#Preview("Window · Merged PDF, dark", traits: .fixedLayout(width: 1080, height: 640)) {
    MergedPDFWindowSample().preferredColorScheme(.dark)
}
#Preview("Window · Merged PDF, saved", traits: .fixedLayout(width: 1080, height: 640)) {
    MergedPDFWindowSample(saved: true)
}
#endif
