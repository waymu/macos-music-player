import PlayerCore
import SwiftUI

@main
struct ABLoopPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        AudioEngine.prewarm() // first, before AppKit's launch: the audio units load meanwhile (decision 45)
    }

    var body: some Scene {
        // The one window is AppKit's (AppDelegate); closing it quits. This scene opens none: it carries the menus.
        Settings { EmptyView() }
            .commands {
                SidebarCommand(sidebar: appDelegate.sidebar) // View › Show/Hide Sidebar ⌃⌘S
                AppCommands(model: appDelegate.model)
            }
    }
}
