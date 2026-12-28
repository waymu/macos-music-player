import PlayerCore
import SwiftUI

@main
struct SimpleMusicPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        // One window; closing it quits (AppDelegate).
        Window("Simple Music Player", id: "main") {
            MainWindow()
                .environment(model)
                .environment(model.player)
                .environment(model.browser)
                .environment(model.loops)
                .defaultAppStorage(model.defaults) // test runs keep the bar's height to themselves
                .task {
                    appDelegate.model = model
                    await model.start(opening: appDelegate.pendingFolder)
                    appDelegate.pendingFolder = nil
                }
        }
        .defaultSize(width: 900, height: 720)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands() // View › Show/Hide Sidebar ⌃⌘S
            AppCommands(model: model)
        }
    }
}
