import Foundation
import AppKit
import Combine
import PDFKit
import SwiftUI

// MARK: - Kinds of media

nonisolated enum MediaKind: String {
    case image
    case video
    case pdf
}

// MARK: - PDF actions

nonisolated enum PDFAction: String, CaseIterable, Identifiable {
    case optimize, compress, toImages, organize

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optimize: return "Smart optimize"
        case .compress: return "Compress to size"
        case .toImages: return "PDF to images"
        case .organize: return "Organize"
        }
    }

    var subtitle: String {
        switch self {
        case .optimize:
            return "Make PDFs smaller without changing their pages."
        case .compress:
            return "Get each PDF under a size you choose, like 2\u{00A0}MB."
        case .toImages:
            return "Save the pages you pick as PNG, JPG, WebP and more."
        case .organize:
            return "Reorder, remove or duplicate pages, and merge PDFs into one."
        }
    }

    var symbol: String {
        switch self {
        case .optimize: return "wand.and.stars"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .toImages: return "photo.on.rectangle"
        case .organize: return "square.stack.3d.up"
        }
    }

    var verb: String {
        switch self {
        case .optimize: return "Optimize"
        case .compress: return "Compress"
        case .toImages: return "Export"
        case .organize: return "Create"
        }
    }

    var suffix: String {
        switch self {
        case .optimize: return "_optimized"
        case .compress: return "_compressed"
        case .toImages: return ""
        case .organize: return "_merged"
        }
    }
}

// MARK: - PDF settings

nonisolated struct PDFOptimizeSettings: Codable {
    /// PDFs only have two strengths; a saved `.custom` from an older build falls back to Balanced.
    var level: OptimizeLevel = .balanced

    var effectiveLevel: OptimizeLevel { level == .custom ? .balanced : level }

    var stripMetadata = true
}

/// How pages of different sizes end up in an organized PDF.
nonisolated enum OrganizePageSize: String, Codable, CaseIterable, Identifiable {
    /// Every page keeps the size it had in its own file.
    case original
    /// Every page is scaled, keeping its proportions, so all pages share one width.
    case sameWidth

    var id: String { rawValue }
}

/// Which page sets the shared width when pages are scaled to the same width.
nonisolated enum OrganizeWidthReference: String, Codable, CaseIterable, Identifiable {
    case firstPage, widest, narrowest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .firstPage: return "First page"
        case .widest: return "Widest page"
        case .narrowest: return "Narrowest page"
        }
    }
}

nonisolated struct PDFOrganizeSettings: Codable {
    var pageSize: OrganizePageSize = .original
    var widthReference: OrganizeWidthReference = .firstPage
}

nonisolated struct PDFCompressSettings: Codable {
    var amount: Double = 2
    var unit: SizeUnit = .mb
    var stripMetadata = true

    var targetBytes: Int64 {
        guard amount.isFinite, amount > 0 else { return 0 }
        return Int64(amount * Double(unit.bytes))
    }
}

nonisolated struct PDFToImagesSettings: Codable {
    var format = ConvertSettings(target: "png", useOther: false, otherExtension: "", quality: 90)
    /// Pixels per inch when rendering the pages.
    var dpi: Double = 150

    var resolvedExtension: String { format.resolvedExtension }
}

// MARK: - Page selection (PDF to images)

/// One PDF in the "PDF to images" page picker. Page numbers here are 0-based.
struct PageSelectionFile: Identifiable {
    let id = UUID()
    let url: URL
    let pageCount: Int
    let needsPassword: Bool
    var selected: Set<Int>
    var isExpanded: Bool
    /// The page clicked last, so Shift-click can select a whole range.
    var anchor: Int?
}

/// Which pages of each PDF get turned into images. By default every page is selected.
@MainActor
final class PageSelectionSession: ObservableObject {
    @Published private(set) var files: [PageSelectionFile] = []

    /// Adds new PDFs (all pages selected) and drops the ones taken out of the window,
    /// keeping the choices made for the files that stay.
    func sync(with urls: [URL]) {
        let wanted = Set(urls)
        var result = files.filter { wanted.contains($0.url) }
        let existing = Set(result.map { $0.url })
        for url in urls where !existing.contains(url) {
            let count = MergeSession.pageCount(of: url)
            // A single file opens straight away, so its pages are right there.
            result.append(PageSelectionFile(url: url, pageCount: count, needsPassword: PDFLock.isLocked(url),
                                            selected: Set(0..<count),
                                            isExpanded: urls.count == 1))
        }
        result.sort { (urls.firstIndex(of: $0.url) ?? 0) < (urls.firstIndex(of: $1.url) ?? 0) }
        guard result.map({ $0.url }) != files.map({ $0.url }) else { return }
        files = result
    }

    /// Puts back an earlier choice of pages (Revert).
    func restore(_ saved: [PageSelectionFile]) {
        files = saved
    }

    var totalPages: Int { files.reduce(0) { $0 + $1.pageCount } }
    var totalSelected: Int { files.reduce(0) { $0 + $1.selected.count } }

    /// The 1-based pages to export for a file, or nil when every page is selected.
    func exportPages(for url: URL) -> [Int]? {
        guard let file = files.first(where: { $0.url == url }) else { return nil }
        if file.selected.count == file.pageCount { return nil }
        return file.selected.sorted().map { $0 + 1 }
    }

    func toggleExpanded(_ id: UUID) {
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy(duration: 0.2)) { files[index].isExpanded.toggle() }
    }

    var allExpanded: Bool { !files.isEmpty && files.allSatisfy { $0.isExpanded } }

    /// Shows or hides the pages of every file at once.
    func setAllExpanded(_ expanded: Bool) {
        withAnimation(.snappy(duration: 0.2)) {
            for index in files.indices { files[index].isExpanded = expanded }
        }
    }

    /// Clicks a page. With `extendingRange` (Shift held), every page between the last click and this one
    /// is switched on or off, the same way the last-clicked page was.
    func toggle(page: Int, in id: UUID, extendingRange: Bool) {
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        var file = files[index]
        if extendingRange, let anchor = file.anchor {
            let range = min(anchor, page)...max(anchor, page)
            if file.selected.contains(anchor) {
                file.selected.formUnion(range)
            } else {
                file.selected.subtract(range)
            }
        } else {
            if file.selected.contains(page) {
                file.selected.remove(page)
            } else {
                file.selected.insert(page)
            }
            file.anchor = page
        }
        files[index] = file
    }

    /// Selects the pages that match `rule` (a 0-based page number). Pass a file to change only that one.
    func select(in id: UUID? = nil, where rule: (Int) -> Bool) {
        for index in files.indices where id == nil || files[index].id == id {
            files[index].selected = Set((0..<files[index].pageCount).filter(rule))
            files[index].anchor = nil
        }
    }

    func selectAll(in id: UUID? = nil) { select(in: id) { _ in true } }
    func selectNone(in id: UUID? = nil) { select(in: id) { _ in false } }
    /// Pages 1, 3, 5… (page 1 is number 0 here).
    func selectOdd(in id: UUID? = nil) { select(in: id) { $0 % 2 == 0 } }
    func selectEven(in id: UUID? = nil) { select(in: id) { $0 % 2 == 1 } }
}

// MARK: - Organize model

/// One page in the organizer. `source` is the PDF it actually comes from, which matters once a
/// page is dragged into another file's block, and `pageIndex` is 0-based within that source PDF.
struct MergePage: Identifiable {
    let id = UUID()
    let source: URL
    let pageIndex: Int
    /// nil for the page itself. 1 for the first copy of it, 2 for the second, and so on.
    var copyNumber: Int? = nil

    /// "Page 7", "Copy of Page 7", "Copy #2 of Page 7"…
    var title: String {
        let base = "Page \(pageIndex + 1)"
        guard let number = copyNumber else { return base }
        return number == 1 ? "Copy of \(base)" : "Copy #\(number) of \(base)"
    }
}

/// One input PDF in the organizer. Pages can be moved between blocks.
struct MergeBlock: Identifiable {
    let id = UUID()
    let url: URL
    var colorIndex: Int
    var pages: [MergePage]
    /// How many pages the file itself has.
    let pageCount: Int
    /// It can't be merged until it's replaced by a copy without a password.
    let needsPassword: Bool
    var isExpanded = false

    /// Every page of the file once, in its own order.
    var isWhole: Bool {
        pages.map(\.pageIndex) == Array(0..<pageCount) && pages.allSatisfy { $0.source == url }
    }
}

/// Holds the file and page order for the Organize action, and what is happening during a drag.
@MainActor
final class MergeSession: ObservableObject {
    @Published var blocks: [MergeBlock] = []
    @Published private(set) var drag: Drag?
    /// Earlier arrangements, the last one at the end, for Undo.
    @Published private var history: [[MergeBlock]] = []

    /// Distinct outline colors so each input file is easy to tell apart.
    static let palette: [Color] = [.blue, .green, .orange, .pink, .purple, .teal, .indigo, .red]

    func color(for index: Int) -> Color {
        Self.palette[index % Self.palette.count]
    }

    var totalPages: Int { blocks.reduce(0) { $0 + $1.pages.count } }

    /// Adds files that aren't in the session yet and removes any that were taken out of the window,
    /// keeping the user's ordering and page arrangement for files that stay.
    func sync(with urls: [URL]) {
        let wanted = Set(urls)
        var result = blocks.filter { wanted.contains($0.url) }
        let existing = Set(result.map { $0.url })
        for url in urls where !existing.contains(url) {
            result.append(makeBlock(url: url, colorIndex: result.count))
        }
        // Reassign by position so every remaining file still has its own outline color.
        for index in result.indices { result[index].colorIndex = index }

        let urlsChanged = result.map { $0.url } != blocks.map { $0.url }
        let colorsChanged = result.map { $0.colorIndex } != blocks.map { $0.colorIndex }
        guard urlsChanged || colorsChanged else { return }
        blocks = result
        history = []          // an earlier arrangement would bring back files that are gone, or lose new ones
    }

    /// Back to the files in the order they were added, with every page in its own file.
    func reset(with urls: [URL]) {
        finishDrag()
        let earlier = history + [blocks]
        withAnimation(.snappy(duration: 0.2)) {
            blocks = []
            sync(with: urls)
        }
        history = earlier
    }

    /// Every file is there once, whole and in the order of `urls`.
    func isUntouched(_ urls: [URL]) -> Bool { blocks.map(\.url) == urls && blocks.allSatisfy(\.isWhole) }

    // MARK: Undo

    var canUndo: Bool { !history.isEmpty && drag == nil }

    /// Takes back the last move, copy or removal. Which files are open stays as it is.
    func undo() {
        guard canUndo, var earlier = history.popLast() else { return }
        let open = Set(blocks.filter(\.isExpanded).map(\.url))
        for index in earlier.indices { earlier[index].isExpanded = open.contains(earlier[index].url) }
        withAnimation(.snappy(duration: 0.2)) { blocks = earlier }
    }

    /// Called right before every change to the files or pages.
    private func remember() {
        history.append(blocks)
        if history.count > 100 { history.removeFirst() }
    }

    private func makeBlock(url: URL, colorIndex: Int) -> MergeBlock {
        let count = MergeSession.pageCount(of: url)
        let pages = (0..<count).map { MergePage(source: url, pageIndex: $0) }
        return MergeBlock(url: url, colorIndex: colorIndex, pages: pages, pageCount: count,
                          needsPassword: PDFLock.isLocked(url))
    }

    /// 0 for a PDF that can't be read, or not without its password.
    nonisolated static func pageCount(of url: URL) -> Int {
        guard let document = PDFDocument(url: url), !document.isLocked else { return 0 }
        return document.pageCount
    }

    func toggleExpanded(_ id: UUID) {
        guard let index = blocks.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy(duration: 0.2)) { blocks[index].isExpanded.toggle() }
    }

    var allExpanded: Bool { !blocks.isEmpty && blocks.allSatisfy { $0.isExpanded } }

    /// Shows or hides the pages of every file at once.
    func setAllExpanded(_ expanded: Bool) {
        withAnimation(.snappy(duration: 0.2)) {
            for index in blocks.indices { blocks[index].isExpanded = expanded }
        }
    }

    // MARK: Moving without dragging (context menu, keyboard, VoiceOver)

    /// Moves a file one place earlier (-1) or later (+1).
    func moveBlock(_ id: UUID, by step: Int) {
        guard let from = blocks.firstIndex(where: { $0.id == id }) else { return }
        let to = from + step
        guard blocks.indices.contains(to) else { return }
        remember()
        withAnimation(.snappy(duration: 0.2)) { blocks.swapAt(from, to) }
    }

    func canMoveBlock(_ id: UUID, by step: Int) -> Bool {
        guard let from = blocks.firstIndex(where: { $0.id == id }) else { return false }
        return blocks.indices.contains(from + step)
    }

    /// Moves a page one place earlier (-1) or later (+1) within its file.
    func movePage(_ id: UUID, by step: Int) {
        guard let blockIndex = blocks.firstIndex(where: { $0.pages.contains { $0.id == id } }),
              let from = blocks[blockIndex].pages.firstIndex(where: { $0.id == id }) else { return }
        let to = from + step
        guard blocks[blockIndex].pages.indices.contains(to) else { return }
        remember()
        withAnimation(.snappy(duration: 0.2)) { blocks[blockIndex].pages.swapAt(from, to) }
    }

    func canMovePage(_ id: UUID, by step: Int) -> Bool {
        guard let block = blocks.first(where: { $0.pages.contains { $0.id == id } }),
              let from = block.pages.firstIndex(where: { $0.id == id }) else { return false }
        return block.pages.indices.contains(from + step)
    }

    /// Moves a page to the end of another file.
    func movePage(_ id: UUID, toEndOf blockID: UUID) {
        guard let sourceBlock = blocks.firstIndex(where: { $0.pages.contains { $0.id == id } }),
              let sourcePage = blocks[sourceBlock].pages.firstIndex(where: { $0.id == id }),
              let destination = blocks.firstIndex(where: { $0.id == blockID }),
              destination != sourceBlock else { return }
        remember()
        withAnimation(.snappy(duration: 0.2)) {
            let page = blocks[sourceBlock].pages.remove(at: sourcePage)
            blocks[destination].pages.append(page)
        }
    }

    /// The outline color of the file a page originally came from. It stays with the page when the page
    /// is moved into another file, so you can always tell where it started.
    func originColor(of page: MergePage, in block: MergeBlock) -> Color {
        if let origin = blocks.first(where: { $0.url == page.source }) {
            return color(for: origin.colorIndex)
        }
        return color(for: block.colorIndex)
    }

    /// Takes a page out of the new PDF (the original file is not touched).
    func removePage(_ id: UUID) {
        guard let blockIndex = blocks.firstIndex(where: { $0.pages.contains { $0.id == id } }),
              let pageIndex = blocks[blockIndex].pages.firstIndex(where: { $0.id == id }) else { return }
        remember()
        withAnimation(.snappy(duration: 0.2)) {
            _ = blocks[blockIndex].pages.remove(at: pageIndex)
        }
    }

    /// Adds a copy of a page right after it. Copies are numbered per original page, whether the page being
    /// duplicated is the original or one of its copies: "Copy of Page 7", then "Copy #2 of Page 7", and so on.
    func duplicatePage(_ id: UUID) {
        guard let blockIndex = blocks.firstIndex(where: { $0.pages.contains { $0.id == id } }),
              let pageIndex = blocks[blockIndex].pages.firstIndex(where: { $0.id == id }) else { return }
        let page = blocks[blockIndex].pages[pageIndex]

        // The highest number used so far for this page, in any file (the page itself counts as 0).
        let highest = blocks
            .flatMap { $0.pages }
            .filter { $0.source == page.source && $0.pageIndex == page.pageIndex }
            .map { $0.copyNumber ?? 0 }
            .max() ?? 0

        remember()
        let copy = MergePage(source: page.source, pageIndex: page.pageIndex, copyNumber: highest + 1)
        withAnimation(.snappy(duration: 0.2)) {
            blocks[blockIndex].pages.insert(copy, at: pageIndex + 1)
        }
    }

    // MARK: Drag and drop

    enum Item: Equatable {
        case block(UUID)
        case page(UUID)
    }

    /// Where the dragged item would end up if it were dropped now. Positions are counted with the dragged
    /// item already lifted out, so the list keeps the same number of cards while dragging: the dragged card
    /// becomes the placeholder, which starts in its own spot and moves with the pointer.
    enum Landing: Equatable {
        /// Between files: this position among the other files (0 to their number).
        case block(Int)
        /// Inside a file: this position among its other pages (0 to their number).
        case page(UUID, Int)
    }

    struct Drag: Equatable {
        var item: Item
        var landing: Landing?
    }

    private var dragWatch: Task<Void, Never>?

    func beginDrag(_ item: Item) {
        drag = Drag(item: item, landing: nil)
        watchForDragEnd()
    }

    /// Moves the placeholder. Does nothing when it is already there, so dragging stays smooth.
    func hover(_ landing: Landing?) {
        guard var current = drag, current.landing != landing else { return }
        current.landing = landing
        withAnimation(.snappy(duration: 0.18)) { drag = current }
    }

    func finishDrag() {
        dragWatch?.cancel()
        dragWatch = nil
        guard drag != nil else { return }
        withAnimation(.snappy(duration: 0.18)) { drag = nil }
    }

    /// Drops the item where the placeholder is. Returns false when there is nowhere to drop it.
    @discardableResult
    func commitDrag() -> Bool {
        defer { finishDrag() }
        guard let drag, let landing = drag.landing else { return false }
        remember()
        withAnimation(.snappy(duration: 0.22)) { apply(drag.item, at: landing) }
        return true
    }

    /// A drag that is let go outside any drop spot tells us nothing, so watch the mouse button instead.
    private func watchForDragEnd() {
        dragWatch?.cancel()
        dragWatch = Task { [weak self] in
            // The button is down while a drag is going on. Give the drag a moment to start first.
            try? await Task.sleep(nanoseconds: 300_000_000)
            while !Task.isCancelled {
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    // Let a drop that is about to arrive finish first.
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    if !Task.isCancelled { self?.finishDrag() }
                    return
                }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }

    /// What the placeholder shows: a faded copy of the dragged item, in the color of the file it would land in.
    var placeholderGhost: (url: URL, pageIndex: Int, color: Color)? {
        guard let drag else { return nil }
        switch drag.item {
        case .block(let id):
            guard let block = blocks.first(where: { $0.id == id }) else { return nil }
            return (block.url, 0, color(for: block.colorIndex))
        case .page(let id):
            for block in blocks {
                guard let page = block.pages.first(where: { $0.id == id }) else { continue }
                // The placeholder wears the page's own (original) color, like the card that will land there.
                return (page.source, page.pageIndex, originColor(of: page, in: block))
            }
            return nil
        }
    }

    // MARK: Where would it land?

    /// The files other than the one being dragged.
    private func blocksWithoutDragged() -> [MergeBlock] {
        guard case .block(let id)? = drag?.item else { return blocks }
        return blocks.filter { $0.id != id }
    }

    /// A file's pages other than the one being dragged.
    private func pagesWithoutDragged(_ block: MergeBlock) -> [MergePage] {
        guard case .page(let id)? = drag?.item else { return block.pages }
        return block.pages.filter { $0.id != id }
    }

    /// Where the dragged item started, in the same counting as `Landing`.
    private var home: Landing? {
        guard let drag else { return nil }
        switch drag.item {
        case .block(let id):
            return blocks.firstIndex(where: { $0.id == id }).map { .block($0) }
        case .page(let id):
            guard let block = blocks.first(where: { $0.pages.contains { $0.id == id } }),
                  let index = block.pages.firstIndex(where: { $0.id == id }) else { return nil }
            return .page(block.id, index)
        }
    }

    /// Where the placeholder is drawn: where the item would land, or its own spot while it would land nowhere
    /// visible (outside any card, or on a file whose pages are hidden).
    var placeholderSlot: Landing? {
        guard drag != nil else { return nil }
        if let landing = drag?.landing {
            switch landing {
            case .block:
                return landing
            case .page(let id, _):
                if blocks.first(where: { $0.id == id })?.isExpanded == true { return landing }
            }
        }
        return home
    }

    /// nil when the item would end up exactly where it started.
    private func unlessHome(_ landing: Landing) -> Landing? {
        landing == home ? nil : landing
    }

    /// A file or page dragged over a file's card.
    /// `firstHalf` is true while the pointer is over the left half of the card.
    func landing(overBlock id: UUID, firstHalf: Bool) -> Landing? {
        guard let drag else { return nil }
        let others = blocksWithoutDragged()
        guard let target = others.firstIndex(where: { $0.id == id }) else { return nil }
        switch drag.item {
        case .block:
            return unlessHome(.block(firstHalf ? target : target + 1))
        case .page:
            // A page dropped on a file's card goes to the end of that file.
            return unlessHome(.page(id, pagesWithoutDragged(others[target]).count))
        }
    }

    /// A file or page dragged over a page card.
    func landing(overPage id: UUID, firstHalf: Bool) -> Landing? {
        guard let drag else { return nil }
        let others = blocksWithoutDragged()
        guard let blockIndex = others.firstIndex(where: { $0.pages.contains { $0.id == id } }) else { return nil }
        switch drag.item {
        case .block:
            // A page card belongs to a file, so dropping on it means "after that file".
            return unlessHome(.block(blockIndex + 1))
        case .page(let draggedID):
            if draggedID == id { return nil }
            let pages = pagesWithoutDragged(others[blockIndex])
            guard let pageIndex = pages.firstIndex(where: { $0.id == id }) else { return nil }
            return unlessHome(.page(others[blockIndex].id, firstHalf ? pageIndex : pageIndex + 1))
        }
    }

    private func apply(_ item: Item, at landing: Landing) {
        switch (item, landing) {
        case (.block(let id), .block(let index)):
            guard let from = blocks.firstIndex(where: { $0.id == id }) else { return }
            let block = blocks.remove(at: from)
            blocks.insert(block, at: min(max(0, index), blocks.count))

        case (.page(let id), .page(let blockID, let index)):
            guard let sourceBlock = blocks.firstIndex(where: { $0.pages.contains { $0.id == id } }),
                  let sourcePage = blocks[sourceBlock].pages.firstIndex(where: { $0.id == id }) else { return }
            let page = blocks[sourceBlock].pages.remove(at: sourcePage)
            guard let destinationBlock = blocks.firstIndex(where: { $0.id == blockID }) else {
                blocks[sourceBlock].pages.insert(page, at: sourcePage)
                return
            }
            let destination = min(max(0, index), blocks[destinationBlock].pages.count)
            blocks[destinationBlock].pages.insert(page, at: destination)
            blocks[destinationBlock].isExpanded = true

        default:
            break
        }
    }
}
