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
    case optimize, compress, toImages, merge

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optimize: return "Smart optimize"
        case .compress: return "Compress to size"
        case .toImages: return "PDF to images"
        case .merge: return "Merge & organize"
        }
    }

    var subtitle: String {
        switch self {
        case .optimize:
            return "Makes the PDF smaller without changing its pages, using lossless cleanup first, then re-compressing the pictures inside."
        case .compress:
            return "Get each PDF under a size you choose, like 2 MB."
        case .toImages:
            return "Save each page as a PNG, JPG, WebP or other image, at the resolution you choose."
        case .merge:
            return "Combine several PDFs into one. Drag covers to reorder files, expand a file to rearrange its pages, and drag pages between files."
        }
    }

    var symbol: String {
        switch self {
        case .optimize: return "wand.and.stars"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .toImages: return "photo.on.rectangle"
        case .merge: return "square.stack.3d.up"
        }
    }

    var verb: String {
        switch self {
        case .optimize: return "Optimize"
        case .compress: return "Compress"
        case .toImages: return "Export"
        case .merge: return "Merge"
        }
    }

    var suffix: String {
        switch self {
        case .optimize: return "_optimized"
        case .compress: return "_compressed"
        case .toImages: return ""
        case .merge: return "_merged"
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

// MARK: - Merge model

/// One page in the merge organizer. `source` is the PDF it actually comes from, which matters once a
/// page is dragged into another file's block, and `pageIndex` is 0-based within that source PDF.
struct MergePage: Identifiable {
    let id = UUID()
    let source: URL
    let pageIndex: Int
    var thumbnail: NSImage?
}

/// One input PDF in the merge organizer. Pages can be moved between blocks.
struct MergeBlock: Identifiable {
    let id = UUID()
    let url: URL
    var colorIndex: Int
    var pages: [MergePage]
    var isExpanded = false
    var cover: NSImage?
}

/// Holds the drag-and-drop order for the Merge & organize action.
@MainActor
final class MergeSession: ObservableObject {
    @Published var blocks: [MergeBlock] = []

    /// Distinct outline colors so each input file is easy to tell apart.
    static let palette: [Color] = [.blue, .green, .orange, .pink, .purple, .teal, .indigo, .red]

    func color(for index: Int) -> Color {
        Self.palette[index % Self.palette.count]
    }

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
        if urlsChanged { Task { await loadThumbnails() } }
    }

    private func makeBlock(url: URL, colorIndex: Int) -> MergeBlock {
        let count = MergeSession.pageCount(of: url)
        let pages = (0..<count).map { MergePage(source: url, pageIndex: $0) }
        return MergeBlock(url: url, colorIndex: colorIndex, pages: pages)
    }

    nonisolated static func pageCount(of url: URL) -> Int {
        PDFDocument(url: url)?.pageCount ?? 0
    }

    // MARK: Thumbnails

    func loadThumbnails() async {
        // Covers come from each block's own file.
        let covers = blocks.map { ($0.id, $0.url) }
        // Pages can have come from any source file, so render from the page's own source.
        let allPages = blocks.flatMap { $0.pages }

        let result = await Task.detached(priority: .utility) {
            () -> SendableBox<(covers: [UUID: NSImage], pages: [UUID: NSImage])> in
            var coverImages: [UUID: NSImage] = [:]
            var pageImages: [UUID: NSImage] = [:]

            var documents: [URL: PDFDocument] = [:]
            func document(for url: URL) -> PDFDocument? {
                if let cached = documents[url] { return cached }
                let opened = PDFDocument(url: url)
                documents[url] = opened
                return opened
            }

            for (id, url) in covers {
                if let first = document(for: url)?.page(at: 0) {
                    coverImages[id] = first.thumbnail(of: CGSize(width: 220, height: 300), for: .cropBox)
                }
            }
            for page in allPages {
                if let pdfPage = document(for: page.source)?.page(at: page.pageIndex) {
                    pageImages[page.id] = pdfPage.thumbnail(of: CGSize(width: 150, height: 200), for: .cropBox)
                }
            }
            return SendableBox(value: (coverImages, pageImages))
        }.value

        for blockIndex in blocks.indices {
            if let cover = result.value.covers[blocks[blockIndex].id] {
                blocks[blockIndex].cover = cover
            }
            for pageIndex in blocks[blockIndex].pages.indices {
                let id = blocks[blockIndex].pages[pageIndex].id
                if let image = result.value.pages[id] {
                    blocks[blockIndex].pages[pageIndex].thumbnail = image
                }
            }
        }
    }

    // MARK: Drag and drop

    enum DropTarget {
        case block(UUID)
        case page(UUID)
    }

    enum DraggedItem {
        case block(UUID)
        case page(UUID)
    }

    static func dragPayload(_ item: DraggedItem) -> String {
        switch item {
        case .block(let id): return "block:\(id.uuidString)"
        case .page(let id): return "page:\(id.uuidString)"
        }
    }

    static func parsePayload(_ string: String) -> DraggedItem? {
        let parts = string.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let id = UUID(uuidString: parts[1]) else { return nil }
        return parts[0] == "block" ? .block(id) : .page(id)
    }

    @discardableResult
    func handleDrop(_ payloads: [String], on target: DropTarget) -> Bool {
        guard let first = payloads.first, let dragged = MergeSession.parsePayload(first) else { return false }
        switch dragged {
        case .block(let id): moveBlock(id, to: target)
        case .page(let id): movePage(id, to: target)
        }
        return true
    }

    private func moveBlock(_ id: UUID, to target: DropTarget) {
        // Dropping a file onto itself (or onto one of its own pages) must not move it.
        if case .block(let targetID) = target, targetID == id { return }
        guard let from = blocks.firstIndex(where: { $0.id == id }) else { return }

        let destination = targetIndex(for: target)
        // A page target inside this same block would report its own index; treat that as no-op too.
        if from == destination { return }

        let block = blocks.remove(at: from)
        let index = min(max(0, destination), blocks.count)
        blocks.insert(block, at: index)
    }

    private func movePage(_ id: UUID, to target: DropTarget) {
        guard let sourceBlockIndex = blocks.firstIndex(where: { $0.pages.contains { $0.id == id } }),
              let sourcePageIndex = blocks[sourceBlockIndex].pages.firstIndex(where: { $0.id == id }) else { return }

        switch target {
        case .block(let blockID):
            guard let destinationBlock = blocks.firstIndex(where: { $0.id == blockID }) else { return }
            // Dropping a page onto its own file's cover means "move to the end of this file".
            let page = blocks[sourceBlockIndex].pages.remove(at: sourcePageIndex)
            blocks[destinationBlock].pages.append(page)
            blocks[destinationBlock].isExpanded = true

        case .page(let targetPageID):
            if targetPageID == id { return }
            guard let destinationBlock = blocks.firstIndex(where: { $0.pages.contains { $0.id == targetPageID } }),
                  let destinationPage = blocks[destinationBlock].pages.firstIndex(where: { $0.id == targetPageID }) else { return }

            let page = blocks[sourceBlockIndex].pages.remove(at: sourcePageIndex)
            // The removal shifted later pages in the same file down by one, so account for that.
            var insertAt = destinationPage
            if sourceBlockIndex == destinationBlock && sourcePageIndex < destinationPage {
                insertAt -= 1
            }
            blocks[destinationBlock].pages.insert(page, at: min(max(0, insertAt), blocks[destinationBlock].pages.count))
        }
    }

    private func targetIndex(for target: DropTarget) -> Int {
        switch target {
        case .block(let id): return blocks.firstIndex(where: { $0.id == id }) ?? blocks.count
        case .page(let id):
            return blocks.firstIndex(where: { $0.pages.contains { $0.id == id } }) ?? blocks.count
        }
    }
}
