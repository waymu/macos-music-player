import PlayerCore
import SwiftUI

@main
struct SimpleMusicPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Simple Music Player", id: WindowID.main) {
            MainWindow()
                .withAppEnvironment(model)
                .task {
                    appDelegate.attach(model)
                    await model.start()
                }
        }
        .defaultSize(width: 1200, height: 760)
        .windowToolbarStyle(.unified)
        .commands { AppCommands(model: model) }

        Window("Equalizer", id: WindowID.equalizer) {
            EqualizerView()
                .withAppEnvironment(model)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.topTrailing)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView()
                .withAppEnvironment(model)
        }
    }
}

enum WindowID {
    static let main = "main"
    static let equalizer = "equalizer"
}

extension View {
    /// Injects the app's models into the environment of a scene's root view.
    func withAppEnvironment(_ model: AppModel) -> some View {
        environment(model)
            .environment(model.player)
            .environment(model.library)
            .environment(model.playlists)
            .environment(model.settings)
            .environment(model.navigator)
            .environment(model.sleepTimer)
            .environment(\.artworkProvider, model.artwork)
            .defaultAppStorage(model.defaults)
    }
}
