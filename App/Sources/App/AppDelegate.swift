import AppKit
import PlayerCore

/// App lifecycle hooks SwiftUI doesn't cover: saving on quit, quitting when the window closes, re-reading the folder
/// when the app becomes active, and Space for Play/Pause.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installSpaceKeyMonitor()
        #if DEBUG
        // Screenshot runs: `-SMPAppearance light|dark` regardless of the Mac's own setting.
        switch UserDefaults.standard.string(forKey: "SMPAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        #endif
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Log.app.notice("Quitting")
        model?.isQuitting = true
        model?.saveState()
        return .terminateNow
    }

    /// Closing the window quits (docs/design/v2-simple.md §1).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidBecomeActive(_ notification: Notification) {
        model?.refresh()
    }

    /// A folder dropped on the Dock icon opens like Open Folder… (files are ignored: the app plays folders).
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let folder = urls.first(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }) else { return }
        if let model { model.open(folder) } else { pendingFolder = folder }
    }

    /// A folder opened before the window's task wired up the model.
    var pendingFolder: URL?

    /// Space plays or pauses even when the folder list has focus (lists use Space for type-select before menu key
    /// equivalents see it). Text fields and focused buttons keep Space.
    private func installSpaceKeyMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49, // Space
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isDisjoint(with: [.command, .option, .control, .shift]),
                  let window = event.window, window.attachedSheet == nil,
                  !(window.firstResponder is NSText), !(window.firstResponder is NSButton),
                  let player = self?.model?.player, player.currentTrack != nil
            else { return event }
            player.togglePlayPause()
            return nil
        }
    }
}
