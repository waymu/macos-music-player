import AppKit
import DownloadCore
import DownloadMetadata
import PlayerCore
import SwiftUI

/// App lifecycle hooks SwiftUI doesn't cover: saving playback state on quit, the Dock menu, and audio
/// files opened from Finder.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        let active = model.downloads.activeCount
        if active > 0 {
            let alert = NSAlert()
            alert.messageText = String(localized: "Cancel ^[\(active) download](inflect: true) and quit?")
            alert.informativeText = String(localized: "Songs that already finished downloading are kept.")
            alert.addButton(withTitle: String(localized: "Quit"))
            alert.addButton(withTitle: String(localized: "Don’t Quit"))
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        Log.app.notice("Quitting")
        model.isQuitting = true
        Task {
            // Save playback state and stop downloads, but never let a stuck write keep the app from quitting.
            let saved = await Deadline.run(atMost: .seconds(3)) {
                async let save: Void = model.saveState()
                async let stop: Void = model.downloads.cancelAllForQuit()
                _ = await (save, stop)
            }
            if !saved { Log.app.error("Saving playback state (or stopping downloads) took more than 3 s; quitting without waiting") }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installSpaceKeyMonitor()
        installPasteLinkMonitor()
        #if DEBUG
        // Screenshot tours (UIAuditTourTests): `-SMPAppearance light|dark` regardless of the Mac's own setting.
        switch UserDefaults.standard.string(forKey: "SMPAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        #endif
    }

    /// ⌘V with no text field focused: a YouTube link on the pasteboard opens the download sheet, prefilled. The
    /// pasteboard is only read on this key press. Anything else passes through unchanged.
    private func installPasteLinkMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.charactersIgnoringModifiers == "v",
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  let window = event.window, window.identifier?.rawValue.hasPrefix(WindowID.main) == true,
                  window.attachedSheet == nil, !(window.firstResponder is NSText),
                  let model = self?.model,
                  let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  YouTubeLink(text) != nil
            else { return event }
            model.navigator.showDownloadSheet(prefill: text)
            return nil
        }
    }

    /// Space toggles play/pause in the main window even when a song table has focus (tables consume Space
    /// for type-select before menu key equivalents see it). Text fields and focused buttons keep Space.
    private func installSpaceKeyMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49, // Space
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isDisjoint(with: [.command, .option, .control, .shift]),
                  let window = event.window, window.identifier?.rawValue.hasPrefix(WindowID.main) == true,
                  window.attachedSheet == nil,
                  !(window.firstResponder is NSText), !(window.firstResponder is NSButton),
                  let player = self?.model?.player, player.hasCurrentItem
            else { return event }
            player.togglePlayPause()
            return nil
        }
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
        if player.hasCurrentItem {
            menu.addItem(.separator())
            let stop = menu.addItem(withTitle: String(localized: "Stop After Current Song"), action: #selector(toggleStopAfterCurrentSong), keyEquivalent: "")
            stop.state = player.stopsAfterCurrentSong ? .on : .off
        }
        return menu
    }

    @objc private func toggleStopAfterCurrentSong() { model?.player.stopsAfterCurrentSong.toggle() }
    @objc private func togglePlayPause() { model?.player.togglePlayPause() }
    @objc private func next() { model?.player.next() }
    @objc private func previous() { model?.player.previous() }

    /// Audio files opened from Finder ("Open With"): library songs play next; files outside the library play on
    /// their own (``AppModel/open(_:)``).
    func application(_ application: NSApplication, open urls: [URL]) {
        if let model {
            model.open(urls)
        } else {
            pendingOpenURLs.append(contentsOf: urls) // before the window's task wired up the model
        }
    }

    /// Files opened before the model existed; handed over when it is set.
    private var pendingOpenURLs: [URL] = []

    func attach(_ model: AppModel) {
        self.model = model
        if !pendingOpenURLs.isEmpty {
            model.open(pendingOpenURLs)
            pendingOpenURLs = []
        }
    }
}
