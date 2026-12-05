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
            if let toast = workspace.toast {
                ToastView(toast: toast) { workspace.toast = nil }
                    .padding(.bottom, workspace.items.isEmpty ? 28 : 84)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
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
                Button {
                    workspace.requestAddFiles()
                } label: {
                    Label("Add Files", systemImage: "plus")
                }
                .disabled(workspace.isRunning)
                .help("Add files (⌘O)")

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
                            Button {
                                workspace.continueWithResults()
                            } label: {
                                Label("Keep Editing Results", systemImage: "arrow.uturn.forward")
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

// MARK: - Empty state: the drop zone

private struct DropZoneView: View {
    let isTargeted: Bool
    let choose: () -> Void
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        VStack(spacing: 26) {
            FileKindIcons(lifted: isTargeted)

            VStack(spacing: 8) {
                Text("Drop images, videos or PDFs")
                    .font(.system(size: 26, weight: .bold))
                    .multilineTextAlignment(.center)
                Text("Or a whole folder. Everything runs on your Mac, so nothing is uploaded.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                Button {
                    choose()
                } label: {
                    Text("Choose Files…").frame(minWidth: 110)
                }
                .primaryButtonStyle()
                .help("⌘O")
                Button {
                    workspace.pasteFromClipboard()
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .help("Add the pictures or files on the clipboard (⌘V)")
            }
            .controlSize(.large)

            if let notice = workspace.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 8) {
                FormatRow(title: "Images", formats: ["JPG", "PNG", "HEIC", "WebP", "TIFF", "BMP"])
                FormatRow(title: "Videos", formats: ["MP4", "MOV", "MKV", "WebM", "AVI", "and more"])
                FormatRow(title: "Documents", formats: ["PDF"])
            }
            .padding(.top, 4)

            HStack(spacing: 18) {
                Button("What can Ringan do?") { AppContext.shared.showHelp() }
                Button("Watch folders automatically…") { AppContext.shared.showSettings() }
            }
            .buttonStyle(.link)
            .font(.callout)
        }
        .padding(.horizontal, 48)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CanvasBackground())
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(isTargeted ? 0.9 : 0), lineWidth: 2.5)
                .background(Color.accentColor.opacity(isTargeted ? 0.07 : 0),
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(16)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.15), value: isTargeted)
    }
}

/// Three tilted cards standing for the kinds of files Ringan takes. They lift when files are dragged over.
private struct FileKindIcons: View {
    let lifted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            card("film", colors: [.purple, .pink])
                .rotationEffect(.degrees(lifted ? -16 : -11))
                .offset(x: lifted ? -58 : -46, y: 6)
            card("doc.richtext", colors: [.orange, .yellow])
                .rotationEffect(.degrees(lifted ? 16 : 11))
                .offset(x: lifted ? 58 : 46, y: 6)
            card("photo", colors: [.blue, .cyan])
                .offset(y: lifted ? -8 : 0)
        }
        .frame(height: 96)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.75), value: lifted)
        .accessibilityHidden(true)
    }

    private func card(_ symbol: String, colors: [Color]) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 30, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 72, height: 72)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: colors[0].opacity(0.35), radius: 10, x: 0, y: 5)
    }
}

private struct FormatRow: View {
    let title: String
    let formats: [String]

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 74, alignment: .trailing)
            ForEach(formats, id: \.self) { format in
                Text(format)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }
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
        }
    }
}

// MARK: - Sidebar

private struct FileListSidebar: View {
    @EnvironmentObject private var workspace: Workspace

    private var selection: Binding<UUID?> {
        Binding(get: { workspace.selectedID },
                set: { if let id = $0 { workspace.select(id) } })
    }

    var body: some View {
        List(selection: selection) {
            Section {
                ForEach(workspace.items) { item in
                    FileRow(item: item, locked: workspace.isRunning)
                        .tag(item.id)
                        .contextMenu { contextMenu(for: item) }
                }
            } header: {
                HStack {
                    Text(workspace.countText)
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
            if workspace.activeKind == .video && workspace.videoAction == .edit { return .ignored }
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
        if let result = resultURL(of: item) {
            Button("Show Result in Finder") { workspace.reveal(result) }
        }
        Divider()
        Button("Remove from List", role: .destructive) { workspace.remove(item.id) }
            .disabled(workspace.isRunning)
    }
}

private struct FileRow: View {
    let item: ImageItem
    let locked: Bool
    @EnvironmentObject private var workspace: Workspace
    @State private var hovering = false

    private var subtitle: String {
        switch item.status {
        case .running(let message): return message
        case .done(_, let inBytes, let outBytes, _): return "\(formatBytes(inBytes)) → \(formatBytes(outBytes))"
        case .skipped(let message), .failed(let message): return message
        case .idle:
            var parts: [String] = []
            if let size = item.pixelSize { parts.append("\(Int(size.width))×\(Int(size.height))") }
            if let info = item.video { parts.append(formatDuration(info.duration)) }
            parts.append(formatBytes(item.byteSize))
            return parts.joined(separator: " · ")
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            FileThumbnail(item: item, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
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
                StatusBadge(item: item)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(helpText)
        .accessibilityElement(children: .combine)
    }

    private var subtitleColor: Color {
        switch item.status {
        case .failed: return .red
        case .skipped: return .orange
        default: return .secondary
        }
    }

    private var helpText: String {
        switch item.status {
        case .failed(let message), .skipped(let message): return "\(item.name)\n\(message)"
        default: return item.name
        }
    }
}

/// A file's small picture, with a play mark on videos.
struct FileThumbnail: View {
    let item: ImageItem
    var size: CGFloat = 38

    var body: some View {
        ZStack {
            if let image = item.thumbnail {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(Color.secondary.opacity(0.15))
                Image(systemName: item.kind == .video ? "film" : (item.kind == .pdf ? "doc.richtext" : "photo"))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .overlay(alignment: .bottomTrailing) {
            if item.kind == .video {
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

    var body: some View {
        switch item.status {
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
            if outBytes < inBytes {
                SavingsPill(inBytes: inBytes, outBytes: outBytes)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel("Done")
            }
        case .skipped:
            Image(systemName: "minus.circle.fill").foregroundStyle(.orange)
                .accessibilityLabel("Skipped")
        case .failed:
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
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
                Text(workspace.countText).font(.subheadline.weight(.semibold))
                if let item = workspace.selectedItem {
                    Text(item.name)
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
                    ForEach(workspace.items) { item in
                        CompactThumb(item: item,
                                     selected: item.id == workspace.selectedID,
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

private struct CompactThumb: View {
    let item: ImageItem
    let selected: Bool
    let locked: Bool
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        FileThumbnail(item: item, size: 52)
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
            .help(item.name)
            .accessibilityElement()
            .accessibilityLabel(item.name)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var badge: some View {
        switch item.status {
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green)
        case .skipped:
            Image(systemName: "minus.circle.fill").foregroundStyle(.white, .orange)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .red)
        case .running:
            ProgressView().controlSize(.mini)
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
