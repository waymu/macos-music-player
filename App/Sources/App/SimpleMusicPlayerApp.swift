import PlayerCore
import SwiftUI

@main
struct SimpleMusicPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The one window is AppKit's (AppDelegate); closing it quits. This scene opens none: it carries the menus.
        Settings { EmptyView() }
            .commands {
                SidebarCommand(sidebar: appDelegate.sidebar) // View › Show/Hide Sidebar ⌃⌘S
                AppCommands(model: appDelegate.model)
            }
    }
}
