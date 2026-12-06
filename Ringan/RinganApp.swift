import SwiftUI

/// The windows (main, Settings and Help) and the menu bar icon are created by `AppContext`, so Open With,
/// Dock drops, Finder Services and the menu bar can all reuse the same windows. This scene is only here to
/// carry the menu bar commands.
@main
struct RinganApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            RinganCommands(workspace: AppContext.shared.workspace)
        }
    }
}
