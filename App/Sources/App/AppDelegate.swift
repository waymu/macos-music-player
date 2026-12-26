import AppKit
import PlayerCore
import SwiftUI

/// App lifecycle hooks SwiftUI doesn't cover: saving playback state on quit, the Dock menu, and audio
/// files opened from Finder.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        Task {
            // Save playback state, but never let a stuck write keep the app from quitting.
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await model.saveState() }
                group.addTask { try? await Task.sleep(for: .seconds(3)) }
                await group.next()
                group.cancelAll()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // closing the window keeps the music playing
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let player = model?.player else { return nil }
        let menu = NSMenu()
        if let track = player.currentTrack {
            let title = NSMenuItem(title: track.displayTitle, action: nil, keyEquivalent: "")
            title.isEnabled = false
            menu.addItem(title)
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: player.isPlaying ? String(localized: "Pause") : String(localized: "Play"), action: #selector(togglePlayPause), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Next"), action: #selector(next), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Previous"), action: #selector(previous), keyEquivalent: "")
        return menu
    }

    @objc private func togglePlayPause() { model?.player.togglePlayPause() }
    @objc private func next() { model?.player.next() }
    @objc private func previous() { model?.player.previous() }

    /// Audio files opened from Finder ("Open With") are queued after the current song and played.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let model else { return }
        let paths = Set(urls.map(\.libraryPath))
        let ids = model.library.tracksByID.values.filter { paths.contains($0.url.libraryPath) }.map(\.id)
        if ids.isEmpty {
            Log.ui.info("Opened files are not in the library; add their folder to play them.")
        } else {
            model.play(ids)
        }
    }
}
