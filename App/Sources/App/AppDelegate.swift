import AppKit
import PlayerCore

/// The app's model and its one window, and the lifecycle hooks SwiftUI doesn't cover: saving on quit, quitting when the
/// window closes, re-reading the folder when the app becomes active, and keys handled before the menus (Space, the
/// Controls shortcuts).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    lazy var model = AppModel()
    let sidebar = SidebarState()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.prepareAudio() // first: its loading is over before the window shows
        installKeyMonitor()
        #if DEBUG
        // Screenshot runs: `-SMPAppearance light|dark` regardless of the Mac's own setting.
        switch UserDefaults.standard.string(forKey: "SMPAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        #endif
        makeWindow()
        Task {
            await model.start(opening: pendingFolder) { [weak self] in self?.showWindow() }
            pendingFolder = nil
        }
    }

    /// The one window (docs/design/v2-simple.md §1), in AppKit: a SwiftUI window would work out its whole content's size
    /// limits again on every change (§8). It keeps the frame the window had (the same autosave name as before). It's
    /// shown once the sidebar's saved reads are in (``showWindow()``).
    private func makeWindow() {
        NSWindow.allowsAutomaticWindowTabbing = false // one window: no tab items in the menus
        // Deferred: nothing is drawn for it until it's shown, so its first frame (with the saved reads) is drawn once.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 692),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true
        )
        window.identifier = NSUserInterfaceItemIdentifier("main") // the key monitor and the window lookups go by it
        window.title = "" // the selected folder's name once there is one, never the app's (the HIG)
        window.isReleasedWhenClosed = false
        window.contentViewController = WindowLayoutController(app: model, sidebar: sidebar)
        // At least 900 × 600 pt with the title bar (its content reaches under it): it fits a 13" Mac at Larger Text
        // with the Dock shown (DEFAULT TAKEN). The bar keeps its height; the sidebar and the list shrink.
        window.contentMinSize = NSSize(width: 900, height: 600)
        window.setContentSize(NSSize(width: 900, height: Self.firstHeight(visible: NSScreen.main?.visibleFrame.height)))
        window.center()
        window.setFrameAutosaveName("main")
        if window.frame.width < 900 || window.frame.height < 600 { // a saved frame from elsewhere never goes below it
            window.setContentSize(NSSize(width: max(window.frame.width, 900), height: max(window.frame.height, 600)))
        }
        self.window = window
        model.browser.follow(model.player)
    }

    /// Shows the window, its first frame with the sidebar's tree and the list from the saved reads (decision 45).
    private func showWindow() {
        guard let window, !window.isVisible else { return }
        window.makeKeyAndOrderFront(nil)
        primeMenuSearch()
        // The saved state was damaged and set aside: said once, at launch (§3).
        if model.store.recoveredFromDamage {
            let alert = NSAlert()
            alert.messageText = String(localized: "Your saved loops couldn’t be opened, so the app started fresh. The old file was kept.")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.beginSheetModal(for: window)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Log.app.notice("Quitting")
        model.saveState()
        return .terminateNow
    }

    /// Closing the window quits (docs/design/v2-simple.md §1).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refresh()
    }

    /// A folder dropped on the Dock icon opens like Open Folder… (files are ignored: the app plays folders).
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let folder = urls.first(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }) else { return }
        // Once the start has begun, at once: a folder opened while it restores the last file isn't left pending.
        if model.started { model.open(folder) } else { pendingFolder = folder }
    }

    /// The window's height at first (no saved frame yet): 692 pt, or what the screen leaves beside the menu bar and the
    /// Dock, but never below the 600 pt minimum.
    static func firstHeight(visible: CGFloat?) -> CGFloat {
        max(600, min(692, visible ?? 692))
    }

    /// A folder opened before the model's start began.
    var pendingFolder: URL?

    /// Keys handled before AppKit's menu search, in the main window: Space plays or pauses even when the track list
    /// has focus (lists use Space for type-select before menu key equivalents see it), and the Controls shortcuts,
    /// Show/Hide Sidebar, Undo, Redo and the plain arrows run without the search's cost (``ControlShortcut``). Text
    /// fields and focused buttons keep Space; a shortcut whose menu item is disabled goes on as usual.
    private func installKeyMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let model = self?.model, let window = event.window, window.identifier?.rawValue.hasPrefix("main") == true,
                  window.attachedSheet == nil, NSApp.modalWindow == nil
            else { return event }
            if let shortcut = ControlShortcut(event) {
                guard shortcut.takesKeyPress(model) else { return event }
                shortcut.perform(model)
                return nil
            }
            if event.charactersIgnoringModifiers?.lowercased() == "s",
               event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .control] {
                self?.sidebar.toggle() // View › Show/Hide Sidebar (⌃⌘S)
                return nil
            }
            // To the focused list, slider or waveform at once: no menu item uses a plain arrow, nor a plain Return or Enter on
            // the track list (it plays the row; AppKit's menu search first would cost ~4 ms of the action, §8). Return
            // anywhere else (a field, a stepper, a default button) goes the usual way.
            if Self.isPlainArrow(event) || Self.playsRowAtOnce(event, firstResponder: window.firstResponder) {
                window.sendEvent(event)
                return nil
            }
            if let undo = Self.undoKey(event) { // Edit › Undo and Redo: sent along the responder chain, as their items send them
                guard let manager = window.undoManager, undo ? manager.canUndo : manager.canRedo,
                      NSApp.sendAction(undo ? Selector(("undo:")) : Selector(("redo:")), to: nil, from: nil)
                else { return event }
                return nil
            }
            guard event.keyCode == 49, // Space
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isDisjoint(with: [.command, .option, .control, .shift]),
                  !(window.firstResponder is NSText), !(window.firstResponder is NSButton),
                  model.player.currentTrack != nil || model.expectedFile != nil // before the restore lands: it plays once it does
            else { return event }
            model.player.togglePlayPause()
            return nil
        }
    }

    /// AppKit fills in the menus (its own items and SwiftUI's) the first time it searches them for a key press: 20–45 ms
    /// that the user's first ↓, Return or slider key would pay (§8). A key press nothing answers to (⌃⌥⌘F19), given to
    /// the menu bar here, does it while the app launches. It has to be a real key event: a made-up NSEvent doesn't.
    private func primeMenuSearch() {
        guard let key = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 80, keyDown: true)
        else { return }
        key.flags = [.maskCommand, .maskAlternate, .maskControl]
        if let event = NSEvent(cgEvent: key) { _ = NSApp.mainMenu?.performKeyEquivalent(with: event) }
    }

    /// An arrow key without ⌘, ⌥ or ⌃ (⇧ extends a selection). AppKit's menu search, which every arrow goes through
    /// (they're function keys), updates the menus first: 3–6 ms a press on a slider, the lists and the waveform (§8).
    private static func isPlainArrow(_ event: NSEvent) -> Bool {
        guard let key = event.charactersIgnoringModifiers?.unicodeScalars.first?.value,
              [NSUpArrowFunctionKey, NSDownArrowFunctionKey, NSLeftArrowFunctionKey, NSRightArrowFunctionKey].contains(Int(key))
        else { return false }
        return event.modifierFlags.intersection([.command, .option, .control]).isEmpty
    }

    /// Return or Enter without ⌘, ⌥, ⌃ or ⇧ on the track list (it plays the selected row): sent to the window without the
    /// menu search. (Sheets, alerts and panels are left alone before this is asked.)
    static func playsRowAtOnce(_ event: NSEvent, firstResponder: NSResponder?) -> Bool {
        [36, 76].contains(event.keyCode) && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            && firstResponder is TrackTable.Table
    }

    /// ⌘Z is Undo (true), ⇧⌘Z Redo (false).
    private static func undoKey(_ event: NSEvent) -> Bool? {
        guard event.charactersIgnoringModifiers?.lowercased() == "z" else { return nil }
        switch event.modifierFlags.intersection([.command, .option, .control, .shift]) {
        case .command: return true
        case [.command, .shift]: return false
        default: return nil
        }
    }
}
