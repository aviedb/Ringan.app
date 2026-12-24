import SwiftUI
import AppKit
import Combine

// MARK: - magick location

/// Holds the located `magick` executable for the whole app.
@MainActor
final class AppState: ObservableObject {
    @Published var runner: MagickRunner?
    @Published var versionLine = ""
    @Published var problem: String?

    init() {
        Task { await refresh() }
    }

    func refresh() async {
        guard let url = MagickLocator.locate() else {
            runner = nil
            versionLine = ""
            problem = "ImageMagick wasn't found."
            return
        }
        let candidate = MagickRunner(executable: url)
        do {
            let output = try await candidate.run(["-version"])
            versionLine = output.components(separatedBy: "\n").first ?? ""
            runner = candidate
            problem = nil
        } catch {
            runner = nil
            versionLine = ""
            problem = "Found magick at \(url.path), but couldn't start it: \(error.localizedDescription)"
        }
    }

    func chooseExecutable() {
        let panel = NSOpenPanel()
        panel.message = "Choose the magick file, usually /opt/homebrew/bin/magick"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
        if panel.runModal() == .OK, let url = panel.url {
            MagickLocator.remember(url)
            Task { await refresh() }
        }
    }
}

// MARK: - Shared objects and windows

/// One place that owns everything the main window, the menu bar, the folder watcher and the
/// Finder services share.
@MainActor
final class AppContext {
    static let shared = AppContext()

    let appState = AppState()
    let settings = AppSettings()
    let ruleStore = RuleStore()
    let videoRuleStore = VideoRuleStore()
    let pdfRuleStore = PDFRuleStore()
    /// The optional Remove background model: its download, install and removal.
    let backgroundModel = BackgroundModelStore()
    /// Finished runs and the bytes they saved, shown in the empty main window.
    let history = JobHistory()
    /// In-app updates (Sparkle). Starts checking on its own schedule as soon as it's created.
    let updates = UpdateController()
    lazy var workspace: Workspace = {
        let workspace = Workspace(app: appState)
        workspace.history = history
        return workspace
    }()
    lazy var watcher = WatchManager(app: appState, store: ruleStore, settings: settings)
    /// Video folders have their own list and their own queue. "Pause folder watching" pauses both image and video watching.
    lazy var videoWatcher: VideoWatchManager = {
        let manager = VideoWatchManager(store: self.videoRuleStore)
        self.watcher.$isPaused
            .sink { [weak manager] paused in manager?.isPaused = paused }
            .store(in: &self.cancellables)
        return manager
    }()
    /// PDF folders have their own list and queue. "Pause folder watching" pauses all three watchers.
    lazy var pdfWatcher: PDFWatchManager = {
        let manager = PDFWatchManager(store: self.pdfRuleStore)
        self.watcher.$isPaused
            .sink { [weak manager] paused in manager?.isPaused = paused }
            .store(in: &self.cancellables)
        return manager
    }()

    private(set) var mainWindow: NSWindow?
    private let mainWindowGuard = MainWindowGuard()
    private var settingsWindow: NSWindow?
    private var settingsTabs: SettingsTabController?
    private var helpWindow: NSWindow?
    private var toolSetupWindow: NSWindow?
    /// Which topic the Help window shows.
    let help = HelpNavigator()
    private var pasteMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        // Re-evaluate the Dock icon whenever the setting changes, or the menu bar icon is toggled
        // (that toggle lives in UserDefaults too).
        settings.$dockMode
            .sink { [weak self] _ in
                Task { @MainActor in self?.updateActivationPolicy() }
            }
            .store(in: &cancellables)

        settings.$showFloatingPreview
            .sink { enabled in
                Task { @MainActor in FloatingPreview.shared.isEnabled = enabled }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateActivationPolicy()
                    StatusItemController.shared.update()
                }
            }
            .store(in: &cancellables)

        installPasteShortcut()
    }

    /// True while relaunching would interrupt or lose something: a run in the main window, unsaved results,
    /// a watched folder in the middle of a file, or the Remove background model downloading.
    /// Updates wait for this to be false before relaunching.
    var isBusy: Bool {
        workspace.isRunning || workspace.hasPendingResults
            || watcher.isProcessing || videoWatcher.isProcessing || pdfWatcher.isProcessing
            || backgroundModel.isBusy
    }

    // MARK: Paste (⌘V)

    /// The windows are plain NSWindows (no SwiftUI window scene), so the app has no Edit menu and nothing
    /// would receive ⌘V. This catches the shortcut in the main window, unless a text field is being edited.
    private func installPasteShortcut() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // nil means the key press was handled here.
            return MainActor.assumeIsolated { self.handleEscapeKey(event) == nil ? nil : self.handlePasteShortcut(event) }
        }
    }

    private func handleEscapeKey(_ event: NSEvent) -> NSEvent? {
        guard event.keyCode == 53,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
              let window = event.window, window === mainWindow,
              window.attachedSheet == nil,
              !(window.firstResponder is NSText) else { return event }
        return workspace.handleEscape(confirm: settings.confirmEscToClear) ? nil : event
    }

    private func handlePasteShortcut(_ event: NSEvent) -> NSEvent? {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "v",
              let window = event.window, window === mainWindow,
              !(window.firstResponder is NSText) else { return event }
        workspace.pasteFromClipboard()
        return nil
    }

    // MARK: Dock icon

    /// The app starts as a background app (LSUIElement). Depending on the Dock setting it becomes a normal
    /// app, with a Dock icon and menus, only while a window is open, always, or never.
    func updateActivationPolicy() {
        let menuBarIconShown = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true
        var mode = settings.dockMode
        // Never leave the app with no way to reach it.
        if mode == .never && !menuBarIconShown { mode = .whileOpen }

        let windows = [mainWindow, settingsWindow, helpWindow, toolSetupWindow]
        let windowOpen = windows.contains { ($0?.isVisible ?? false) || ($0?.isMiniaturized ?? false) } || NSApp.isHidden

        let desired: NSApplication.ActivationPolicy
        switch mode {
        case .always: desired = .regular
        case .never: desired = .accessory
        case .whileOpen: desired = windowOpen ? .regular : .accessory
        }
        if NSApp.activationPolicy() != desired {
            NSApp.setActivationPolicy(desired)
        }
    }

    private func bringToFront() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: Windows

    /// Windows are free-form: the SwiftUI content imposes no size, only a small minimum, so they can be tiled
    /// into any corner by a window manager. The minimum is set on the content, because the hosting controller
    /// resets a `contentMinSize` set on the window to zero.
    private func makeWindow<Content: View>(title: String,
                                           size: NSSize,
                                           minSize: NSSize,
                                           autosaveName: String,
                                           unifiedToolbar: Bool = false,
                                           content: Content) -> NSWindow {
        let hosting = NSHostingController(rootView: content.frame(minWidth: minSize.width, maxWidth: .infinity,
                                                                  minHeight: minSize.height, maxHeight: .infinity))
        hosting.sizingOptions = [.minSize]
        if unifiedToolbar {
            // Lets the SwiftUI `.toolbar` fill the window's toolbar, and the sidebar run up under the title bar.
            hosting.sceneBridgingOptions = [.toolbars]
        }

        let window = NSWindow(contentViewController: hosting)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        if unifiedToolbar {
            window.styleMask.insert(.fullSizeContentView)
            window.toolbarStyle = .unified
        }
        window.isReleasedWhenClosed = false
        // The same window object is shown again every time, so macOS would send you back to the desktop (Space)
        // it was last on. This makes it open on the desktop you are on now, and not be restored to an old one.
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.isRestorable = false
        window.setContentSize(size)
        if !window.setFrameUsingName(autosaveName) {
            window.center()
        }
        window.setFrameAutosaveName(autosaveName)

        // When the last window closes, the Dock icon goes away again (in "only while open" mode).
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                               object: window,
                                               queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                Task { @MainActor in self?.updateActivationPolicy() }
            }
        }
        return window
    }

    private func present(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // Show the window even if macOS refuses to make this app the active one (for example right after Xcode starts it).
        window.orderFrontRegardless()
        updateActivationPolicy()
        Task { @MainActor in
            self.bringToFront()
            window.makeKeyAndOrderFront(nil)
        }
    }

    func showMainWindow() {
        if mainWindow == nil {
            let root = RootView()
                .environmentObject(appState)
                .environmentObject(workspace)
                .environmentObject(backgroundModel)
                .environmentObject(history)
            mainWindow = makeWindow(title: "Ringan",
                                    size: NSSize(width: 1180, height: 760),
                                    minSize: NSSize(width: 480, height: 420),
                                    autosaveName: "RinganMainWindow",
                                    unifiedToolbar: true,
                                    content: root)
            // Asks first when results aren't saved yet.
            mainWindow?.delegate = mainWindowGuard
            // Closing the window (⌘W or the red button) forgets every image and video, so the next time starts clean.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                   object: mainWindow,
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in self?.workspace.resetForClosedWindow() }
            }
        }
        if let window = mainWindow {
            workspace.cancelPendingClear()
            present(window)
        }
    }

    /// The Settings window: native toolbar tabs, one per `SettingsPane`. Opens on the last pane used, or on `pane`.
    func showSettings(pane: SettingsPane? = nil) {
        if settingsTabs == nil {
            let tabs = SettingsTabController()
            tabs.tabStyle = .toolbar
            tabs.transitionOptions = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                ? [.allowUserInteraction]
                : [.crossfade, .allowUserInteraction]
            for item in SettingsPane.allCases {
                let hosting = NSHostingController(rootView: settingsEnvironment(SettingsPaneView(pane: item)))
                hosting.sizingOptions = [.preferredContentSize]
                hosting.title = item.title
                let tab = NSTabViewItem(viewController: hosting)
                tab.label = item.title
                tab.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.title)
                tabs.addTabViewItem(tab)
            }
            tabs.selectedTabViewItemIndex = UserDefaults.standard.integer(forKey: SettingsTabController.lastPaneKey)
                .clamped(to: 0...(SettingsPane.allCases.count - 1))

            let window = NSWindow(contentViewController: tabs)
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.isRestorable = false
            window.center()
            window.setFrameAutosaveName("RinganSettingsPanes")
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                   object: window,
                                                   queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    Task { @MainActor in self?.updateActivationPolicy() }
                }
            }
            settingsTabs = tabs
            settingsWindow = window
        }
        if let pane { settingsTabs?.selectedTabViewItemIndex = pane.rawValue }
        if let window = settingsWindow { present(window) }
    }

    private func settingsEnvironment<V: View>(_ view: V) -> some View {
        view
            .environmentObject(appState)
            .environmentObject(settings)
            .environmentObject(ruleStore)
            .environmentObject(watcher)
            .environmentObject(videoRuleStore)
            .environmentObject(videoWatcher)
            .environmentObject(pdfRuleStore)
            .environmentObject(pdfWatcher)
            .environmentObject(backgroundModel)
            .environmentObject(history)
            .environmentObject(updates)
    }

    /// The Help window: what Ringan can do, every keyboard shortcut, tips and troubleshooting.
    func showHelp(topic: HelpTopic? = nil) {
        if let topic { help.topic = topic }
        if helpWindow == nil {
            let root = HelpView()
                .environmentObject(help)
                .environmentObject(appState)
            helpWindow = makeWindow(title: "Ringan Help",
                                    size: NSSize(width: 900, height: 640),
                                    minSize: NSSize(width: 720, height: 420),
                                    autosaveName: "RinganHelpWindow",
                                    unifiedToolbar: true,
                                    content: root)
        }
        if let window = helpWindow { present(window) }
    }

    /// The setup wizard: what Ringan needs from Homebrew and how to install it.
    /// Help ▸ Set Up Tools…, and once on the first launch if a tool is missing.
    func showToolSetup() {
        if toolSetupWindow == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
            window.title = "Set Up Ringan"
            window.isReleasedWhenClosed = false
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.isRestorable = false
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                   object: window,
                                                   queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    Task { @MainActor in self?.updateActivationPolicy() }
                }
            }
            toolSetupWindow = window
        }
        guard let window = toolSetupWindow else { return }
        if !window.isVisible {
            // A fresh wizard each time, so it starts from what is installed now.
            let hosting = NSHostingController(rootView: ToolSetupView { [weak window] in window?.close() })
            hosting.sizingOptions = .preferredContentSize
            window.contentViewController = hosting
            window.center()
        }
        present(window)
    }

    private static let offeredToolSetupKey = "offeredToolSetup"

    /// On the first launch only: opens the setup wizard if any tool is missing.
    func offerToolSetupOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.offeredToolSetupKey) else { return }
        defaults.set(true, forKey: Self.offeredToolSetupKey)
        if !ToolSetupStatus.detect().isComplete { showToolSetup() }
    }

    /// Silent Finder actions: process right away with no window and save next to the originals.
    /// A floating card shows the progress and the result.
    func runQuick(_ urls: [URL], action: ImageAction) {
        let files = ImageFiles.collect(from: urls).files
        guard let first = files.first else { return }

        let label = files.count == 1 ? first.lastPathComponent : "\(files.count) images"
        let card = FloatingPreview.shared.begin(url: first, name: label)

        guard let runner = appState.runner else {
            FloatingPreview.shared.finish(card, .failed("ImageMagick wasn't found."))
            return
        }

        var processorSettings = ProcessorSettings()
        processorSettings.optimize = settings.quickOptimize
        let processor = ImageProcessor(runner: runner)

        Task {
            var reserved = Set<String>()
            var done = 0
            var skipped = 0
            var failed = 0
            var totalIn: Int64 = 0
            var totalOut: Int64 = 0
            var lastOutput: URL?
            var lastNote = ""
            var lastProblem = ""

            for url in files {
                do {
                    let status = try await processor.process(
                        job: ImageJob(url: url, byteSize: fileSize(url)),
                        action: action,
                        settings: processorSettings,
                        outputDirectory: nil,
                        reserved: &reserved)
                    if case .done(let output, let inBytes, let outBytes, let note) = status {
                        done += 1
                        totalIn += inBytes
                        totalOut += outBytes
                        lastOutput = output
                        lastNote = note
                    }
                } catch is ItemSkip {
                    skipped += 1
                } catch {
                    failed += 1
                    lastProblem = error.localizedDescription
                }
            }

            if done > 0 {
                var detail = files.count > 1 ? "\(done) done" : lastNote
                if skipped > 0 { detail += ", \(skipped) skipped" }
                if failed > 0 { detail += ", \(failed) failed" }
                FloatingPreview.shared.finish(card, .saved(inBytes: totalIn, outBytes: totalOut,
                                                           detail: detail, reveal: lastOutput))
            } else if failed > 0 {
                FloatingPreview.shared.finish(card, .failed(lastProblem))
            } else {
                FloatingPreview.shared.finish(card, .unchanged("Nothing to do"))
            }
        }
    }
}

// MARK: - App delegate: launch, Dock icon, Open With

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let context = AppContext.shared
        NSApp.servicesProvider = ServicesProvider.shared
        NSUpdateDynamicServices()
        // Unsaved results, pasted pictures or work folders that an earlier run left in the temporary folder.
        Workspace.removeTemporaryFiles()
        context.updateActivationPolicy()
        StatusItemController.shared.update()
        _ = context.watcher                    // creating these starts the folder watchers
        _ = context.videoWatcher
        _ = context.pdfWatcher
        if context.settings.showWindowAtLaunch {
            context.showMainWindow()
        }
        context.offerToolSetupOnFirstLaunch()
    }

    /// Finder: right-click ▸ Open With ▸ Ringan, or dropping files on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        let context = AppContext.shared
        context.workspace.add(urls)
        context.showMainWindow()
    }

    /// Clicking the Dock icon when no window is open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppContext.shared.showMainWindow() }
        return false
    }

    /// Closing the window must not quit the app: folder watching keeps running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Quitting deletes results that aren't saved yet, so ask first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let context = AppContext.shared
        guard context.workspace.hasUnsavedResults else { return .terminateNow }
        context.showMainWindow()
        Task { sender.reply(toApplicationShouldTerminate: await context.workspace.settleUnsavedResults()) }
        return .terminateLater
    }

    /// Leave nothing behind in the temporary folder.
    func applicationWillTerminate(_ notification: Notification) {
        AppContext.shared.workspace.cleanUpOnQuit()
    }
}

// MARK: - Finder right-click: Services

/// Receives the entries declared under NSServices in Ringan-Info.plist.
/// Each method name here matches an NSMessage value there.
@MainActor
final class ServicesProvider: NSObject {
    static let shared = ServicesProvider()

    private func urls(from pasteboard: NSPasteboard) -> [URL] {
        let objects = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true])
        return (objects as? [URL]) ?? []
    }

    private func openInWindow(_ pasteboard: NSPasteboard, action: ImageAction?) {
        let files = urls(from: pasteboard)
        guard !files.isEmpty else { return }
        let context = AppContext.shared
        let workspace = context.workspace
        context.showMainWindow()
        guard let action, action != workspace.action, workspace.hasPendingResults else {
            workspace.add(files)
            if let action, !workspace.isRunning { workspace.choose(action) }
            return
        }
        // Results of another action are waiting, and they can't stay while the action changes.
        Task {
            guard await workspace.settleUnsavedResults(keepingFiles: true), !workspace.isRunning else { return }
            workspace.discardResults()
            workspace.add(files)
            workspace.choose(action)
        }
    }

    @objc func openService(_ pasteboard: NSPasteboard, userData: String,
                           error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        openInWindow(pasteboard, action: nil)
    }

    @objc func compressService(_ pasteboard: NSPasteboard, userData: String,
                               error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        openInWindow(pasteboard, action: .compress)
    }

    @objc func convertService(_ pasteboard: NSPasteboard, userData: String,
                              error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        openInWindow(pasteboard, action: .convert)
    }

    @objc func cropService(_ pasteboard: NSPasteboard, userData: String,
                           error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        openInWindow(pasteboard, action: .crop)
    }

    @objc func resizeService(_ pasteboard: NSPasteboard, userData: String,
                             error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        openInWindow(pasteboard, action: .resize)
    }

    @objc func quickCompressService(_ pasteboard: NSPasteboard, userData: String,
                                    error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        AppContext.shared.runQuick(urls(from: pasteboard), action: .optimize)
    }

    @objc func quickCleanService(_ pasteboard: NSPasteboard, userData: String,
                                 error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        AppContext.shared.runQuick(urls(from: pasteboard), action: .metadata)
    }
}

/// Remembers which Settings pane was open last.
final class SettingsTabController: NSTabViewController {
    static let lastPaneKey = "lastSettingsPane"

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        UserDefaults.standard.set(selectedTabViewItemIndex, forKey: Self.lastPaneKey)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
