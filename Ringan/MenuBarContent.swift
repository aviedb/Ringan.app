import SwiftUI
import AppKit

// MARK: - The menu bar icon

/// The Ringan icon in the menu bar. Clicking it shows a small panel with folder-watching status and recent
/// activity. Dropping files on it works too: images are optimized right away into copies next to them, anything else (or
/// anything dropped while holding ⌥) opens in the main window.
@MainActor
final class StatusItemController: NSObject, NSWindowDelegate, NSDraggingDestination {
    static let shared = StatusItemController()

    private var item: NSStatusItem?
    private let popover = NSPopover()

    /// Shows or hides the icon to match the "Show the icon in the menu bar" setting.
    func update() {
        let show = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true
        if show, item == nil {
            create()
        } else if !show, let existing = item {
            popover.performClose(nil)
            NSStatusBar.system.removeStatusItem(existing)
            item = nil
        }
    }

    private func create() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: "Ringan")
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.toolTip = "Ringan. Drop images here to get smaller copies next to them, or hold ⌥ to open them in Ringan."
            // The status bar window passes drags on to its delegate.
            button.window?.registerForDraggedTypes([.fileURL])
            button.window?.delegate = self
        }
        item = statusItem

        let context = AppContext.shared
        let content = MenuBarContent(close: { [weak self] in self?.popover.performClose(nil) })
            .environmentObject(context.watcher)
            .environmentObject(context.videoWatcher)
            .environmentObject(context.pdfWatcher)
            .environmentObject(context.updates)
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: Dropping files on the icon

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(from: sender).isEmpty else { return [] }
        item?.button?.highlight(true)
        return .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURLs(from: sender).isEmpty ? [] : .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        item?.button?.highlight(false)
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        item?.button?.highlight(false)
        let urls = fileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        let context = AppContext.shared

        let collected = MediaFiles.collect(from: urls)
        let onlyImages = !collected.images.isEmpty && collected.videos.isEmpty && collected.pdfs.isEmpty
        if onlyImages && !NSEvent.modifierFlags.contains(.option) {
            context.runQuick(collected.images, action: .optimize)
        } else {
            context.workspace.add(urls)
            context.showMainWindow()
        }
        return true
    }

    private func fileURLs(from info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}

// MARK: - The panel

struct MenuBarContent: View {
    let close: () -> Void
    @EnvironmentObject private var watcher: WatchManager
    @EnvironmentObject private var videoWatcher: VideoWatchManager
    @EnvironmentObject private var pdfWatcher: PDFWatchManager
    @EnvironmentObject private var updates: UpdateController

    private var statusText: String {
        if watcher.isPaused { return "Folder watching is paused" }
        let images = watcher.activeFolderCount
        let videos = videoWatcher.activeFolderCount
        let pdfs = pdfWatcher.activeFolderCount
        if images == 0 && videos == 0 && pdfs == 0 { return "No folders are being watched" }

        var parts: [String] = []
        if images > 0 { parts.append(images == 1 ? "1 image folder" : "\(images) image folders") }
        if videos > 0 { parts.append(videos == 1 ? "1 video folder" : "\(videos) video folders") }
        if pdfs > 0 { parts.append(pdfs == 1 ? "1 PDF folder" : "\(pdfs) PDF folders") }
        return "Watching " + parts.joined(separator: ", ")
    }

    /// The latest activity from image, video and PDF folders together, newest first.
    private var recent: [ActivityEntry] {
        let all = watcher.activity + videoWatcher.activity + pdfWatcher.activity
        return Array(all.sorted { $0.date > $1.date }.prefix(5))
    }

    private var watching: Binding<Bool> {
        Binding(get: { !watcher.isPaused }, set: { watcher.isPaused = !$0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ringan").font(.headline)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Toggle("Watch folders", isOn: watching)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help(watcher.isPaused ? "Resume folder watching" : "Pause folder watching")
            }

            if let version = updates.availableVersion {
                UpdateAvailableRow(version: version) {
                    close()
                    updates.checkForUpdates()
                }
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.down.doc")
                    .foregroundStyle(Color.accentColor)
                Text("Drop images on the menu bar icon to get smaller copies next to them. Hold ⌥ to open them in Ringan instead.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if videoWatcher.isProcessing {
                Button("Cancel the Video Being Processed") { videoWatcher.cancelCurrent() }
                    .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("RECENT ACTIVITY")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
                if recent.isEmpty {
                    Text("Nothing yet. Files processed by watched folders show up here.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(recent) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: entry.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(entry.success ? Color.green : Color.red)
                                .font(.system(size: 12))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name)
                                    .font(.callout)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(entry.message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(entry.date, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 6) {
                Button {
                    close()
                    AppContext.shared.showMainWindow()
                } label: {
                    Label("Open Ringan", systemImage: "macwindow")
                }
                .primaryButtonStyle()
                Spacer()
                iconButton("gearshape", help: "Settings") {
                    close()
                    AppContext.shared.showSettings()
                }
                iconButton("questionmark.circle", help: "Help") {
                    close()
                    AppContext.shared.showHelp()
                }
                iconButton("power", help: "Quit Ringan") { NSApp.terminate(nil) }
            }
            .controlSize(.regular)
        }
        .padding(14)
        .frame(width: 340)
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}
