import SwiftUI
import UniformTypeIdentifiers
import AppKit
import QuickLook

struct RootView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var workspace: Workspace
    @State private var isTargeted = false
    @State private var showCommand = false

    /// Images, videos, PDFs and folders. Some video containers (MKV, WebM…) have no system type, so they're added by extension.
    private var importerTypes: [UTType] {
        let extras = ["mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "mts", "m2ts", "ogv", "3gp"]
            .compactMap { UTType(filenameExtension: $0) }
        return [.image, .movie, .pdf, .audiovisualContent, .folder] + extras
    }

    var body: some View {
        ZStack(alignment: .top) {
            if workspace.items.isEmpty {
                DropZoneView(isTargeted: isTargeted) { workspace.requestAddFiles() }
            } else {
                WorkspaceView()
            }

            if app.runner == nil {
                MagickMissingBanner()
                    .padding(16)
            }
        }
        .toolbar { toolbarContent }
        .background(KeyboardShortcutsLayer(addFiles: { workspace.requestAddFiles() }))
        .overlay {
            if isTargeted && !workspace.items.isEmpty {
                ZStack {
                    Color.accentColor.opacity(0.10)
                    Label("Drop to add more files", systemImage: "plus.circle.fill")
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .floatingSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            // Sits just above the bottom bar.
            if let toast = workspace.toast, !workspace.items.isEmpty {
                ToastView(toast: toast) { workspace.toast = nil }
                    .padding(.bottom, 84)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(toast.action != nil)
            }
        }
        .overlay(alignment: .top) {
            // In the empty window the bottom holds the recent runs, so the toast shows at the top instead.
            if let toast = workspace.toast, workspace.items.isEmpty {
                ToastView(toast: toast) { workspace.toast = nil }
                    .padding(.top, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(toast.action != nil)
            }
        }
        .overlay {
            if workspace.escConfirmPending {
                Label("Press Esc again to clear all files", systemImage: "escape")
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .floatingSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.15), value: workspace.escConfirmPending)
        .animation(.easeOut(duration: 0.15), value: isTargeted)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: workspace.toast)
        .dropDestination(for: URL.self) { urls, _ in
            workspace.add(urls)
            return !urls.isEmpty
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .fileImporter(isPresented: $workspace.showFileImporter,
                      allowedContentTypes: importerTypes,
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { workspace.add(urls) }
        }
        .quickLookPreview($workspace.quickLookURL)
        .sheet(isPresented: $showCommand) {
            CommandSheet(command: workspace.commandPreview)
        }
        .confirmationDialog(
            "Images, videos and PDFs can't be edited together",
            isPresented: Binding(get: { workspace.pendingDrop != nil },
                                 set: { if !$0 { workspace.pendingDrop = nil } }),
            titleVisibility: .visible,
            presenting: workspace.pendingDrop
        ) { pending in
            if !pending.images.isEmpty {
                Button(choiceTitle(for: .image, count: pending.images.count)) {
                    workspace.resolveDrop(pending, choose: .image)
                }
            }
            if !pending.videos.isEmpty {
                Button(choiceTitle(for: .video, count: pending.videos.count)) {
                    workspace.resolveDrop(pending, choose: .video)
                }
            }
            if !pending.pdfs.isEmpty {
                Button(choiceTitle(for: .pdf, count: pending.pdfs.count)) {
                    workspace.resolveDrop(pending, choose: .pdf)
                }
            }
            Button("Cancel", role: .cancel) { workspace.pendingDrop = nil }
        } message: { _ in
            Text("They use different tools, so pick which kind of file to work with.")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            ActionSwitcher()
        }
        // One toolbar item, not two: as two items, a narrow window could overflow just one of them into the »
        // menu, which changed the free space enough to bring it back, and the toolbar flickered between the two.
        ToolbarItem(placement: .primaryAction) {
            ControlGroup {
                // The empty window has its own Choose Files… button, so the toolbar keeps just the menu there.
                if !workspace.items.isEmpty {
                    Button {
                        workspace.requestAddFiles()
                    } label: {
                        Label("Add Files", systemImage: "plus")
                    }
                    .disabled(workspace.isRunning)
                    .help("Add files (⌘O)")
                }

                Menu {
                    Button {
                        workspace.pasteFromClipboard()
                    } label: {
                        Label("Paste Files", systemImage: "doc.on.clipboard")
                    }
                    .disabled(workspace.isRunning)

                    if !workspace.items.isEmpty {
                        Button {
                            workspace.toggleQuickLook()
                        } label: {
                            Label("Quick Look", systemImage: "eye")
                        }
                        .disabled(workspace.selectedItem == nil)

                        if workspace.hasResults && !workspace.hasPendingResults {
                            Button {
                                workspace.revealResults()
                            } label: {
                                Label("Show Results in Finder", systemImage: "folder")
                            }
                        }
                        // Also in the File menu, which isn't there while Ringan has no Dock icon.
                        if workspace.hasResults || workspace.showsResultLive {
                            Button {
                                workspace.useResults()
                            } label: {
                                Label("Continue with Results", systemImage: "arrow.uturn.forward")
                            }
                            .disabled(!workspace.canUseResults)
                        }
                        if workspace.hasPendingResults, !workspace.showsResultLive {
                            Button {
                                workspace.discardResults()
                            } label: {
                                Label("Discard Results", systemImage: "xmark.bin")
                            }
                            .disabled(workspace.isRunning)
                        }

                        if !workspace.commandPreview.isEmpty {
                            Button {
                                showCommand = true
                            } label: {
                                Label("Show Command…", systemImage: "terminal")
                            }
                        }

                        Divider()
                        Button(role: .destructive) {
                            workspace.clearAll(undoable: true)
                        } label: {
                            Label("Clear All Files", systemImage: "trash")
                        }
                        .disabled(workspace.isRunning)
                    }

                    Divider()
                    Button {
                        AppContext.shared.showHelp()
                    } label: {
                        Label("Ringan Help", systemImage: "questionmark.circle")
                    }
                    Button {
                        AppContext.shared.showSettings()
                    } label: {
                        Label("Settings…", systemImage: "gearshape")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More")
            }
            .fixedSize()
        }
    }

    /// "Add 2 videos", or "Switch to 2 videos (replaces the current files)".
    private func choiceTitle(for kind: MediaKind, count: Int) -> String {
        let noun: String
        switch kind {
        case .image: noun = count == 1 ? "image" : "images"
        case .video: noun = count == 1 ? "video" : "videos"
        case .pdf: noun = count == 1 ? "PDF" : "PDFs"
        }
        guard let current = workspace.items.first?.kind else { return "Work with \(count) \(noun)" }
        return current == kind
            ? "Add \(count) \(noun)"
            : "Switch to \(count) \(noun) (replaces the current files)"
    }
}

// MARK: - Empty state

/// Feeds the empty window (HomeView) with the real history, watched folders and notice.
private struct DropZoneView: View {
    let isTargeted: Bool
    let choose: () -> Void
    @EnvironmentObject private var workspace: Workspace
    @EnvironmentObject private var history: JobHistory
    @ObservedObject private var imageRules = AppContext.shared.ruleStore
    @ObservedObject private var videoRules = AppContext.shared.videoRuleStore
    @ObservedObject private var pdfRules = AppContext.shared.pdfRuleStore
    @ObservedObject private var watcher = AppContext.shared.watcher

    private var watchedFolders: Int {
        imageRules.rules.filter(\.enabled).count
            + videoRules.rules.filter(\.enabled).count
            + pdfRules.rules.filter(\.enabled).count
    }

    var body: some View {
        // With history turned off in Settings, the window shows none of it.
        HomeView(isTargeted: isTargeted,
                 jobs: history.isEnabled ? history.jobs : [],
                 totalSavedBytes: history.isEnabled ? history.totalSavedBytes : 0,
                 totalFiles: history.isEnabled ? history.totalFiles : 0,
                 watchedFolders: watchedFolders,
                 watchingPaused: watcher.isPaused,
                 notice: workspace.notice,
                 choose: choose)
    }
}

// MARK: - Workspace: file list + action + bottom bar

/// The file list in a sidebar, the action in the middle, and the bottom bar. In a narrow window (or when the
/// sidebar is hidden) a strip of thumbnails sits on top instead, so nothing is cut off.
private struct WorkspaceView: View {
    @EnvironmentObject private var workspace: Workspace
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        GeometryReader { geometry in
            NavigationSplitView(columnVisibility: $columnVisibility) {
                FileListSidebar()
                    .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 380)
            } detail: {
                VStack(spacing: 0) {
                    if columnVisibility == .detailOnly {
                        CompactFileStrip()
                        Divider()
                    }
                    MainPanel()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if workspace.hasAction {
                        Divider()
                        RunBar()
                    }
                }
            }
            .onChange(of: geometry.size.width < 760, initial: true) { _, narrow in
                columnVisibility = narrow ? .detailOnly : .all
            }
            // The app's name makes room for the action menu, which macOS otherwise moves into the » menu.
            // It goes by the window's width and not by what fits, so the toolbar can't flicker between the two.
            .toolbar(removing: geometry.size.width < 760 && workspace.hasAction ? .title : nil)
        }
    }
}

// MARK: - Sidebar

private struct FileListSidebar: View {
    @EnvironmentObject private var workspace: Workspace

    private var selection: Binding<UUID?> {
        Binding(get: { workspace.selectedRow },
                set: { if let id = $0 { workspace.selectRow(id) } })
    }

    var body: some View {
        List(selection: selection) {
            if let owner = workspace.joinedOwner {
                Section("Result") {
                    JoinedResultRow(owner: owner, isUpdating: workspace.isRunning)
                        .tag(Workspace.joinedRowID)
                        .contextMenu { JoinedResultMenu(owner: owner) }
                }
            }
            Section {
                ForEach(workspace.items) { item in
                    FileRow(item: item, locked: workspace.isRunning)
                        .tag(item.id)
                        .contextMenu { contextMenu(for: item) }
                }
            } header: {
                HStack {
                    Text(workspace.filesTitle)
                    Spacer()
                }
            } footer: {
                if let notice = workspace.notice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 4)
                }
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if !workspace.isRunning { workspace.removeSelected() }
        }
        .onKeyPress(.space) {
            // In video Edit, Space plays and pauses the edit instead (⌘Y still opens Quick Look).
            if workspace.activeKind == .video && workspace.videoAction == .edit && workspace.joinedResultOnShow == nil {
                return .ignored
            }
            workspace.toggleQuickLook()
            return .handled
        }
    }

    @ViewBuilder
    private func contextMenu(for item: ImageItem) -> some View {
        Button("Quick Look") {
            workspace.select(item.id)
            workspace.toggleQuickLook()
        }
        Button("Show Original in Finder") { workspace.reveal(item.url) }
        if let result = resultURL(of: item), item.joinedResult == nil {
            Button("Show Result in Finder") { workspace.reveal(result) }
        }
        Divider()
        Button("Remove from List", role: .destructive) { workspace.remove(item.id) }
            .disabled(workspace.isRunning)
    }
}

/// The merged PDF or joined video, above the files it was made from.
private struct JoinedResultRow: View {
    let owner: ImageItem
    let isUpdating: Bool

    var body: some View {
        if let joined = owner.joinedResult, case .done(let output, _, let bytes, _) = owner.status {
            HStack(spacing: 10) {
                JoinedResultThumbnail(url: output, kind: owner.kind, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(output.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(joined.detail) · \(formatBytes(bytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isUpdating { ProgressView().controlSize(.small) }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .help(output.lastPathComponent)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct JoinedResultMenu: View {
    let owner: ImageItem
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        let isSaved = !workspace.isStaged(owner.id)
        Button("Quick Look") {
            workspace.selectRow(Workspace.joinedRowID)
            workspace.toggleQuickLook()
        }
        if isSaved, let url = resultURL(of: owner) {
            Button("Show in Finder") { workspace.reveal(url) }
        }
        Divider()
        Button(isSaved ? "Remove from List" : "Discard Result", role: .destructive) { workspace.removeJoinedResult() }
            .disabled(workspace.isRunning)
    }
}

/// The first page or an early frame of the merged result.
private struct JoinedResultThumbnail: View {
    let url: URL
    let kind: MediaKind
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        FileThumbnail(image: image, kind: kind, size: size)
            .task(id: url) {
                var picture: CGImage?
                if kind == .pdf {
                    let url = url
                    picture = await Task.detached(priority: .utility) {
                        SendableBox(value: ImagePreview.pdfFirstPage(url: url, maxPixel: 240))
                    }.value.value
                } else if let ffmpeg = ExternalTool.ffmpeg {
                    picture = await FrameGrabber.frame(url: url, at: 0.5, maxWidth: 240, ffmpeg: ffmpeg)
                }
                if let picture {
                    image = NSImage(cgImage: picture, size: NSSize(width: picture.width, height: picture.height))
                }
            }
    }
}

private struct FileRow: View {
    let item: ImageItem
    let locked: Bool
    @EnvironmentObject private var workspace: Workspace
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            TurnedThumbnail(item: item, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                FileSubtitle(item: item)
            }
            Spacer(minLength: 0)
            if hovering && !locked {
                Button {
                    workspace.remove(item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove from the list (⌫)")
                .accessibilityLabel("Remove \(item.name)")
            } else {
                StatusBadge(item: item, showsSavings: workspace.activeKind != .image || workspace.action != .metadata)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(item.nameAndProblem)
        .accessibilityElement(children: .combine)
        .accessibilityValue(workspace.turnDescription(for: item))
    }
}

/// A file's small picture. In Rotate & flip it turns too, so the list shows which images are changed.
private struct TurnedThumbnail: View {
    let item: ImageItem
    let size: CGFloat
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        let turn = workspace.turnOnShow(for: item)
        FileThumbnail(image: item.thumbnail, kind: item.kind, size: size)
            .rotationEffect(.degrees(Double(turn.angle)))
            .scaleEffect(x: turn.mirrored ? -1 : 1, y: 1)
    }
}

/// The line under a file's name: its size, what came of it, or why it was skipped or failed.
/// A view of its own, because only views inside a row are told that the row is selected.
private struct FileSubtitle: View {
    let item: ImageItem
    @EnvironmentObject private var workspace: Workspace
    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        Text(subtitle)
            .font(.caption)
            .foregroundStyle(subtitleColor)
            // Room for the whole reason a file was skipped or failed, so it can be read without a tooltip.
            .lineLimit(3)
            .truncationMode(.tail)
    }

    /// In Remove metadata: what is inside, or what was taken out.
    private var details: String? {
        guard workspace.activeKind == .image, workspace.action == .metadata, let metadata = item.metadata else { return nil }
        let count = metadata.count == 1 ? "1 detail" : "\(metadata.count) details"
        switch item.status {
        case .done: return metadata.count == 0 ? "Metadata removed" : "\(count) removed"
        case .idle where metadata.isEmpty: return "No metadata"
        case .idle where metadata.count > 0: return count + (metadata.hasLocation ? ", with location" : "")
        default: return nil
        }
    }

    private var subtitle: String {
        if let details { return details }
        switch item.ownStatus {
        case .running(let message): return message
        case .done: return (item.status.sizeText ?? "") + (item.status.isOverTarget ? ", still over the target" : "")
        case .skipped(let message), .failed(let message, _): return message
        case .idle:
            var parts: [String] = item.needsPassword ? ["Needs a password"] : []
            if let size = item.pixelSize { parts.append("\(Int(size.width))×\(Int(size.height))") }
            if let info = item.video { parts.append(formatDuration(info.duration)) }
            if workspace.videoAction == .frame, let frames = workspace.addedFrames[item.id], !frames.isEmpty {
                // Instead of the size, so it all fits on one line.
                return (parts + [frames.count == 1 ? "1 frame" : "\(frames.count) frames"]).joined(separator: " · ")
            }
            parts.append(formatBytes(item.byteSize))
            return parts.joined(separator: " · ")
        }
    }

    private var subtitleColor: Color {
        // Red and orange can't be read on the selected row's accent color. A skipped file isn't a problem: there was
        // nothing to do.
        let onAccent = backgroundProminence == .increased
        switch item.status {
        case .failed: return onAccent ? .primary : .red
        case .idle where item.needsPassword: return onAccent ? .primary : .orange
        default: return .secondary
        }
    }
}

private extension ImageItem {
    /// The file's name, and why it was skipped or failed. For tooltips.
    var nameAndProblem: String {
        switch status {
        case .skipped(let message), .failed(let message, _): return "\(name)\n\(message)"
        case .idle where needsPassword: return "\(name)\nNeeds a password"
        default: return name
        }
    }
}

/// A file's small picture, with a play mark on videos.
struct FileThumbnail: View {
    let image: NSImage?
    let kind: MediaKind
    let size: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(Color.secondary.opacity(0.15))
                Image(systemName: kind == .video ? "film" : (kind == .pdf ? "doc.richtext" : "photo"))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .overlay(alignment: .bottomTrailing) {
            if kind == .video {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.white, .black.opacity(0.55))
                    .padding(2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One small sign on the right of a row: working, how much smaller, skipped or failed.
struct StatusBadge: View {
    let item: ImageItem
    /// Remove metadata isn't about size, so there a check mark says it's done.
    var showsSavings = true
    @Environment(\.backgroundProminence) private var backgroundProminence

    /// On the selected row's accent color, only the text color stands out.
    private func tint(_ color: Color) -> Color {
        backgroundProminence == .increased ? .primary : color
    }

    var body: some View {
        switch item.ownStatus {
        case .idle:
            EmptyView()
        case .running:
            if let progress = item.progress {
                ProgressView(value: progress)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
            } else {
                ProgressView().controlSize(.small)
            }
        case .done(_, let inBytes, let outBytes, _):
            if item.status.isOverTarget {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(tint(.orange))
                    .accessibilityLabel("Still over the target")
            } else if showsSavings, outBytes < inBytes {
                SavingsPill(inBytes: inBytes, outBytes: outBytes)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(tint(.green))
                    .accessibilityLabel("Done")
            }
        case .skipped:
            Image(systemName: "minus.circle.fill").foregroundStyle(tint(.secondary))
                .accessibilityLabel("Skipped")
        case .failed:
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(tint(.red))
                .accessibilityLabel("Failed")
        }
    }
}

// MARK: - Compact strip (narrow windows, or with the sidebar hidden)

private struct CompactFileStrip: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(workspace.joinedResultOnShow == nil ? workspace.filesTitle : "Result")
                    .font(.subheadline.weight(.semibold))
                if let name = workspace.joinedResultOnShow?.lastPathComponent ?? workspace.selectedItem?.name {
                    Text(name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let notice = workspace.notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    if let owner = workspace.joinedOwner, let url = resultURL(of: owner) {
                        CompactJoinedResult(owner: owner, url: url,
                                            selected: workspace.selectedRow == Workspace.joinedRowID)
                        Divider().padding(.vertical, 6)
                    }
                    ForEach(workspace.items) { item in
                        CompactThumb(item: item,
                                     selected: item.id == workspace.selectedRow,
                                     locked: workspace.isRunning)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 60)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// The merged PDF or joined video, in front of the files it was made from.
private struct CompactJoinedResult: View {
    let owner: ImageItem
    let url: URL
    let selected: Bool
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        JoinedResultThumbnail(url: url, kind: owner.kind, size: 52)
            .overlay(
                RoundedRectangle(cornerRadius: 52 * 0.2, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2.5)
            )
            .padding(3)
            .contentShape(Rectangle())
            .onTapGesture { workspace.selectRow(Workspace.joinedRowID) }
            .pointerCursor()
            .contextMenu { JoinedResultMenu(owner: owner) }
            .help(url.lastPathComponent)
            .accessibilityElement()
            .accessibilityLabel("Result, \(url.lastPathComponent)")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { workspace.selectRow(Workspace.joinedRowID) }
    }
}

private struct CompactThumb: View {
    let item: ImageItem
    let selected: Bool
    let locked: Bool
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        TurnedThumbnail(item: item, size: 52)
            .overlay(
                RoundedRectangle(cornerRadius: 52 * 0.2, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2.5)
            )
            .overlay(alignment: .bottomTrailing) {
                badge.padding(2)
            }
            .padding(3)
            .contentShape(Rectangle())
            .onTapGesture { workspace.select(item.id) }
            .pointerCursor()
            .contextMenu {
                Button("Quick Look") {
                    workspace.select(item.id)
                    workspace.toggleQuickLook()
                }
                Button("Remove from List", role: .destructive) { workspace.remove(item.id) }
                    .disabled(locked)
            }
            .help(item.nameAndProblem)
            .accessibilityElement()
            .accessibilityLabel(item.nameAndProblem)
            .accessibilityValue(workspace.turnDescription(for: item))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var badge: some View {
        switch item.ownStatus {
        case .done where item.status.isOverTarget:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.white, .orange)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green)
        case .skipped:
            Image(systemName: "minus.circle.fill").foregroundStyle(.white, .gray)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .red)
        case .running:
            ProgressView().controlSize(.mini)
        case .idle where item.needsPassword:
            Image(systemName: "lock.circle.fill").foregroundStyle(.white, .orange)
        case .idle:
            EmptyView()
        }
    }
}

// MARK: - Notices

private struct MagickMissingBanner: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        CalloutBanner(symbol: "exclamationmark.triangle.fill",
                      title: app.problem ?? "Looking for ImageMagick…",
                      message: "Ringan's image tools use ImageMagick. Install it with Homebrew, or point Ringan at your copy:",
                      command: "brew install imagemagick") {
            Button("Choose magick…") { app.chooseExecutable() }
            Button("Check Again") { Task { await app.refresh() } }
        }
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
    }
}

/// The ImageMagick command the current action runs, to learn from or reuse in Terminal.
private struct CommandSheet: View {
    let command: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Command for the selected image", systemImage: "terminal")
                .font(.headline)
            Text("This is the ImageMagick command Ringan runs. You can copy it to reuse in Terminal.")
                .font(.callout)
                .foregroundStyle(.secondary)
            CopyableCommand(command: command)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
