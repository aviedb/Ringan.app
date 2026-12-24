import SwiftUI
import AppKit
import UniformTypeIdentifiers

private let numberFormat = FloatingPointFormatStyle<Double>.number.grouping(.never)

/// Each PDF in a list gets its own outline color, so its pages are easy to recognise.
private func fileColor(_ index: Int) -> Color {
    MergeSession.palette[index % MergeSession.palette.count]
}

/// "brew install ghostscript qpdf", listing only what is actually missing. nil when both are installed.
private func missingPDFToolsCommand(needsGhostscript: Bool = true, needsQpdf: Bool = true) -> String? {
    var missing: [String] = []
    if needsGhostscript, ExternalTool.gs == nil { missing.append("ghostscript") }
    if needsQpdf, ExternalTool.qpdf == nil { missing.append("qpdf") }
    return missing.isEmpty ? nil : "brew install " + missing.joined(separator: " ")
}

// MARK: - Main PDF panel

struct PDFMainPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        if let action = workspace.pdfAction {
            panel(for: action)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ActionStartView<PDFAction>(heading: heading) { workspace.choosePDF($0) }
        }
    }

    private var heading: String {
        workspace.pdfCount == 1 ? "What would you like to do with this PDF?"
                                : "What would you like to do with \(workspace.pdfCount) PDFs?"
    }

    @ViewBuilder
    private func panel(for action: PDFAction) -> some View {
        switch action {
        case .optimize: PDFOptimizePanel()
        case .compress: PDFCompressPanel()
        case .toImages: PDFToImagesPanel()
        case .organize: PDFOrganizePanel()
        }
    }
}

private struct PDFActionHeader: View {
    let action: PDFAction

    var body: some View {
        InspectorHeader(symbol: action.symbol, title: action.title, subtitle: action.subtitle, tint: action.tint)
    }
}

/// "Install the PDF tools once", with the exact command for what is missing.
private struct PDFToolsNote: View {
    let command: String
    var title = "Install the PDF tools once"

    var body: some View {
        CalloutBanner(symbol: "exclamationmark.triangle.fill", title: title,
                      message: "Run this in Terminal:", command: command)
    }
}

// MARK: - Smart optimize

struct PDFOptimizePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ActionLayout {
            PDFCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                PDFActionHeader(action: .optimize)

                InspectorSection(title: "Strength") {
                    Picker("Strength", selection: $workspace.pdfOptimize.level) {
                        Text("Balanced").tag(OptimizeLevel.balanced)
                        Text("Aggressive").tag(OptimizeLevel.aggressive)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    InspectorNote(levelDescription)
                }

                Toggle("Remove metadata", isOn: $workspace.pdfOptimize.stripMetadata)

                InspectorNote("Text stays sharp, and the pictures inside are compressed again.")

                if let command = missingPDFToolsCommand() {
                    PDFToolsNote(command: command)
                }
            }
        }
    }

    private var levelDescription: String {
        switch workspace.pdfOptimize.level {
        case .aggressive: return "The smallest file. Best for reading on a screen."
        default: return "Lowers picture quality a little."
        }
    }
}

// MARK: - Compress to size

struct PDFCompressPanel: View {
    @EnvironmentObject private var workspace: Workspace

    private let presets: [(String, Double, SizeUnit)] = [
        ("500 KB", 500, .kb), ("1 MB", 1, .mb), ("2 MB", 2, .mb),
        ("5 MB", 5, .mb), ("10 MB", 10, .mb), ("25 MB", 25, .mb)
    ]

    var body: some View {
        ActionLayout {
            PDFCanvas()
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                PDFActionHeader(action: .compress)

                InspectorSection(title: "Make each PDF under") {
                    HStack(spacing: 8) {
                        TextField("Size", value: $workspace.pdfCompress.amount, format: numberFormat)
                            .frame(width: 90)
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.roundedBorder)
                        Picker("Unit", selection: $workspace.pdfCompress.unit) {
                            ForEach(SizeUnit.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 100)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                        ForEach(presets, id: \.0) { preset in
                            ChipButton(label: preset.0,
                                       selected: workspace.pdfCompress.amount == preset.1 && workspace.pdfCompress.unit == preset.2) {
                                workspace.pdfCompress.amount = preset.1
                                workspace.pdfCompress.unit = preset.2
                            }
                        }
                    }
                }

                Toggle("Remove metadata", isOn: $workspace.pdfCompress.stripMetadata)

                InspectorDetails {
                    Text("Pictures lose only as much detail as needed to fit.")
                    Text("PDFs already under the size are left alone. 1 MB is 1,000,000 bytes.")
                }

                if let command = missingPDFToolsCommand() {
                    PDFToolsNote(command: command)
                }
            }
        }
    }
}

// MARK: - PDF to images

struct PDFToImagesPanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ToImagesContent(selection: workspace.pageSelection)
    }
}

private enum SelectionCell: Identifiable {
    case file(UUID)
    case page(UUID, Int)

    var id: String {
        switch self {
        case .file(let id): return "file-\(id.uuidString)"
        case .page(let id, let page): return "page-\(id.uuidString)-\(page)"
        }
    }
}

private struct ToImagesContent: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var selection: PageSelectionSession

    private var folderExample: String {
        Workspace.pagesFolderName(for: selection.files.first?.url ?? URL(fileURLWithPath: "document.pdf"))
    }

    var body: some View {
        ActionLayout {
            ScrollView {
                pagesSection
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                PDFActionHeader(action: .toImages)
                FormatMenu(title: "Image format", settings: $workspace.pdfToImages.format, choices: workspace.convertChoices)
                resolutionSection
                InspectorNote("The pages of a PDF are saved together, in a folder such as “\(folderExample)”. A single page is saved on its own.")
                if let command = missingPDFToolsCommand(needsQpdf: false) {
                    PDFToolsNote(command: command, title: "Install Ghostscript once")
                }
            }
        }
    }

    // MARK: Pages

    private var selectedCount: some View {
        Text("\(selection.totalSelected) of \(selection.totalPages) pages selected")
            .font(.headline)
            .foregroundStyle(selection.totalSelected == 0 ? Color.orange : Color.primary)
            .fixedSize()
    }

    private var selectionButtons: some View {
        HStack(spacing: 6) {
            Button(selection.allExpanded ? "Hide Pages" : "Show Pages") {
                selection.setAllExpanded(!selection.allExpanded)
            }
            Divider().frame(height: 14)
            Button("All") { selection.selectAll() }
            Button("None") { selection.selectNone() }
            Button("Odd") { selection.selectOdd() }
            Button("Even") { selection.selectEven() }
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var pagesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    selectedCount
                    Spacer(minLength: 0)
                    selectionButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    selectedCount
                    selectionButtons
                }
            }

            Text("Click a page to turn it on or off, and hold Shift to select a range. Click a file to show its pages.")
                .font(.caption)
                .foregroundStyle(.secondary)

            WrapLayout(spacing: PDFCardMetrics.spacing) {
                ForEach(cells) { cell in
                    view(for: cell)
                }
            }
            .padding(.top, 4)
        }
    }

    private var cells: [SelectionCell] {
        var result: [SelectionCell] = []
        for file in selection.files {
            result.append(.file(file.id))
            if file.isExpanded {
                for page in 0..<file.pageCount { result.append(.page(file.id, page)) }
            }
        }
        return result
    }

    @ViewBuilder
    private func view(for cell: SelectionCell) -> some View {
        switch cell {
        case .file(let id):
            if let index = selection.files.firstIndex(where: { $0.id == id }) {
                SelectionFileCard(file: selection.files[index], color: fileColor(index), selection: selection)
            }
        case .page(let id, let page):
            if let index = selection.files.firstIndex(where: { $0.id == id }) {
                SelectionPageCard(file: selection.files[index], page: page, color: fileColor(index), selection: selection)
            }
        }
    }

    // MARK: Resolution

    private var resolutionSection: some View {
        InspectorSection(title: "Resolution") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)], spacing: 6) {
                ForEach([72, 150, 200, 300], id: \.self) { dpi in
                    ChipButton(label: "\(dpi)", selected: Int(workspace.pdfToImages.dpi) == dpi) {
                        workspace.pdfToImages.dpi = Double(dpi)
                    }
                }
            }
            InspectorNote("A higher resolution gives larger, sharper images. 150 dpi suits screens, and 300 dpi suits print.")
        }
    }
}

/// A PDF in the page picker. Click it to show or hide its pages.
private struct SelectionFileCard: View {
    let file: PageSelectionFile
    let color: Color
    @ObservedObject var selection: PageSelectionSession

    var body: some View {
        PDFCardChrome(color: color, filled: true) {
            VStack(spacing: 6) {
                PDFCardPicture(url: file.url, pageIndex: 0, overlayAlignment: .center) {
                    PDFExpandButton(isExpanded: file.isExpanded)
                }
                Text(file.url.lastPathComponent)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(file.needsPassword ? Color.orange : Color.secondary)
            }
        }
        .onTapGesture { selection.toggleExpanded(file.id) }
        .contextMenu {
            Button("Select All Pages") { selection.selectAll(in: file.id) }
            Button("Select No Pages") { selection.selectNone(in: file.id) }
            Button("Select Odd Pages") { selection.selectOdd(in: file.id) }
            Button("Select Even Pages") { selection.selectEven(in: file.id) }
        }
        .pointerCursor()
        .help(file.isExpanded ? "Hide the pages" : "Show the pages")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(file.url.lastPathComponent), \(detail)\(file.pageCount == 0 ? "" : " selected")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { selection.toggleExpanded(file.id) }
    }

    private var detail: String {
        if file.needsPassword { return "Needs a password" }
        return file.pageCount == 0 ? "Can't read this PDF" : "\(file.selected.count) of \(file.pageCount) pages"
    }
}

/// One page in the page picker. Click to include it or leave it out.
private struct SelectionPageCard: View {
    let file: PageSelectionFile
    let page: Int
    let color: Color
    @ObservedObject var selection: PageSelectionSession

    private var isOn: Bool { file.selected.contains(page) }

    var body: some View {
        PDFCardChrome(color: color, highlighted: isOn) {
            VStack(spacing: 6) {
                PDFCardPicture(url: file.url, pageIndex: page) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, isOn ? Color.accentColor : Color.black.opacity(0.35))
                        .font(.title3)
                        .shadow(color: .black.opacity(0.25), radius: 1)
                }
                Text("Page \(page + 1)")
                    .font(.caption.weight(.medium))
            }
        }
        .opacity(isOn ? 1 : 0.5)
        .animation(.snappy(duration: 0.12), value: isOn)
        .onTapGesture(perform: toggle)
        .pointerCursor()
        .help(isOn ? "Page \(page + 1) will be saved. Click to leave it out." : "Page \(page + 1) will be left out. Click to include it.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page + 1) of \(file.url.lastPathComponent), \(isOn ? "selected" : "not selected")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
    }

    private func toggle() {
        selection.toggle(page: page, in: file.id, extendingRange: NSEvent.modifierFlags.contains(.shift))
    }
}

// MARK: - Organize

struct PDFOrganizePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        OrganizeContent(session: workspace.mergeSession)
    }
}

private enum OrganizeCell: Identifiable {
    case file(UUID)
    case page(UUID, UUID)       // the file's id, the page's id
    case placeholder

    var id: String {
        switch self {
        case .file(let id): return "file-\(id.uuidString)"
        case .page(_, let pageID): return "page-\(pageID.uuidString)"
        case .placeholder: return "placeholder"
        }
    }
}

private struct OrganizeContent: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var session: MergeSession

    var body: some View {
        ActionLayout {
            if let result = workspace.joinedResultOnShow {
                JoinedResultCanvas(url: result, kind: .pdf)
            } else {
                ScrollView {
                    WrapLayout(spacing: PDFCardMetrics.spacing) {
                        ForEach(cells) { cell in
                            view(for: cell)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } inspector: {
            VStack(alignment: .leading, spacing: 20) {
                PDFActionHeader(action: .organize)

                InspectorSection(title: "The new PDF") {
                    Text("\(session.totalPages) \(session.totalPages == 1 ? "page" : "pages") from \(session.blocks.count) \(session.blocks.count == 1 ? "file" : "files")")
                        .font(.title3.weight(.semibold))
                    if workspace.joinedResultOnShow != nil {
                        InspectorNote("To change its pages, select one of the files it's made from in the list.")
                    } else {
                        HStack(spacing: 8) {
                            Button(session.allExpanded ? "Hide All Pages" : "Show All Pages") {
                                session.setAllExpanded(!session.allExpanded)
                            }
                            Button("Undo") { workspace.undo() }
                                .disabled(!session.canUndo)
                                .help("Take back the last change to the pages (⌘Z)")
                            Button("Start Over") { workspace.resetMergeSession() }
                                .disabled(workspace.pagesAreUntouched)
                                .help("Bring back every page, in the order the files were added")
                        }
                        .disabled(session.drag != nil || workspace.isRunning)
                    }
                }

                InspectorSection(title: "Page size") {
                    Picker("Page size", selection: $workspace.pdfOrganize.pageSize) {
                        Text("Original").tag(OrganizePageSize.original)
                        Text("Same Width").tag(OrganizePageSize.sameWidth)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if workspace.pdfOrganize.pageSize == .sameWidth {
                        Picker("Match", selection: $workspace.pdfOrganize.widthReference) {
                            ForEach(OrganizeWidthReference.allCases) { reference in
                                Text(reference.title).tag(reference)
                            }
                        }
                        InspectorNote("Every page is scaled to the same width and keeps its proportions. Text stays sharp. Links and form fields are not kept.")
                    } else {
                        InspectorNote("Every page keeps the size it had in its own file.")
                    }
                }

                if workspace.joinedResultOnShow == nil {
                    InspectorSection(title: "How to") {
                        VStack(alignment: .leading, spacing: 8) {
                            InspectorNote("Drag files and pages into the order you want.", symbol: "hand.draw")
                            InspectorNote("Click a file to show or hide its pages.", symbol: "rectangle.expand.vertical")
                            InspectorNote("Point at a page to remove it or add a copy.", symbol: "plus.square.on.square")
                            InspectorNote("Drop a page on another file to move it there.", symbol: "arrow.turn.down.right")
                            InspectorNote("Right-click a file or page to move it without dragging.", symbol: "contextualmenu.and.cursorarrow")
                        }
                    }
                }

                if session.blocks.count == 1 {
                    InspectorNote("Add more PDFs to merge them, or reorder, remove and duplicate the pages of this one.",
                                  symbol: "info.circle")
                }

                if let command = missingPDFToolsCommand(needsGhostscript: false) {
                    PDFToolsNote(command: command, title: "Install qpdf once")
                }
            }
        }
    }

    /// Every card in reading order. While something is dragged, the dragged card (and, for a file, its pages)
    /// is taken out and a placeholder stands where it would land, so the number of cards stays the same.
    private var cells: [OrganizeCell] {
        let slot = session.placeholderSlot
        var draggedBlock: UUID?
        var draggedPage: UUID?
        switch session.drag?.item {
        case .block(let id)?: draggedBlock = id
        case .page(let id)?: draggedPage = id
        case nil: break
        }

        var result: [OrganizeCell] = []
        var blockPosition = 0
        for block in session.blocks where block.id != draggedBlock {
            if slot == .block(blockPosition) { result.append(.placeholder) }
            blockPosition += 1
            result.append(.file(block.id))

            guard block.isExpanded else { continue }
            let pages = block.pages.filter { $0.id != draggedPage }
            for (pageIndex, page) in pages.enumerated() {
                if slot == .page(block.id, pageIndex) { result.append(.placeholder) }
                result.append(.page(block.id, page.id))
            }
            if slot == .page(block.id, pages.count) { result.append(.placeholder) }
        }
        if slot == .block(blockPosition) { result.append(.placeholder) }
        return result
    }

    /// A page is being dragged over a file that is closed: it can't show a placeholder, so the card lights up instead.
    private func isDropTarget(_ block: MergeBlock) -> Bool {
        if case .page(let id, _)? = session.drag?.landing, id == block.id, !block.isExpanded { return true }
        return false
    }

    @ViewBuilder
    private func view(for cell: OrganizeCell) -> some View {
        switch cell {
        case .file(let id):
            if let block = session.blocks.first(where: { $0.id == id }) {
                OrganizeFileCard(block: block, session: session, isDropTarget: isDropTarget(block))
            }
        case .page(let blockID, let pageID):
            if let block = session.blocks.first(where: { $0.id == blockID }),
               let page = block.pages.first(where: { $0.id == pageID }) {
                OrganizePageCard(page: page, block: block, session: session)
            }
        case .placeholder:
            OrganizePlaceholder(session: session)
        }
    }
}

// MARK: Drag and drop

/// Handles a drag that is over one card. Taking part in the drag as it happens (not only when it ends)
/// is what lets the placeholder follow the pointer straight away.
private struct OrganizeDrop: DropDelegate {
    enum Kind {
        case block(UUID)
        case page(UUID)
        case placeholder
    }

    let kind: Kind
    let session: MergeSession

    func validateDrop(info: DropInfo) -> Bool {
        session.drag != nil
    }

    func dropEntered(info: DropInfo) {
        update(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        session.commitDrag()
    }

    private func update(_ info: DropInfo) {
        let firstHalf = info.location.x < PDFCardMetrics.width / 2
        switch kind {
        case .block(let id): session.hover(session.landing(overBlock: id, firstHalf: firstHalf))
        case .page(let id): session.hover(session.landing(overPage: id, firstHalf: firstHalf))
        case .placeholder: break    // already over the spot it points to
        }
    }
}

/// The small picture that follows the pointer while dragging.
private struct DragPreview: View {
    let url: URL
    let pageIndex: Int
    let color: Color

    var body: some View {
        PDFPageThumbnail(url: url, pageIndex: pageIndex)
            .frame(width: 84, height: 105)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color, lineWidth: 2))
    }
}

private struct OrganizePlaceholder: View {
    @ObservedObject var session: MergeSession

    var body: some View {
        let ghost = session.placeholderGhost
        PDFPlaceholderCard(color: ghost?.color ?? .accentColor,
                           ghost: ghost.map { (url: $0.url, pageIndex: $0.pageIndex) })
            .onDrop(of: [.text], delegate: OrganizeDrop(kind: .placeholder, session: session))
    }
}

// MARK: Cards

/// A PDF in the organizer. Click it to show or hide its pages next to it, or drag it to reorder the files.
private struct OrganizeFileCard: View {
    let block: MergeBlock
    @ObservedObject var session: MergeSession
    let isDropTarget: Bool

    private var color: Color { session.color(for: block.colorIndex) }

    private var details: String {
        if block.needsPassword { return "Needs a password" }
        return block.pages.count == 1 ? "1 page" : "\(block.pages.count) pages"
    }

    var body: some View {
        PDFCardChrome(color: color, filled: true, highlighted: isDropTarget) {
            VStack(spacing: 6) {
                PDFCardPicture(url: block.url, pageIndex: 0, overlayAlignment: .center) {
                    PDFExpandButton(isExpanded: block.isExpanded)
                }
                Text(block.url.lastPathComponent)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(details)
                    .font(.caption2)
                    .foregroundStyle(block.needsPassword ? Color.orange : Color.secondary)
            }
        }
        .onTapGesture { session.toggleExpanded(block.id) }
        .onDrag {
            // Started on the next turn, so the card isn't swapped for the placeholder while the drag begins.
            let id = block.id
            DispatchQueue.main.async { session.beginDrag(.block(id)) }
            return NSItemProvider(object: block.id.uuidString as NSString)
        } preview: {
            DragPreview(url: block.url, pageIndex: 0, color: color)
        }
        .onDrop(of: [.text], delegate: OrganizeDrop(kind: .block(block.id), session: session))
        .contextMenu {
            Button(block.isExpanded ? "Hide Pages" : "Show Pages") { session.toggleExpanded(block.id) }
            Divider()
            Button("Move File Earlier") { session.moveBlock(block.id, by: -1) }
                .disabled(!session.canMoveBlock(block.id, by: -1))
            Button("Move File Later") { session.moveBlock(block.id, by: 1) }
                .disabled(!session.canMoveBlock(block.id, by: 1))
        }
        .accessibilityAction(named: "Move earlier") { session.moveBlock(block.id, by: -1) }
        .accessibilityAction(named: "Move later") { session.moveBlock(block.id, by: 1) }
        .pointerCursor()
        .help(block.isExpanded ? "Hide the pages. Drag to move this file." : "Show the pages. Drag to move this file.")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(block.url.lastPathComponent), \(details)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { session.toggleExpanded(block.id) }
    }
}

/// A page in the organizer. Drag it to reorder it, or onto another file to move it there. Its border keeps the
/// color of the file it came from. Hover it to remove it or add a second copy.
private struct OrganizePageCard: View {
    let page: MergePage
    let block: MergeBlock
    @ObservedObject var session: MergeSession

    @State private var isHovering = false

    private var color: Color { session.originColor(of: page, in: block) }

    var body: some View {
        PDFCardChrome(color: color) {
            VStack(spacing: 6) {
                PDFCardPicture(url: page.source, pageIndex: page.pageIndex, overlayAlignment: .top) {
                    HStack {
                        PDFPageActionButton(symbol: "plus.square.on.square", help: "Add a copy of this page") {
                            session.duplicatePage(page.id)
                        }
                        Spacer(minLength: 0)
                        PDFPageActionButton(symbol: "xmark", help: "Remove this page") {
                            session.removePage(page.id)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(isHovering && session.drag == nil ? 1 : 0)
                    .allowsHitTesting(isHovering && session.drag == nil)
                    .animation(.easeOut(duration: 0.12), value: isHovering)
                }
                Text(page.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(page.source.lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .onHover { isHovering = $0 }
        .onDrag {
            // Started on the next turn, so the card isn't swapped for the placeholder while the drag begins.
            let id = page.id
            DispatchQueue.main.async { session.beginDrag(.page(id)) }
            return NSItemProvider(object: page.id.uuidString as NSString)
        } preview: {
            DragPreview(url: page.source, pageIndex: page.pageIndex, color: color)
        }
        .onDrop(of: [.text], delegate: OrganizeDrop(kind: .page(page.id), session: session))
        .contextMenu {
            Button("Move Page Earlier") { session.movePage(page.id, by: -1) }
                .disabled(!session.canMovePage(page.id, by: -1))
            Button("Move Page Later") { session.movePage(page.id, by: 1) }
                .disabled(!session.canMovePage(page.id, by: 1))
            if session.blocks.count > 1 {
                Menu("Move to End of") {
                    ForEach(session.blocks.filter { $0.id != block.id }) { other in
                        Button(other.url.lastPathComponent) { session.movePage(page.id, toEndOf: other.id) }
                    }
                }
            }
            Divider()
            Button("Add a Copy of This Page") { session.duplicatePage(page.id) }
            Button("Remove This Page", role: .destructive) { session.removePage(page.id) }
        }
        .pointerCursor()
        .help("Drag to move this page")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(page.title) of \(page.source.lastPathComponent)")
        .accessibilityAction(named: "Move earlier") { session.movePage(page.id, by: -1) }
        .accessibilityAction(named: "Move later") { session.movePage(page.id, by: 1) }
        .accessibilityAction(named: "Add a copy") { session.duplicatePage(page.id) }
        .accessibilityAction(named: "Remove") { session.removePage(page.id) }
    }
}
