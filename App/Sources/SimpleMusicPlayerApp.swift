import SwiftUI
import PlayerCore

@main
struct SimpleMusicPlayerApp: App {
    var body: some Scene {
        Window("Simple Music Player", id: "main") {
            Text("Simple Music Player")
                .frame(minWidth: 800, minHeight: 500)
        }
    }
}
