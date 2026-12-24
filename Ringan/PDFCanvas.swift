import SwiftUI
import AppKit
import CoreImage
import PDFKit

// MARK: - PDF canvas

/// The canvas for PDF actions that work on the whole file: one page at a time, then the original and the result on top
/// of each other once there is one.
struct PDFCanvas: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        if let item = workspace.selectedItem, item.kind == .pdf {
            PDFPageViewer(item: item).id(item.id)
        } else {
            EmptyStateView(symbol: "doc.richtext", title: "Select a PDF in the list")
        }
    }
}

private struct PDFPageViewer: View {
    let item: ImageItem
    @State private var page = 0
    @State private var pageCount: Int?
    @State private var zoomed = false
    @State private var picture: PagePicture?
    @State private var failed = false

    private struct Request: Equatable {
        let page: Int
        let result: URL?
    }

    var body: some View {
        VStack(spacing: 14) {
            if picture != nil {
                PageControls(page: $page, count: pageCount ?? 1, zoomed: $zoomed)
            }
            Group {
                if let picture {
                    PageCompare(picture: picture, zoomed: zoomed)
                } else if item.needsPassword {
                    EmptyStateView(symbol: "lock", title: "This PDF needs a password", message: "Add a copy without one.")
                } else if failed {
                    EmptyStateView(symbol: "eye.slash", title: "No preview for this file",
                                   message: "Use Quick Look (⌘Y) to see it.")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            CanvasInfoBar(item: item, extra: pageCount.map { [$0 == 1 ? "1 page" : "\($0) pages"] } ?? [])
            line
        }
        .padding(24)
        .task(id: item.url) {
            let url = item.url
            pageCount = await Task.detached(priority: .utility) { PDFDocument(url: url)?.pageCount }.value
        }
        // The page that is showing stays until the next one is drawn.
        .task(id: Request(page: page, result: resultURL(of: item))) {
            let original = item.url, result = resultURL(of: item), page = page
            let loaded = await Task.detached(priority: .userInitiated) {
                PagePicture(page: page, original: original, result: result)
            }.value
            if Task.isCancelled { return }
            if let loaded { picture = loaded }
            failed = loaded == nil
        }
    }

    /// Under the page: how to compare, or why this file was skipped or failed.
    @ViewBuilder
    private var line: some View {
        switch item.status {
        case .skipped, .failed: ProblemLine(item: item)
        case .running: EmptyView()
        case .idle: hint(picture == nil ? "" : "Run the action to compare the result with the original here.")
        case .done:
            hint(zoomed ? "Drag to compare. Scroll to move around the page."
                        : "Drag across the page to compare. Zoom in to see the difference in pictures.")
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

/// One page of the original, and the same page of the result.
private nonisolated struct PagePicture: @unchecked Sendable {
    let page: Int
    let before: CGImage
    /// nil before a run: then it's just the page.
    let after: CGImage?
    /// The spot that changed most. Zooming in goes there.
    let focus: UnitPoint
    /// How wide the page is at 200%, in points.
    let zoomedWidth: CGFloat

    init?(page: Int, original: URL, result: URL?) {
        // Sharp enough for an A4 or Letter page at 200% on a Retina screen.
        guard let before = ImagePreview.pdfPage(url: original, index: page, maxPixel: 2400) else { return nil }
        let after = result.flatMap { ImagePreview.pdfPage(url: $0, index: page, maxPixel: 2400) }
        self.page = page
        self.before = before
        self.after = after
        focus = after.map { PageDifference.focus(before, $0) } ?? UnitPoint(x: 0.5, y: 0)
        let points = PDFDocument(url: original)?.page(at: page).map { page in
            page.rotation % 180 == 0 ? page.bounds(for: .cropBox).width : page.bounds(for: .cropBox).height
        }
        zoomedWidth = min(max((points ?? 595) * 2, 1190), 2400)
    }
}

// MARK: - Page controls

/// Above the page, where videos have their Original/Result switch.
private struct PageControls: View {
    @Binding var page: Int
    let count: Int
    @Binding var zoomed: Bool

    var body: some View {
        HStack(spacing: 10) {
            if count > 1 {
                Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(page == 0)
                    .keyboardShortcut(.pageUp, modifiers: [])
                    .help("Previous page (Page Up)")
                    .accessibilityLabel("Previous page")
                Text("Page \(page + 1) of \(count)").monospacedDigit()
                Button { page += 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(page >= count - 1)
                    .keyboardShortcut(.pageDown, modifiers: [])
                    .help("Next page (Page Down)")
                    .accessibilityLabel("Next page")
                Divider().frame(height: 16)
            }
            Button { zoomed.toggle() } label: {
                Label(zoomed ? "Zoom to Fit" : "Zoom In",
                      systemImage: zoomed ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass")
            }
            .help(zoomed ? "Show the whole page (⌘−)" : "Show the page larger (⌘+)")
        }
        .fixedSize()
        .background { shortcuts }
    }

    /// ⌘+ (also ⌘=) and ⌘−.
    private var shortcuts: some View {
        ZStack {
            Button("") { zoomed = true }.keyboardShortcut("=", modifiers: .command)
            Button("") { zoomed = true }.keyboardShortcut("+", modifiers: .command)
            Button("") { zoomed = false }.keyboardShortcut("-", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

// MARK: - Before / after

/// The original page on the left of the divider and the new one on the right. When zoomed in, the divider stays where
/// it is and the page scrolls under it. Zooming in goes to the spot that changed most, which is a picture: the text
/// is the same in both.
private struct PageCompare: View {
    let picture: PagePicture
    let zoomed: Bool
    @State private var split: CGFloat = 0.5
    @State private var offset: CGFloat = 0

    private var compares: Bool { picture.after != nil }

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: picture.before.width, height: picture.before.height)
            let fit = fittedSize(for: size, in: geometry.size)
            let paper = zoomed ? CGSize(width: picture.zoomedWidth, height: picture.zoomedWidth * size.height / size.width) : fit
            let window = CGSize(width: min(paper.width, geometry.size.width), height: min(paper.height, geometry.size.height))
            let x = window.width * split

            ScrollView([.horizontal, .vertical]) {
                pages(dividerAt: offset + x)
                    .frame(width: paper.width, height: paper.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        guard compares else { return }
                        split = min(max((drag.location.x - offset) / max(window.width, 1), 0), 1)
                    })
                    .onTapGesture(count: 2) {
                        withAnimation(.smooth(duration: 0.25)) { split = 0.5 }
                    }
            }
            .scrollDisabled(!zoomed)
            .scrollIndicators(zoomed ? .automatic : .never)
            .withoutScrollEdgeEffect()
            .defaultScrollAnchor(zoomed ? anchor(of: paper, in: window) : .topLeading)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, new in offset = new }
            // A new scroll view starts at its anchor again, for every page and every result.
            .id(zoomed ? "\(picture.page)\(compares)" : "")
            .overlay(alignment: .topLeading) {
                if compares { divider(at: x, in: window) }
            }
            .frame(width: window.width, height: window.height)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 3)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .onChange(of: zoomed) { if !zoomed { offset = 0 } }
            .accessibilityElement()
            .accessibilityLabel(compares ? "Before and after comparison" : "Page \(picture.page + 1)")
            .accessibilityValue(compares ? "\(Int((1 - split) * 100)) percent of the result shown" : "")
            .accessibilityAdjustableAction { direction in
                guard compares else { return }
                split = min(max(split + (direction == .increment ? -0.1 : 0.1), 0), 1)
            }
        }
    }

    private func pages(dividerAt x: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.white
            Image(decorative: picture.before, scale: 1).resizable().interpolation(.high)
            if let after = picture.after {
                Image(decorative: after, scale: 1).resizable().interpolation(.high)
                    .background(.white)
                    .mask(alignment: .leading) {
                        HStack(spacing: 0) {
                            Color.clear.frame(width: max(0, x))
                            Color.black
                        }
                    }
            }
        }
    }

    /// The scroll position that puts the spot that changed most in the middle, or as close to it as the edges allow.
    private func anchor(of paper: CGSize, in window: CGSize) -> UnitPoint {
        func along(_ spot: CGFloat, _ paper: CGFloat, _ window: CGFloat) -> CGFloat {
            paper > window ? min(max((spot * paper - window / 2) / (paper - window), 0), 1) : 0
        }
        return UnitPoint(x: along(picture.focus.x, paper.width, window.width),
                         y: along(picture.focus.y, paper.height, window.height))
    }

    private func divider(at x: CGFloat, in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            // In the accent color, because the white line used on photos can't be seen on paper.
            Rectangle().fill(Color.accentColor)
                .frame(width: 2, height: size.height)
                .offset(x: x - 1)
            Image(systemName: "chevron.left.chevron.right")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 30, height: 30)
                .floatingSurface(in: Circle())
                .offset(x: x - 15, y: size.height / 2 - 15)
            HStack {
                label("Before")
                Spacer()
                label("After")
            }
            .padding(10)
            // At the bottom, because the top of a page is where its title is.
            .frame(width: size.width, height: size.height, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            // Not glass: text on the page would show through it.
            .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15)))
    }
}

private extension View {
    /// Since macOS 26, scrolling content is drawn under the title bar too, even when the scroll view doesn't reach it.
    @ViewBuilder
    func withoutScrollEdgeEffect() -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
    }
}

/// Where two versions of a page differ most.
private nonisolated enum PageDifference {
    static func focus(_ before: CGImage, _ after: CGImage) -> UnitPoint {
        let columns = 12, rows = 17
        let old = CIImage(cgImage: before)
        var new = CIImage(cgImage: after)
        if new.extent.size != old.extent.size {
            new = new.transformed(by: CGAffineTransform(scaleX: old.extent.width / new.extent.width,
                                                        y: old.extent.height / new.extent.height))
        }
        // The difference, made brighter, then shrunk to a small grid: each cell is the average of its part of the page.
        let grid = new
            .applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: old])
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 3])
            .applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: Double(rows) / old.extent.height,
                kCIInputAspectRatioKey: (Double(columns) / old.extent.width) / (Double(rows) / old.extent.height)
            ])
        var cells = [UInt8](repeating: 0, count: columns * rows * 4)
        CIContext(options: [.workingColorSpace: NSNull()])
            .render(grid, toBitmap: &cells, rowBytes: columns * 4,
                    bounds: CGRect(x: 0, y: 0, width: columns, height: rows), format: .RGBA8, colorSpace: nil)
        var best = (score: 0, spot: UnitPoint(x: 0.5, y: 0.5))
        for row in 0..<rows {
            for column in 0..<columns {
                let cell = (row * columns + column) * 4
                let score = cells[cell..<cell + 3].reduce(0) { $0 + Int($1) }
                if score > best.score {
                    best = (score, UnitPoint(x: (Double(column) + 0.5) / Double(columns), y: (Double(row) + 0.5) / Double(rows)))
                }
            }
        }
        return best.spot
    }
}
