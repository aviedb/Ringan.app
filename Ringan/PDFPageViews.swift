import SwiftUI
import AppKit
import PDFKit

// MARK: - Sizes shared by the page cards

/// Every PDF and page card is the same size, so a file card and its page cards line up in rows.
nonisolated enum PDFCardMetrics {
    static let width: CGFloat = 140
    static let height: CGFloat = 200
    /// The picture area inside a card.
    static let thumbnail = CGSize(width: 120, height: 150)
    static let spacing: CGFloat = 12
    static let corner: CGFloat = 12
}

// MARK: - Wrapping layout

/// Lays views out from left to right and wraps to the next line when a row is full.
/// Used so a PDF's cards open right next to it, and move down only when there is no room left.
struct WrapLayout: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Page pictures

/// Draws page pictures one at a time, off the main thread, and remembers them. Cards ask for their
/// picture only when they appear, so a 300-page PDF doesn't have to be drawn before anything shows.
actor PDFThumbnailStore {
    static let shared = PDFThumbnailStore()

    private var documents: [String: PDFDocument] = [:]
    private var images: [String: NSImage] = [:]

    func thumbnail(url: URL, pageIndex: Int) -> SendableBox<NSImage?> {
        // A saved PDF can take the name of one that was deleted, so the file's date is part of what's remembered.
        let changed = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let version = "\(url.path)@\(changed?.timeIntervalSince1970 ?? 0)"
        let key = "\(version)#\(pageIndex)"
        if let cached = images[key] { return SendableBox(value: cached) }

        let document: PDFDocument?
        if let known = documents[version] {
            document = known
        } else {
            document = PDFDocument(url: url)
            documents[version] = document
        }
        guard let page = document?.page(at: pageIndex) else { return SendableBox(value: nil) }

        // Twice the size shown, so it stays sharp on a Retina screen.
        let image = page.thumbnail(of: CGSize(width: 240, height: 300), for: .cropBox)
        if images.count > 800 { images.removeAll() }
        images[key] = image
        return SendableBox(value: image)
    }
}

/// One page of a PDF, on a white sheet. The picture loads when the view appears.
struct PDFPageThumbnail: View {
    let url: URL
    let pageIndex: Int

    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.white
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                Image(systemName: "doc.badge.ellipsis")
                    .font(.title)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: "\(url.path)#\(pageIndex)") {
            let box = await PDFThumbnailStore.shared.thumbnail(url: url, pageIndex: pageIndex)
            image = box.value
            failed = box.value == nil
        }
    }
}

// MARK: - Card look

/// The frame every PDF and page card sits in. `filled` tints the whole card (used for the file card),
/// and `highlighted` draws a heavier outline (a drop target, or a selected page).
struct PDFCardChrome<Content: View>: View {
    let color: Color
    var filled = false
    var highlighted = false
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PDFCardMetrics.corner, style: .continuous)
        content
            .padding(8)
            .frame(width: PDFCardMetrics.width, height: PDFCardMetrics.height)
            .background(shape.fill(filled ? color.opacity(0.12) : Color(nsColor: .controlBackgroundColor)))
            .overlay(shape.strokeBorder(color.opacity(filled || highlighted ? 1 : 0.55),
                                        lineWidth: highlighted ? 3 : 2))
            .contentShape(shape)
    }
}

/// The picture area of a card: a page picture with rounded corners and a hairline edge.
struct PDFCardPicture<Overlay: View>: View {
    let url: URL
    let pageIndex: Int
    var overlayAlignment: Alignment = .topTrailing
    @ViewBuilder let overlay: Overlay

    var body: some View {
        PDFPageThumbnail(url: url, pageIndex: pageIndex)
            .frame(width: PDFCardMetrics.thumbnail.width, height: PDFCardMetrics.thumbnail.height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
            .overlay(alignment: overlayAlignment) {
                overlay.padding(overlayAlignment == .center ? 0 : 5)
            }
    }
}

extension PDFCardPicture where Overlay == EmptyView {
    init(url: URL, pageIndex: Int) {
        self.init(url: url, pageIndex: pageIndex) { EmptyView() }
    }
}

/// The grey arrow in the middle of a file card. The card itself is the button: click it to show or hide its pages.
struct PDFExpandButton: View {
    let isExpanded: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Image(systemName: isExpanded ? "chevron.left" : "chevron.right")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Color.secondary)
            .frame(width: 46, height: 46)
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
    }
}

/// A small round button for a page card, such as remove or duplicate. It is the same button as the "x" in the
/// file list (`AppButtonStyle(.icon)`), so it highlights on hover, shrinks a little when pressed and shows the
/// pointing hand. The soft round backing keeps it readable on top of a white page.
struct PDFPageActionButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(AppButtonStyle(.icon))
        .background(Circle().fill(Color(nsColor: .windowBackgroundColor).opacity(0.92)))
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The dashed card that shows where a dragged file or page would end up.
struct PDFPlaceholderCard: View {
    let color: Color
    /// A faded copy of what is being dragged, so it is clear what will land here.
    var ghost: (url: URL, pageIndex: Int)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PDFCardMetrics.corner, style: .continuous)
        ZStack {
            shape.fill(color.opacity(0.10))
            if let ghost {
                PDFPageThumbnail(url: ghost.url, pageIndex: ghost.pageIndex)
                    .frame(width: PDFCardMetrics.thumbnail.width, height: PDFCardMetrics.thumbnail.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .opacity(0.4)
            }
            shape.strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
        }
        .frame(width: PDFCardMetrics.width, height: PDFCardMetrics.height)
    }
}

/// An orange note with a button that copies the install command.
struct BrewNote: View {
    let message: String
    let command: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label("\(message)  \(command)", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .textSelection(.enabled)
            Button("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .font(.callout)
    }
}
