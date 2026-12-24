import SwiftUI
import AppKit
import ServiceManagement

private let numberFormat = FloatingPointFormatStyle<Double>.number.grouping(.never)

// MARK: - Panes

/// The panes of the Settings window. `AppContext` shows them as native toolbar tabs, like most Mac apps.
enum SettingsPane: Int, CaseIterable, Identifiable {
    case general
    case folders
    case actions
    case tools

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .folders: return "Watched Folders"
        case .actions: return "Actions"
        case .tools: return "Tools"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .folders: return "folder.badge.gearshape"
        case .actions: return "slider.horizontal.3"
        case .tools: return "wrench.and.screwdriver"
        }
    }

    /// Every pane has the same width, so the window only grows or shrinks downward when you switch tabs.
    static let width: CGFloat = 700

    var height: CGFloat {
        switch self {
        case .general: return 760
        case .folders: return 480
        case .actions: return 400
        case .tools: return 680
        }
    }
}

struct SettingsPaneView: View {
    let pane: SettingsPane

    var body: some View {
        Group {
            switch pane {
            case .general: GeneralPane()
            case .folders: WatchedFoldersPane()
            case .actions: ActionsPane()
            case .tools: ToolsPane()
            }
        }
        .frame(width: SettingsPane.width, height: pane.height)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var updates: UpdateController
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginMessage: String?

    private var dockCaption: String {
        switch settings.dockMode {
        case .whileOpen: return "The Dock icon shows only while a Ringan window is open."
        case .always: return "The Dock icon is always visible."
        case .never: return "No Dock icon. Open Ringan from the menu bar. If the menu bar icon is hidden too, the Dock icon shows while a window is open."
        }
    }

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: loginBinding)
                if let loginMessage {
                    Text(loginMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Toggle("Open the main window at startup", isOn: $settings.showWindowAtLaunch)
            }

            Section {
                Picker("Dock icon", selection: $settings.dockMode) {
                    ForEach(DockMode.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Show in menu bar", isOn: $showMenuBarIcon)
            } header: {
                Text("Dock & Menu Bar")
            } footer: {
                Text(dockCaption)
            }

            Section {
                LabeledContent("Show the floating preview") {
                    HStack(spacing: 12) {
                        Button("Try It") { FloatingPreview.shared.demo() }
                            .disabled(!settings.showFloatingPreview)
                        Toggle("Show the floating preview", isOn: $settings.showFloatingPreview)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }
            } header: {
                Text("Floating Preview")
            } footer: {
                Text("Shown while a watched folder or a Finder quick action works, then shows the space saved. Click it to reveal the file.")
            }

            Section {
                Toggle("Press Esc twice to clear files", isOn: $settings.confirmEscToClear)
            } header: {
                Text("Main Window")
            } footer: {
                Text("When off, one Esc clears the files right away. Either way, ⌘Z brings them back.")
            }

            UpdatesSection(checksAutomatically: Binding(get: { updates.automaticallyChecks },
                                                        set: { updates.automaticallyChecks = $0 }),
                           downloadsAutomatically: Binding(get: { updates.automaticallyDownloads },
                                                           set: { updates.automaticallyDownloads = $0 }),
                           currentVersion: UpdateController.currentVersion,
                           lastCheck: updates.lastCheck,
                           availableVersion: updates.availableVersion,
                           canCheck: updates.canCheckForUpdates,
                           check: { updates.checkForUpdates() })
        }
        .formStyle(.grouped)
    }

    private var loginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { newValue in
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
                        // Launching at login means starting quietly in the background.
                        settings.showWindowAtLaunch = false
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                    loginMessage = nil
                } catch {
                    loginMessage = error.localizedDescription
                }
                let status = SMAppService.mainApp.status
                launchAtLogin = status == .enabled
                if status == .requiresApproval {
                    loginMessage = "Approve Ringan in System Settings ▸ General ▸ Login Items."
                }
            })
    }
}

// MARK: - Watched folders (images, videos and PDFs in one list)

private enum FolderSelection: Hashable {
    case image(UUID)
    case video(UUID)
    case pdf(UUID)
}

private struct WatchedFoldersPane: View {
    @EnvironmentObject private var imageStore: RuleStore
    @EnvironmentObject private var videoStore: VideoRuleStore
    @EnvironmentObject private var pdfStore: PDFRuleStore
    @EnvironmentObject private var watcher: WatchManager
    @EnvironmentObject private var videoWatcher: VideoWatchManager
    @EnvironmentObject private var pdfWatcher: PDFWatchManager
    @State private var selection: FolderSelection?

    private var isEmpty: Bool {
        imageStore.rules.isEmpty && videoStore.rules.isEmpty && pdfStore.rules.isEmpty
    }

    private var savedThisSession: Int64 {
        watcher.totalSavedBytes + videoWatcher.totalSavedBytes + pdfWatcher.totalSavedBytes
    }

    var body: some View {
        if isEmpty {
            ContentUnavailableView {
                Label("No Watched Folders", systemImage: "folder.badge.gearshape")
            } description: {
                Text("Add a folder, and Ringan processes the new files in it by itself, even with no window open.")
            } actions: {
                addMenu
                    .fixedSize()
            }
        } else {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 250)
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                if !imageStore.rules.isEmpty {
                    Section("Images") {
                        ForEach($imageStore.rules) { $rule in
                            WatchedFolderRow(path: rule.path, name: rule.folderName,
                                             subtitle: rule.task == .optimize
                                                ? "Smart optimize · \(rule.optimize.level.rawValue)"
                                                : rule.task.title,
                                             enabled: $rule.enabled)
                                .tag(FolderSelection.image(rule.id))
                                .contextMenu { menu(for: rule.folderURL, selection: .image(rule.id)) }
                        }
                    }
                }
                if !videoStore.rules.isEmpty {
                    Section("Videos") {
                        ForEach($videoStore.rules) { $rule in
                            WatchedFolderRow(path: rule.path, name: rule.folderName,
                                             subtitle: rule.task == .optimize
                                                ? "Smart optimize · \(rule.optimize.codec.rawValue)"
                                                : rule.task.title,
                                             enabled: $rule.enabled)
                                .tag(FolderSelection.video(rule.id))
                                .contextMenu { menu(for: rule.folderURL, selection: .video(rule.id)) }
                        }
                    }
                }
                if !pdfStore.rules.isEmpty {
                    Section("PDFs") {
                        ForEach($pdfStore.rules) { $rule in
                            WatchedFolderRow(path: rule.path, name: rule.folderName,
                                             subtitle: rule.task == .optimize
                                                ? "Smart optimize · \(rule.optimize.level.rawValue)"
                                                : rule.task.title,
                                             enabled: $rule.enabled)
                                .tag(FolderSelection.pdf(rule.id))
                                .contextMenu { menu(for: rule.folderURL, selection: .pdf(rule.id)) }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .onDeleteCommand { if let selection { remove(selection) } }

            Divider()

            HStack(spacing: 0) {
                Menu {
                    addButtons
                } label: {
                    Label("Watch a Folder", systemImage: "plus")
                        .labelStyle(.iconOnly)
                        .frame(width: 24, height: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Watch a folder")
                SidebarButton(symbol: "minus", help: "Stop watching the selected folder") {
                    if let selection { remove(selection) }
                }
                .disabled(selection == nil)
                .accessibilityLabel("Stop Watching")
                Spacer(minLength: 8)
                if savedThisSession > 0 {
                    Text("\(formatBytes(savedThisSession)) saved this session")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.trailing, 8)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 30)
        }
    }

    private var addMenu: some View {
        Menu("Add Folder…") { addButtons }
    }

    @ViewBuilder
    private var addButtons: some View {
        Button("Image Folder…") { addFolder(.image) }
        Button("Video Folder…") { addFolder(.video) }
        Button("PDF Folder…") { addFolder(.pdf) }
    }

    @ViewBuilder
    private func menu(for url: URL, selection: FolderSelection) -> some View {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Divider()
        Button("Stop Watching", role: .destructive) { remove(selection) }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .image(let id)?:
            if let index = imageStore.rules.firstIndex(where: { $0.id == id }) {
                RuleDetail(rule: $imageStore.rules[index])
            } else { placeholder }
        case .video(let id)?:
            if let index = videoStore.rules.firstIndex(where: { $0.id == id }) {
                VideoRuleDetail(rule: $videoStore.rules[index])
            } else { placeholder }
        case .pdf(let id)?:
            if let index = pdfStore.rules.firstIndex(where: { $0.id == id }) {
                PDFRuleDetail(rule: $pdfStore.rules[index])
            } else { placeholder }
        case nil:
            placeholder
        }
    }

    private var placeholder: some View {
        ContentUnavailableView("Select a Folder", systemImage: "folder")
    }

    // MARK: Actions

    private func addFolder(_ kind: MediaKind) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Watch"
        switch kind {
        case .image: panel.message = "Choose a folder to watch for new images"
        case .video: panel.message = "Choose a folder to watch for new videos"
        case .pdf: panel.message = "Choose a folder to watch for new PDFs"
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch kind {
        case .image: selection = .image(imageStore.addFolder(url))
        case .video: selection = .video(videoStore.addFolder(url))
        case .pdf: selection = .pdf(pdfStore.addFolder(url))
        }
    }

    private func remove(_ item: FolderSelection) {
        switch item {
        case .image(let id): imageStore.rules.removeAll { $0.id == id }
        case .video(let id): videoStore.rules.removeAll { $0.id == id }
        case .pdf(let id): pdfStore.rules.removeAll { $0.id == id }
        }
        if selection == item { selection = nil }
    }
}

struct SidebarButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

/// One row in the watched-folder list: the folder's own Finder icon, its name, what it does, and an on/off switch.
struct WatchedFolderRow: View {
    let path: String
    let name: String
    let subtitle: String
    @Binding var enabled: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 24, height: 24)
                .opacity(enabled ? 1 : 0.45)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .lineLimit(1)
                Text(enabled ? subtitle : "Paused")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Toggle("Watch \(name)", isOn: $enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.vertical, 2)
    }
}

/// The top of one watched folder's settings. Body and caption sizes only.
struct WatchedFolderHeader: View {
    let path: String
    let name: String
    @Binding var enabled: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
            Spacer(minLength: 8)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            // No visible label, like the switch in the list, so the folder's name has room.
            Toggle("Watch this folder", isOn: $enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("Watch this folder")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

// MARK: - One folder's settings

struct RuleDetail: View {
    @Binding var rule: WatchRule
    @EnvironmentObject private var watcher: WatchManager

    private let convertFormats = ["jpg", "png", "webp", "heic", "avif", "tiff"]

    private var shrinksFiles: Bool {
        rule.task == .optimize || rule.task == .compress || rule.task == .metadata
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                Section {
                    Picker("Action", selection: $rule.task) {
                        ForEach(WatchTask.allCases) { Text($0.title).tag($0) }
                    }
                    taskOptions
                } header: {
                    Text("When a new image appears")
                }

                Section {
                    Picker("Original file", selection: $rule.originalHandling) {
                        ForEach(OriginalHandling.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if rule.originalHandling == .overwrite {
                        Text("Overwriting can't be undone. If the format changes (for example HEIC to JPG), the original still goes to the Trash.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if shrinksFiles {
                        Toggle("Only replace the file if the result is smaller", isOn: $rule.onlyIfSmaller)
                    }
                } header: {
                    Text("Result")
                }

                Section {
                    Button("Process Existing Images Now") { watcher.processExisting(in: rule) }
                } footer: {
                    Text("Images already in the folder are ignored unless you click this.")
                }
            }
            .formStyle(.grouped)
        }
    }

    // MARK: Header

    private var header: some View {
        WatchedFolderHeader(path: rule.path, name: rule.folderName, enabled: $rule.enabled)
    }

    // MARK: Options per action

    private var customStrength: Binding<Double> {
        Binding(get: { Double(rule.optimize.customFactor) },
                set: { rule.optimize.customFactor = Int($0) })
    }

    @ViewBuilder
    private var taskOptions: some View {
        switch rule.task {
        case .optimize:
            Picker("Strength", selection: $rule.optimize.level) {
                ForEach(OptimizeLevel.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            if rule.optimize.level == .custom {
                LabeledContent("Custom strength") {
                    HStack(spacing: 8) {
                        WholeNumberSlider(value: customStrength, range: 5...100)
                            .frame(width: 150)
                        Text("\(rule.optimize.factor)")
                            .monospacedDigit()
                            .frame(width: 28, alignment: .trailing)
                    }
                }
            }

            Text(rule.optimize.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("Remove metadata (keeps the photo upright and its color profile)", isOn: $rule.optimize.stripMetadata)
            Toggle("Convert HEIC, TIFF and BMP to JPG", isOn: $rule.optimize.convertIncompatible)

            if ExternalTool.jpegoptim == nil || ExternalTool.pngquant == nil {
                Label("Install jpegoptim and pngquant once in Terminal:  brew install jpegoptim pngquant",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }

        case .compress:
            LabeledContent("Make each image under") {
                HStack(spacing: 8) {
                    TextField("", value: $rule.compress.amount, format: numberFormat)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Picker("", selection: $rule.compress.unit) {
                        ForEach(SizeUnit.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 90)
                }
            }
            Picker("Save as", selection: $rule.compress.format) {
                ForEach(CompressFormat.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Remove metadata", isOn: $rule.compress.stripMetadata)
            Text("To get under the size, the dimensions may shrink too. To keep them, use Smart optimize.")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .convert:
            Picker("Convert to", selection: $rule.convert.target) {
                ForEach(convertFormats, id: \.self) { Text($0.uppercased()).tag($0) }
            }
            if ImageFiles.lossyOutputs.contains(rule.convert.target) {
                LabeledContent("Quality") {
                    HStack(spacing: 8) {
                        WholeNumberSlider(value: $rule.convert.quality, range: 30...100)
                            .frame(width: 150)
                        Text("\(Int(rule.convert.quality))")
                            .monospacedDigit()
                            .frame(width: 28, alignment: .trailing)
                    }
                }
            }

        case .resize:
            LabeledContent("Max width (px)") {
                TextField("", value: $rule.resize.width, format: numberFormat)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
            }
            LabeledContent("Max height (px)") {
                TextField("", value: $rule.resize.height, format: numberFormat)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
            }
            Text("Larger images are scaled down, keeping their proportions. Smaller images are left alone. Leave one side at 0 to limit only the other.")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .metadata:
            Text("Removes the location, date, camera details and color profile. The photo is turned upright first.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}


// MARK: - Actions

private struct ActionsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var history: JobHistory
    @State private var confirmClearHistory = false
    @State private var confirmReset = false

    private var historySummary: String {
        if history.isEmpty { return "No runs yet" }
        let runs = history.jobs.count
        return "\(formatBytes(history.totalSavedBytes)) saved across \(history.totalFiles) \(history.totalFiles == 1 ? "file" : "files"), \(runs) recent \(runs == 1 ? "run" : "runs")"
    }

    var body: some View {
        Form {
            Section {
                Picker("Strength", selection: $settings.quickLevel) {
                    Text("Balanced").tag(OptimizeLevel.balanced)
                    Text("Aggressive").tag(OptimizeLevel.aggressive)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Finder Quick Compress")
            } footer: {
                Text("Right-click images in Finder ▸ Services ▸ Quick compress (Ringan). Saves a smaller copy next to the original.")
            }

            Section {
                Toggle("Keep a history of recent runs", isOn: $history.isEnabled)
                LabeledContent(historySummary) {
                    Button("Clear History…") { confirmClearHistory = true }
                        .disabled(history.isEmpty)
                }
            } header: {
                Text("History")
            } footer: {
                Text("Runs are added when you save or copy the results. Only file names and sizes are kept, on this Mac. Watched folders and Finder quick actions aren't included.")
            }
            .confirmationDialog("Clear history?", isPresented: $confirmClearHistory) {
                Button("Clear History", role: .destructive) { history.clear() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes \(history.jobs.count) recent \(history.jobs.count == 1 ? "run" : "runs") and resets the \(formatBytes(history.totalSavedBytes)) saved total. Your files aren't touched.")
            }

            Section {
                LabeledContent("Each action remembers its last settings") {
                    Button("Reset to Defaults…") { confirmReset = true }
                }
            } header: {
                Text("Action Settings")
            }
            .confirmationDialog("Reset all action settings?", isPresented: $confirmReset) {
                Button("Reset to Defaults", role: .destructive) { AppContext.shared.workspace.resetAllSettings() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Target sizes, formats and strengths go back to their defaults.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tools

private struct ToolsPane: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Form {
            Section {
                toolRow("jpegoptim", use: "Smart optimize for JPEG images", found: ExternalTool.jpegoptim != nil)
                toolRow("pngquant", use: "Smart optimize for PNG images", found: ExternalTool.pngquant != nil)
                toolRow("ffmpeg", use: "Video actions", found: ExternalTool.ffmpeg != nil && ExternalTool.ffprobe != nil)
                toolRow("Ghostscript", use: "Smaller PDFs, and PDF to images", found: ExternalTool.gs != nil)
                toolRow("qpdf", use: "Smaller PDFs, and Organize", found: ExternalTool.qpdf != nil)
                LabeledContent {
                    HStack(spacing: 8) {
                        status(found: !app.versionLine.isEmpty)
                        Button("Choose…") { app.chooseExecutable() }
                    }
                } label: {
                    Text("ImageMagick")
                    Text(imageMagickDetail)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(app.versionLine)
                }
            } header: {
                Text("Command-Line Tools")
            } footer: {
                HStack {
                    Text("Installed with Homebrew.")
                    Spacer()
                    Button("Set Up Tools…") { AppContext.shared.showToolSetup() }
                        .controlSize(.small)
                }
            }

            BackgroundModelSections()
        }
        .formStyle(.grouped)
    }

    /// "Image actions · 7.1.2-34" rather than the whole `magick -version` line.
    private var imageMagickDetail: String {
        if app.versionLine.isEmpty { return app.problem ?? "Image actions" }
        let words = app.versionLine.split(separator: " ")
        if let index = words.firstIndex(of: "ImageMagick"), index + 1 < words.count {
            return "Image actions · \(words[index + 1])"
        }
        return "Image actions"
    }

    private func toolRow(_ name: String, use: String, found: Bool) -> some View {
        LabeledContent {
            status(found: found)
        } label: {
            Text(name)
            Text(use)
        }
    }

    @ViewBuilder
    private func status(found: Bool) -> some View {
        if found {
            Text("Installed")
                .foregroundStyle(.secondary)
        } else {
            Label("Not installed", systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Previews

#if DEBUG
private struct SettingsPreviewHost: View {
    let pane: SettingsPane

    var body: some View {
        let context = AppContext.shared
        SettingsPaneView(pane: pane)
            .environmentObject(context.appState)
            .environmentObject(context.settings)
            .environmentObject(context.ruleStore)
            .environmentObject(context.watcher)
            .environmentObject(context.videoRuleStore)
            .environmentObject(context.videoWatcher)
            .environmentObject(context.pdfRuleStore)
            .environmentObject(context.pdfWatcher)
            .environmentObject(context.backgroundModel)
            .environmentObject(context.history)
            .environmentObject(context.updates)
    }
}

#Preview("General") { SettingsPreviewHost(pane: .general) }
#Preview("Watched Folders") { SettingsPreviewHost(pane: .folders) }
#Preview("Actions") { SettingsPreviewHost(pane: .actions) }
#Preview("Tools") { SettingsPreviewHost(pane: .tools) }
#Preview("General · Dark") { SettingsPreviewHost(pane: .general).preferredColorScheme(.dark) }
#endif
