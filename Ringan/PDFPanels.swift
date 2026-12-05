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
            VStack(spacing: 0) {
                PDFActionTabs(current: action)
                Divider()
                panel(for: action)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            PDFActionGrid()
        }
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

private struct PDFActionGrid: View {
    @EnvironmentObject private var workspace: Workspace
    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("What do you want to do with the PDF?")
                    .font(.title.weight(.semibold))
                UniformCardGrid(columns: columns, spacing: 14) {
                    ForEach(PDFAction.allCases) { action in
                        Button {
                            workspace.choosePDF(action)
                        } label: {
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: action.symbol)
                                    .font(.title)
                                    .frame(width: 36)
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(action.title).font(.headline)
                                    Text(action.subtitle)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .uniformCardHeight(minimum: 100)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.08)))
                            .contentShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(AppButtonStyle(.card))
                    }
                }
            }
            .padding(28)
        }
    }
}

private struct PDFActionTabs: View {
    let current: PDFAction
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PDFAction.allCases) { action in
                    ChipButton(label: action.title, symbol: action.symbol, selected: action == current) {
                        workspace.choosePDF(action)
                    }
                    .disabled(workspace.isRunning || workspace.hasPendingResults)
                }
            }
            .padding(12)
        }
    }
}

// MARK: - Smart optimize

struct PDFOptimizePanel: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        PanelContainer(title: "Smart optimize",
                       subtitle: "Makes each PDF smaller without changing its pages. Text stays sharp, and the pictures inside are re-compressed.") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Strength").font(.headline)
                Picker("", selection: $workspace.pdfOptimize.level) {
                    Text("Balanced").tag(OptimizeLevel.balanced)
                    Text("Aggressive").tag(OptimizeLevel.aggressive)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340)

                Text(levelDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Remove metadata", isOn: $workspace.pdfOptimize.stripMetadata)

            if let command = missingPDFToolsCommand() {
                BrewNote(message: "Install the PDF tools once in Terminal:", command: command)
            }
        }
    }

    private var levelDescription: String {
        switch workspace.pdfOptimize.level {
        case .aggressive: return "The smallest file. Best for reading on a screen."
        default: return "Keeps text sharp and lowers picture quality a little."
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
        PanelContainer(title: "Compress to size",
                       subtitle: "Each PDF is re-compressed to land just under the size you choose.") {
            HStack(spacing: 10) {
                Text("Make each PDF under")
                TextField("", value: $workspace.pdfCompress.amount, format: numberFormat)
                    .frame(width: 90)
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $workspace.pdfCompress.unit) {
                    ForEach(SizeUnit.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(presets, id: \.0) { preset in
                    Button {
                        workspace.pdfCompress.amount = preset.1
                        workspace.pdfCompress.unit = preset.2
                    } label: {
                        Text(preset.0).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AppButtonStyle(.bordered))
                }
            }
            .frame(maxWidth: 420)

            Toggle("Remove metadata", isOn: $workspace.pdfCompress.stripMetadata)

            Text("The best quality that fits is tried first, and picture resolution drops only as far as needed. PDFs already under the size are left alone. 1 MB is 1,000,000 bytes.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let command = missingPDFToolsCommand() {
                BrewNote(message: "Install the PDF tools once in Terminal:", command: command)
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

    private let formatColumns = [GridItem(.adaptive(minimum: 84), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("PDF to images").font(.title2.weight(.semibold))
                    Text("Choose the pages, the image format and the resolution.")
                        .foregroundStyle(.secondary)
                }

                pagesSection
                formatSection
                resolutionSection

                Text("Images are saved next to the original, named like `document_page-001.\(workspace.pdfToImages.resolvedExtension)`. PNG is lossless. The other formats are made with ImageMagick.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let command = missingPDFToolsCommand(needsQpdf: false) {
                    BrewNote(message: "Install Ghostscript once in Terminal:", command: command)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Pages

    private var pagesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("Pages").font(.headline)
                Text("\(selection.totalSelected) of \(selection.totalPages) selected")
                    .foregroundStyle(selection.totalSelected == 0 ? Color.orange : Color.secondary)
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Button("All") { selection.selectAll() }
                Button("None") { selection.selectNone() }
                Button("Odd") { selection.selectOdd() }
                Button("Even") { selection.selectEven() }
            }
            .buttonStyle(AppButtonStyle(.bordered))
            .controlSize(.small)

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

    // MARK: Format and resolution

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Image format").font(.headline)
            LazyVGrid(columns: formatColumns, alignment: .leading, spacing: 8) {
                ForEach(workspace.convertChoices, id: \.self) { ext in
                    ChipButton(label: ext.uppercased(),
                               selected: !workspace.pdfToImages.format.useOther && workspace.pdfToImages.format.target == ext) {
                        workspace.pdfToImages.format.target = ext
                        workspace.pdfToImages.format.useOther = false
                    }
                }
                ChipButton(label: "Other…", selected: workspace.pdfToImages.format.useOther) {
                    workspace.pdfToImages.format.useOther = true
                }
            }
            if workspace.pdfToImages.format.useOther {
                TextField("Extension, e.g. jp2", text: $workspace.pdfToImages.format.otherExtension)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }
            if ImageFiles.lossyOutputs.contains(workspace.pdfToImages.resolvedExtension) {
                HStack {
                    Text("Quality")
                    WholeNumberSlider(value: $workspace.pdfToImages.format.quality, range: 30...100)
                        .frame(width: 220)
                    Text("\(Int(workspace.pdfToImages.format.quality))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
    }

    private var resolutionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Resolution").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach([72, 150, 200, 300], id: \.self) { dpi in
                    ChipButton(label: "\(dpi) dpi", selected: Int(workspace.pdfToImages.dpi) == dpi) {
                        workspace.pdfToImages.dpi = Double(dpi)
                    }
                }
            }
            Text("A higher resolution gives larger, sharper images. 150 dpi suits screens, and 300 dpi suits print.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: 640, alignment: .leading)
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
                Text(file.pageCount == 0 ? "Can't read this PDF" : "\(file.selected.count) of \(file.pageCount) pages")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onTapGesture { selection.toggleExpanded(file.id) }
        .contextMenu {
            Button("Select all pages") { selection.selectAll(in: file.id) }
            Button("Select no pages") { selection.selectNone(in: file.id) }
            Button("Select odd pages") { selection.selectOdd(in: file.id) }
            Button("Select even pages") { selection.selectEven(in: file.id) }
        }
        .pointerCursor()
        .help(file.isExpanded ? "Hide the pages" : "Show the pages")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(file.url.lastPathComponent), \(file.selected.count) of \(file.pageCount) pages selected")
        .accessibilityAddTraits(.isButton)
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
        .onTapGesture {
            selection.toggle(page: page, in: file.id, extendingRange: NSEvent.modifierFlags.contains(.shift))
        }
        .pointerCursor()
        .help(isOn ? "Page \(page + 1) will be saved. Click to leave it out." : "Page \(page + 1) will be left out. Click to include it.")
        .accessibilityLabel("Page \(page + 1), \(isOn ? "selected" : "not selected")")
        .accessibilityAddTraits(.isButton)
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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                if session.blocks.count == 1 {
                    Label("Add more PDFs to merge them, or reorder, remove and duplicate the pages of this one.",
                          systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }

                WrapLayout(spacing: PDFCardMetrics.spacing) {
                    ForEach(cells) { cell in
                        view(for: cell)
                    }
                }

                if let command = missingPDFToolsCommand(needsGhostscript: false) {
                    BrewNote(message: "Install qpdf once in Terminal:", command: command)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Organize").font(.title2.weight(.semibold))
                Text("Drag files and pages into the order you want. Click a file to show its pages, hover a page to remove or duplicate it, and drop a page on another file to move it there. Then create the new PDF.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Text("\(session.blocks.count) \(session.blocks.count == 1 ? "file" : "files") · \(session.totalPages) \(session.totalPages == 1 ? "page" : "pages") in the new PDF")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Reset order") { workspace.resetMergeSession() }
                    .buttonStyle(AppButtonStyle(.bordered))
                    .controlSize(.small)
                    .disabled(session.drag != nil)
            }
        }
    }

    /// Every card in reading order. While something is dragged, a placeholder sits where it would land.
    private var cells: [OrganizeCell] {
        let landing = session.drag?.landing
        var result: [OrganizeCell] = []

        for (blockIndex, block) in session.blocks.enumerated() {
            if case .block(let index)? = landing, index == blockIndex { result.append(.placeholder) }
            result.append(.file(block.id))

            guard block.isExpanded else { continue }
            for (pageIndex, page) in block.pages.enumerated() {
                if case .page(let id, let index)? = landing, id == block.id, index == pageIndex {
                    result.append(.placeholder)
                }
                result.append(.page(block.id, page.id))
            }
            if case .page(let id, let index)? = landing, id == block.id, index == block.pages.count {
                result.append(.placeholder)
            }
        }
        if case .block(let index)? = landing, index == session.blocks.count { result.append(.placeholder) }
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
    private var isDragged: Bool { session.drag?.item == .block(block.id) }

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
                Text(block.pages.count == 1 ? "1 page" : "\(block.pages.count) pages")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(isDragged ? 0.35 : 1)
        .onTapGesture { session.toggleExpanded(block.id) }
        .onDrag {
            session.beginDrag(.block(block.id))
            return NSItemProvider(object: block.id.uuidString as NSString)
        } preview: {
            DragPreview(url: block.url, pageIndex: 0, color: color)
        }
        .onDrop(of: [.text], delegate: OrganizeDrop(kind: .block(block.id), session: session))
        .pointerCursor()
        .help(block.isExpanded ? "Hide the pages. Drag to move this file." : "Show the pages. Drag to move this file.")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(block.url.lastPathComponent), \(block.pages.count) pages")
        .accessibilityAddTraits(.isButton)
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
    private var isDragged: Bool { session.drag?.item == .page(page.id) }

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
                    .opacity(isHovering && !isDragged ? 1 : 0)
                    .allowsHitTesting(isHovering && !isDragged)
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
        .opacity(isDragged ? 0.35 : 1)
        .onHover { isHovering = $0 }
        .onDrag {
            session.beginDrag(.page(page.id))
            return NSItemProvider(object: page.id.uuidString as NSString)
        } preview: {
            DragPreview(url: page.source, pageIndex: page.pageIndex, color: color)
        }
        .onDrop(of: [.text], delegate: OrganizeDrop(kind: .page(page.id), session: session))
        .contextMenu {
            Button("Add a copy of this page") { session.duplicatePage(page.id) }
            Button("Remove this page", role: .destructive) { session.removePage(page.id) }
        }
        .pointerCursor()
        .help("Drag to move this page")
        .accessibilityLabel("\(page.title) of \(page.source.lastPathComponent)")
    }
}
