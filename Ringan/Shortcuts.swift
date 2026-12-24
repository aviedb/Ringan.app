import SwiftUI
import AppKit

// MARK: - Every keyboard shortcut, in one place

/// The list the Help window shows. Keep it in step with `KeyboardShortcutsLayer` and `RinganCommands`.
enum ShortcutCatalog {
    struct Entry: Identifiable {
        let keys: String
        let title: String
        var id: String { keys + title }
    }

    struct Group: Identifiable {
        let title: String
        let entries: [Entry]
        var id: String { title }
    }

    static let groups: [Group] = [
        Group(title: "Files", entries: [
            Entry(keys: "⌘O", title: "Add files"),
            Entry(keys: "⌘V", title: "Paste pictures or files from the clipboard"),
            Entry(keys: "⌘Y  or  Space", title: "Quick Look the selected file (its result, once there is one)"),
            Entry(keys: "⌘[  ⌘]", title: "Select the previous or next file"),
            Entry(keys: "↑  ↓", title: "Move through the file list"),
            Entry(keys: "⌫", title: "Remove the selected file from the list"),
            Entry(keys: "⇧⌘⌫", title: "Clear all files"),
            Entry(keys: "Esc  Esc", title: "Clear all files (press twice, or once if turned off in Settings)"),
            Entry(keys: "⌘Z", title: "Undo clearing the files")
        ]),
        Group(title: "Actions", entries: [
            Entry(keys: "⌘1 … ⌘9", title: "Switch to an action, in the order shown on the start screen"),
            Entry(keys: "⌘0", title: "Show all actions"),
            Entry(keys: "↩  or  ⌘↩", title: "Run the action"),
            Entry(keys: "⌘.", title: "Cancel a run (stops after the current file)")
        ]),
        Group(title: "Video Edit", entries: [
            Entry(keys: "Space", title: "Play or pause the edit (instead of Quick Look; ⌘Y still opens it)"),
            Entry(keys: "←  →", title: "One frame back or forward (⇧ for one second)"),
            Entry(keys: "I  O", title: "Start or end the clip at the playhead"),
            Entry(keys: "⌘B", title: "Split the clip at the playhead"),
            Entry(keys: "⌫", title: "Remove the clip under the playhead")
        ]),
        Group(title: "Results", entries: [
            Entry(keys: "⌘S  or  ↩", title: "Save the results"),
            Entry(keys: "⇧⌘C", title: "Copy the results, to paste into another app")
        ]),
        Group(title: "Window", entries: [
            Entry(keys: "⌘,", title: "Settings"),
            Entry(keys: "⌘?", title: "This help"),
            Entry(keys: "⌘W", title: "Close the window (the file list is cleared)")
        ])
    ]
}

// MARK: - Shortcuts that work in the main window

/// Invisible buttons that carry the main window's keyboard shortcuts. They work whether or not the menu bar is
/// showing (Ringan can run without a Dock icon, and then it has no menus).
struct KeyboardShortcutsLayer: View {
    let addFiles: () -> Void
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        let hasFiles = !workspace.items.isEmpty
        let idle = !workspace.isRunning

        ZStack {
            key("o", enabled: idle, addFiles)
            key("y", enabled: hasFiles) { workspace.toggleQuickLook() }
            key("[", enabled: hasFiles) { workspace.selectPrevious() }
            key("]", enabled: hasFiles) { workspace.selectNext() }
            key(.delete, [.command, .shift], enabled: hasFiles && idle) { workspace.clearAll(undoable: true) }
            key("z", enabled: workspace.clearedSnapshot != nil && idle) { workspace.undoClear() }

            ForEach(1..<10) { number in
                key(KeyEquivalent(Character("\(number)")), enabled: workspace.canSwitchAction) {
                    workspace.chooseAction(number: number)
                }
            }
            key("0", enabled: workspace.canSwitchAction) { workspace.showAllActions() }

            key(.return, enabled: idle && workspace.hasAction && !workspace.hasPendingResults
                && workspace.runBlockedReason == nil && workspace.runCount > 0) {
                Task { await workspace.run() }
            }
            key("s", enabled: idle && workspace.hasPendingResults) { workspace.saveResults() }
            key("c", [.command, .shift], enabled: workspace.hasPendingResults) { workspace.copyResultsToClipboard() }
            key("/", [.command, .shift], enabled: true) { AppContext.shared.showHelp() }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func key(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command,
                     enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button("", action: action)
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(!enabled)
    }
}

// MARK: - Menu bar commands

/// The same shortcuts in the menu bar, so they can be found there. Shown while Ringan has a Dock icon.
struct RinganCommands: Commands {
    @ObservedObject var workspace: Workspace

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { AppContext.shared.updates.checkForUpdates() }
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { AppContext.shared.showSettings() }
                .keyboardShortcut(",")
        }

        CommandGroup(replacing: .newItem) {
            Button("Add Files…") {
                AppContext.shared.showMainWindow()
                workspace.requestAddFiles()
            }
            .keyboardShortcut("o")
            .disabled(workspace.isRunning)
            Button("Paste Files") {
                AppContext.shared.showMainWindow()
                workspace.pasteFromClipboard()
            }
            .disabled(workspace.isRunning)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w")
            Divider()
            Button("Save Results") { workspace.saveResults() }
                .keyboardShortcut("s")
                .disabled(!workspace.hasPendingResults || workspace.isRunning)
            Button("Copy Results") { workspace.copyResultsToClipboard() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!workspace.hasPendingResults)
            Button("Discard Results") { workspace.discardResults() }
                .disabled(!workspace.hasPendingResults || workspace.isRunning)
            Button("Continue with Results") { workspace.continueWithPendingResults() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(!workspace.hasPendingResults || workspace.isRunning || !workspace.canContinueWithResults)
            Divider()
            Button("Show Results in Finder") { workspace.revealResults() }
                .disabled(!workspace.hasResults || workspace.hasPendingResults)
            Divider()
            Button("Quick Look") { workspace.toggleQuickLook() }
                .keyboardShortcut("y")
                .disabled(workspace.selectedItem == nil)
            Button("Previous File") { workspace.selectPrevious() }
                .keyboardShortcut("[")
                .disabled(workspace.items.isEmpty)
            Button("Next File") { workspace.selectNext() }
                .keyboardShortcut("]")
                .disabled(workspace.items.isEmpty)
            Divider()
            Button("Remove Selected File") { workspace.removeSelected() }
                .disabled(workspace.selectedItem == nil || workspace.isRunning)
            Button("Clear All Files") { workspace.clearAll(undoable: true) }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(workspace.items.isEmpty || workspace.isRunning)
            Button("Restore Cleared Files") { workspace.undoClear() }
                .disabled(workspace.clearedSnapshot == nil || workspace.isRunning)
        }

        CommandMenu("Action") {
            Button("Run") { Task { await workspace.run() } }
                .keyboardShortcut(.return)
                .disabled(workspace.isRunning || !workspace.hasAction || workspace.hasPendingResults
                          || workspace.runBlockedReason != nil || workspace.runCount == 0)
            Button("Cancel") { workspace.cancel() }
                .keyboardShortcut(".")
                .disabled(!workspace.isRunning)
            Divider()
            ForEach(Array(workspace.actionTitlesInOrder.enumerated()), id: \.offset) { index, entry in
                // Only the first nine have a shortcut.
                Button {
                    workspace.chooseAction(number: index + 1)
                } label: {
                    Label(entry.title, systemImage: entry.symbol)
                }
                .keyboardShortcut(index < 9 ? KeyboardShortcut(KeyEquivalent(Character("\(index + 1)"))) : nil)
                .disabled(!workspace.canSwitchAction)
            }
            Divider()
            Button("All Actions") { workspace.showAllActions() }
                .keyboardShortcut("0")
                .disabled(!workspace.canSwitchAction)
        }

        CommandGroup(replacing: .help) {
            Button("Ringan Help") { AppContext.shared.showHelp() }
                .keyboardShortcut("?")
            Button("Keyboard Shortcuts") { AppContext.shared.showHelp(topic: .shortcuts) }
            Divider()
            Button("Set Up Tools…") { AppContext.shared.showToolSetup() }
        }
    }
}
