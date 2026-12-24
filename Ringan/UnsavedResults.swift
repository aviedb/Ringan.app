import AppKit

// MARK: - Asking before unsaved results are lost

extension Workspace {
    /// Call this before anything that empties the list (closing the window, quitting, opening another kind of file).
    /// Asks what to do with results that aren't saved yet: save them, throw them away, or stop. Returns true when it's
    /// fine to go on. With `keepingFiles` only the waiting results go and the files stay in the list, so results the
    /// user continued with are safe.
    func settleUnsavedResults(keepingFiles: Bool = false) async -> Bool {
        let count = keepingFiles ? min(unsavedResultCount, pendingCount) : unsavedResultCount
        guard count > 0 else { return true }

        if isRunning {
            // Something is being made right now, so there is nothing finished to save.
            let alert = NSAlert()
            alert.messageText = count == 1 ? "Stop and delete the result?" : "Stop and delete the results?"
            alert.informativeText = count == 1 ? "Ringan is still working, and it hasn't been saved yet."
                                               : "Ringan is still working, and they haven't been saved yet."
            alert.addButton(withTitle: "Delete").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            return await answer(to: alert) == .alertFirstButtonReturn
        }

        let alert = NSAlert()
        alert.messageText = count == 1 ? "Save the result first?" : "Save the \(count) results first?"
        alert.informativeText = count == 1 ? "It hasn't been saved yet. If you don't save it, it's deleted."
                                           : "They haven't been saved yet. If you don't save them, they're deleted."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save").hasDestructiveAction = true

        switch await answer(to: alert) {
        case .alertFirstButtonReturn:
            if hasPendingResults {
                if resultsNeedUpdate {
                    guard runBlockedReason == nil, await updateResults() else { return false }
                }
                saveResults()
            }
            // Either is false when a file couldn't be written; a message says so.
            if keepingFiles { return !hasPendingResults }
            saveContinuations()
            return !hasPendingResults && !hasUnsavedResults
        case .alertThirdButtonReturn:
            discardResults()
            if !keepingFiles { forgetContinuations() }
            return true
        default:
            return false
        }
    }

    /// Shows the question as a sheet on the main window, or on its own when that window can't show one.
    private func answer(to alert: NSAlert) async -> NSApplication.ModalResponse {
        if let window = AppContext.shared.mainWindow, window.isVisible, window.attachedSheet == nil {
            return await alert.beginSheetModal(for: window)
        }
        return alert.runModal()
    }
}

/// Holds the main window open while it asks about unsaved results.
@MainActor
final class MainWindowGuard: NSObject, NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let workspace = AppContext.shared.workspace
        guard workspace.hasUnsavedResults else { return true }
        Task { if await workspace.settleUnsavedResults() { sender.close() } }
        return false
    }
}
