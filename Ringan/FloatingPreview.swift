import SwiftUI
import AppKit
import Combine

// MARK: - What a card can say

nonisolated enum PreviewOutcome {
    /// The file was written. `detail` is a short note such as "JPEG quality capped at 85".
    case saved(inBytes: Int64, outBytes: Int64, detail: String, reveal: URL?)
    /// Nothing was changed (already optimal, nothing to do).
    case unchanged(String)
    case failed(String)
}

struct PreviewItem: Identifiable {
    enum State {
        case working
        /// `detail` is a note such as "JPEG quality capped at 85", shown as the card's tooltip.
        case saved(inBytes: Int64, outBytes: Int64, detail: String?)
        case neutral(String)
        case failed(String)
    }

    let id: UUID
    var name: String
    var thumbnail: NSImage?
    var state: State
    var reveal: URL?
    /// What the card says while it works, such as "Optimizing…" or "Compressing…".
    var workingTitle: String = "Optimizing…"
    /// 0...1 for long jobs (video). nil shows no bar.
    var progress: Double? = nil
}

// MARK: - The floating preview

/// A small stack of cards in the bottom-right corner of the screen. A card appears with
/// "Optimizing…" the moment a file starts, then turns into the result and fades away.
/// The panel never takes focus, so it doesn't interrupt what you're doing.
@MainActor
final class FloatingPreview: ObservableObject {
    static let shared = FloatingPreview()

    enum Metrics {
        static let cardWidth: CGFloat = 360
        static let cardHeight: CGFloat = 84
        static let spacing: CGFloat = 8
        static let margin: CGFloat = 14      // room around the cards for their shadow
        static let maxVisible = 4
    }

    @Published private(set) var items: [PreviewItem] = []
    /// Turned off in Settings.
    var isEnabled = true

    private var panel: NSPanel?
    private var cancellables = Set<AnyCancellable>()
    private var dismissTokens: [UUID: Int] = [:]

    private init() {
        $items
            .sink { [weak self] _ in
                Task { @MainActor in self?.layoutPanel() }
            }
            .store(in: &cancellables)
    }

    // MARK: Showing and updating cards

    /// Shows an "Optimizing…" card. Returns an id to finish it with.
    @discardableResult
    func begin(url: URL?,
               name: String,
               title: String = "Optimizing…",
               isVideo: Bool = false,
               force: Bool = false) -> UUID {
        let id = UUID()
        guard isEnabled || force else { return id }

        items.append(PreviewItem(id: id, name: name, thumbnail: nil, state: .working, reveal: nil,
                                 workingTitle: title))
        if items.count > Metrics.maxVisible {
            items.removeFirst(items.count - Metrics.maxVisible)
        }
        if let url { loadThumbnail(for: id, url: url, isVideo: isVideo) }
        return id
    }

    /// Fills the progress bar on a card that is still working.
    func setProgress(_ id: UUID, _ fraction: Double) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .working = items[index].state else { return }
        items[index].progress = min(1, max(0, fraction))
    }

    func finish(_ id: UUID, _ outcome: PreviewOutcome) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].progress = nil
        let seconds: TimeInterval

        switch outcome {
        case .saved(let inBytes, let outBytes, let detail, let reveal):
            items[index].state = .saved(inBytes: inBytes, outBytes: outBytes, detail: detail.isEmpty ? nil : detail)
            items[index].reveal = reveal
            seconds = 6

        case .unchanged(let message):
            items[index].state = .neutral(message)
            seconds = 4

        case .failed(let message):
            items[index].state = .failed(message)
            seconds = 8
        }
        scheduleDismiss(id, after: seconds)
    }

    func dismiss(_ id: UUID) {
        dismissTokens[id] = nil
        items.removeAll { $0.id == id }
    }

    func reveal(_ item: PreviewItem) {
        if let url = item.reveal {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        dismiss(item.id)
    }

    /// "Try it" button in Settings.
    func demo() {
        let id = begin(url: nil, name: "Example photo.jpg", force: true)
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            finish(id, .saved(inBytes: 2_400_000, outBytes: 780_000, detail: "JPEG quality capped at 85", reveal: nil))
        }
    }

    // MARK: Helpers

    private func scheduleDismiss(_ id: UUID, after seconds: TimeInterval) {
        let token = (dismissTokens[id] ?? 0) + 1
        dismissTokens[id] = token
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard dismissTokens[id] == token else { return }
            dismiss(id)
        }
    }

    private func loadThumbnail(for id: UUID, url: URL, isVideo: Bool) {
        Task {
            var image: CGImage?
            if isVideo {
                // A frame a little way in, through ffmpeg (ImageIO can't read most video formats).
                if let ffmpeg = ExternalTool.ffmpeg {
                    image = await FrameGrabber.frame(url: url, at: 1, maxWidth: 160, ffmpeg: ffmpeg)
                    if image == nil {
                        image = await FrameGrabber.frame(url: url, at: 0, maxWidth: 160, ffmpeg: ffmpeg)
                    }
                }
            } else {
                let box = await Task.detached(priority: .utility) {
                    SendableBox(value: ImagePreview.cgImage(url: url, maxPixel: 160)
                        ?? ImagePreview.pdfFirstPage(url: url, maxPixel: 160))
                }.value
                image = box.value
            }
            guard let image, let index = items.firstIndex(where: { $0.id == id }) else { return }
            items[index].thumbnail = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
    }

    // MARK: The panel

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false                 // the cards draw their own shadow
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: FloatingPreviewView(center: self))
        return panel
    }

    /// Sizes the panel to exactly fit the cards and pins it to the bottom-right of the screen the
    /// mouse is on, above the Dock. Because it fits the cards, it never blocks clicks elsewhere.
    private func layoutPanel() {
        guard !items.isEmpty else {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let count = CGFloat(items.count)
        let width = Metrics.cardWidth + Metrics.margin * 2
        let height = count * Metrics.cardHeight + (count - 1) * Metrics.spacing + Metrics.margin * 2

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }

        let frame = NSRect(x: visible.maxX - width, y: visible.minY, width: width, height: height)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }
}

// MARK: - Views

struct FloatingPreviewView: View {
    @ObservedObject var center: FloatingPreview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: FloatingPreview.Metrics.spacing) {
            ForEach(center.items) { item in
                PreviewCard(item: item,
                            onClose: { center.dismiss(item.id) },
                            onOpen: { center.reveal(item) })
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(FloatingPreview.Metrics.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.easeOut(duration: 0.2), value: center.items.map { $0.id })
    }
}

/// One result card: a thumbnail with a status badge, the outcome in large type ("48.2 MB → 6.1 MB"),
/// and below it how much smaller and the file name. Two type sizes: .title3 for the outcome, .body for the rest.
/// Clicking it shows the file in Finder; hovering shows a close button.
struct PreviewCard: View {
    let item: PreviewItem
    let onClose: () -> Void
    let onOpen: () -> Void
    @State private var hovering = false

    private static let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(firstLine)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(isFailed ? .tail : .middle)    // file names keep their extension
                if case .working = item.state, let progress = item.progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .padding(.top, 4)
                } else if let secondLine {
                    Text(secondLine)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: FloatingPreview.Metrics.cardWidth,
               height: FloatingPreview.Metrics.cardHeight,
               alignment: .leading)
        .floatingSurface(in: Self.shape)
        // The badge sits over the glass, not in it: in dark mode Liquid Glass turns colored symbols
        // drawn on it white. Placed at the thumbnail's bottom-right corner (thumbnail: 52 pt, 14 pt in).
        .overlay(alignment: .topLeading) {
            badge
                .frame(width: 57, height: 57, alignment: .bottomTrailing)
                .padding(.leading, 14)
                .padding(.top, (FloatingPreview.Metrics.cardHeight - 52) / 2)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(.thinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(8)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
        }
        .contentShape(Self.shape)
        .onHover { hovering = $0 }
        .pointerCursor(item.reveal != nil)
        .onTapGesture(perform: onOpen)
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([headline, firstLine, secondLine].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAction(named: "Show in Finder", onOpen)
        .accessibilityAction(named: "Dismiss", onClose)
    }

    // MARK: Pieces

    private var thumbnail: some View {
        Group {
            if let image = item.thumbnail {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color.primary.opacity(0.10)
                    Image(systemName: "doc")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.primary.opacity(0.6))
                }
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .accessibilityHidden(true)
    }

    /// ✓ saved, ! failed, – nothing to do. Nothing while working: the headline says it.
    /// Always drawn in light mode, so it looks the same on a light or dark card.
    @ViewBuilder
    private var badge: some View {
        if let (symbol, tint) = badgeSymbol {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, tint)
                .background(Circle().fill(.white).padding(2))
                .environment(\.colorScheme, .light)
        }
    }

    private var badgeSymbol: (String, Color)? {
        switch item.state {
        case .working: return nil
        case .saved: return ("checkmark.circle.fill", .green)
        case .neutral: return ("minus.circle.fill", .gray)
        case .failed: return ("exclamationmark.circle.fill", .orange)
        }
    }

    // MARK: Text

    private var isFailed: Bool {
        if case .failed = item.state { return true }
        return false
    }

    /// Large line: what happened, as numbers where there are some.
    private var headline: String {
        switch item.state {
        case .working:
            guard let progress = item.progress else { return item.workingTitle }
            let base = item.workingTitle.hasSuffix("…") ? String(item.workingTitle.dropLast()) : item.workingTitle
            return "\(base) \(Int((progress * 100).rounded()))%"
        case .saved(let inBytes, let outBytes, _):
            return inBytes > 0 ? "\(formatBytes(inBytes)) → \(formatBytes(outBytes))" : formatBytes(outBytes)
        case .neutral(let message):
            return message
        case .failed:
            return "Couldn't finish"
        }
    }

    /// First small line: how much smaller when saved, the reason when it failed, otherwise the file name.
    private var firstLine: String {
        switch item.state {
        case .saved(let inBytes, let outBytes, _):
            guard inBytes > 0 else { return "Saved" }
            let percent = Int((Double(abs(inBytes - outBytes)) / Double(inBytes) * 100).rounded())
            if percent == 0 { return "Same size" }
            return outBytes < inBytes ? "\(percent)% smaller" : "\(percent)% larger"
        case .failed(let message):
            return message
        case .working, .neutral:
            return item.name
        }
    }

    /// Second small line: the file name, when the first line didn't already show it.
    private var secondLine: String? {
        switch item.state {
        case .saved, .failed: return item.name
        case .working, .neutral: return nil
        }
    }

    private var tooltip: String {
        var lines: [String] = []
        switch item.state {
        case .saved(_, _, let detail): if let detail { lines.append(detail) }
        case .failed(let message): lines.append(message)
        default: break
        }
        if item.reveal != nil { lines.append("Click to show in Finder") }
        return lines.joined(separator: "\n")
    }
}
