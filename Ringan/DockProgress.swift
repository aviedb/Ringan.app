import AppKit

/// A progress bar across the bottom of the Dock icon while a batch runs, like Finder's copy progress.
@MainActor
final class DockProgress {
    static let shared = DockProgress()

    private var view: DockProgressView?

    /// Pass 0…1 to show the bar, or nil to put the plain icon back.
    func show(_ fraction: Double?) {
        let tile = NSApp.dockTile
        guard let fraction else {
            if view != nil {
                view = nil
                tile.contentView = nil
                tile.display()
            }
            return
        }
        if view == nil {
            let progressView = DockProgressView(frame: NSRect(origin: .zero, size: tile.size))
            view = progressView
            tile.contentView = progressView
        }
        view?.fraction = fraction
        tile.display()
    }
}

private final class DockProgressView: NSView {
    var fraction: Double = 0

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)

        let inset = bounds.width * 0.12
        let height = max(8, bounds.height * 0.10)
        let track = NSRect(x: inset, y: bounds.height * 0.10, width: bounds.width - inset * 2, height: height)
        let radius = height / 2

        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()

        let inner = track.insetBy(dx: 2, dy: 2)
        let filled = NSRect(x: inner.minX, y: inner.minY,
                            width: max(inner.height, inner.width * CGFloat(min(max(fraction, 0), 1))),
                            height: inner.height)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: filled, xRadius: inner.height / 2, yRadius: inner.height / 2).fill()
    }
}
