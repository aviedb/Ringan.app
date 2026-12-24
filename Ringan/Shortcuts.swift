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
            Entry(keys: "⌘V", title: "Paste files or images"),
            Entry(keys: "⌘Y  or  Space", title: "Quick Look the selected file, or its result"),
            Entry(keys: "⌘[  ⌘]", title: "Select the previous or next file"),
            Entry(keys: "↑  ↓", title: "Move through the file list"),
            Entry(keys: "⌫", title: "Remove the selected file from the list"),
            Entry(keys: "⇧⌘⌫", title: "Clear all files"),
            Entry(keys: "Esc  Esc", title: "Clear all files (once is enough if you change it in Settings)"),
            Entry(keys: "⌘Z", title: "Bring back cleared files, or undo a page change in Organize")
        ]),
        Group(title: "Actions", entries: [
            Entry(keys: "⌘1 … ⌘9", title: "Switch to an action, in the order they're listed"),
            Entry(keys: "⇧⌘I", title: "Switch to Create icons"),
            Entry(keys: "⌘0", title: "Show all actions"),
            Entry(keys: "↩  or  ⌘↩", title: "Run the action, or update the results after a change"),
            Entry(keys: "⌘.", title: "Cancel a run (stops after the current file)")
        ]),
        Group(title: "Video Edit", entries: [
            Entry(keys: "Space", title: "Play or pause (for Quick Look, use ⌘Y)"),
            Entry(keys: "←  →", title: "One frame back or forward (⇧ for one second)"),
            Entry(keys: "I  O", title: "Start or end the clip at the playhead"),
            Entry(keys: "⌘B", title: "Split the clip at the playhead"),
            Entry(keys: "⌫", title: "Remove the clip under the playhead")
        ]),
        Group(title: "Results", entries: [
            Entry(keys: "⌘S  or  ↩", title: "Save the results"),
            Entry(keys: "⇧⌘C", title: "Copy the results, to paste into another app"),
            Entry(keys: "⇧⌘K", title: "Use the results in another action"),
            Entry(keys: "⌘+  ⌘−", title: "Zoom in or out (Remove background and PDFs)"),
            Entry(keys: "Page Up  Page Down", title: "Show the previous or next page of a PDF")
        ]),
        Group(title: "Window", entries: [
            Entry(keys: "⌘,", title: "Settings"),
            Entry(keys: "⌘?", title: "This help"),
            Entry(keys: "⌘W", title: "Close the window and clear the list (Ringan asks about unsaved results first)")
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
            key("z", enabled: workspace.canUndo) { workspace.undo() }

            ForEach(1..<10) { number in
                key(KeyEquivalent(Character("\(number)")), enabled: workspace.canSwitchAction) {
                    workspace.chooseAction(number: number)
                }
            }
            key("i", [.command, .shift], enabled: workspace.canSwitchAction && workspace.activeKind == .image) {
                workspace.choose(.icons)
            }
            key("0", enabled: workspace.canSwitchAction) { workspace.showAllActions() }

            key(.return, enabled: workspace.canRunOrUpdate) { Task { await workspace.runOrUpdate() } }
            key("s", enabled: workspace.canSaveResults) { workspace.saveResults() }
            key("c", [.command, .shift], enabled: workspace.canSaveResults) { workspace.copyResultsToClipboard() }
            key("k", [.command, .shift], enabled: workspace.canUseResults) { workspace.useResults() }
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
                .disabled(!workspace.canSaveResults)
            Button("Copy Results") { workspace.copyResultsToClipboard() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!workspace.canSaveResults)
            Button("Continue with Results") { workspace.useResults() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(!workspace.canUseResults)
            Button("Discard Results") { workspace.discardResults() }
                .disabled(!workspace.canDiscardResults)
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
            Button(workspace.joinedResultOnShow == nil ? "Remove Selected File"
                   : workspace.hasPendingResults ? "Discard Selected Result" : "Remove Selected Result") {
                workspace.removeSelected()
            }
                .disabled(workspace.selectedItem == nil || workspace.isRunning)
            Button("Clear All Files") { workspace.clearAll(undoable: true) }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(workspace.items.isEmpty || workspace.isRunning)
            Button("Restore Cleared Files") { workspace.undoClear() }
                .disabled(workspace.clearedSnapshot == nil || workspace.isRunning)
        }

        CommandMenu("Action") {
            Button(workspace.needsUpdateBeforeSaving ? "Update Results" : "Run") { Task { await workspace.runOrUpdate() } }
                .keyboardShortcut(.return)
                .disabled(!workspace.canRunOrUpdate)
            Button("Cancel") { workspace.cancel() }
                .keyboardShortcut(".")
                .disabled(!workspace.isRunning)
            Divider()
            ForEach(Array(workspace.actionTitlesInOrder.enumerated()), id: \.offset) { index, entry in
                Button {
                    workspace.chooseAction(number: index + 1)
                } label: {
                    Label(entry.title, systemImage: entry.symbol)
                }
                // The tenth is Create icons.
                .keyboardShortcut(index < 9 ? KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                                            : KeyboardShortcut("i", modifiers: [.command, .shift]))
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
