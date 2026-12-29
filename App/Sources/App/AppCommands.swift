import AppKit
import PlayerCore
import SwiftUI

/// The menu bar (docs/design/v2-simple.md §4). There's no Settings item.
///
/// Its body is evaluated again whenever something it reads changes (and rebuilds the menus), so titles don't follow
/// playback ("Play/Pause", "Turn Loops On/Off"): pressing Play or turning Loops on leaves the menus alone (§8).
struct AppCommands: Commands {
    let model: AppModel

    private var player: PlayerController { model.player }
    /// A file, or the one a relaunch is restoring (decision 45: until it's loaded, Play plays it once it is, Next waits
    /// for it, and the rest does nothing).
    private var hasFile: Bool { player.currentTrack != nil || model.expectedFile != nil }
    /// While a text field is being edited, Space and the arrow shortcuts reach it.
    private var isTyping: Bool { model.textInput.isEditingText }
    /// A folder you added, selected in the sidebar while it has focus (so ⌫ there doesn't reach Delete Loop).
    private var sidebarFolder: FolderBrowser.Root.ID? { model.browser.focusedSidebarFolder }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { model.updates.checkNow() }
        }
        CommandGroup(replacing: .appSettings) {}

        // File
        CommandGroup(replacing: .newItem) {
            Button("Add Folder…") { FolderPanel.choose(for: model) }
                .keyboardShortcut("o")
            Button("Remove from Sidebar") { if let sidebarFolder { model.browser.remove(sidebarFolder) } }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(sidebarFolder == nil)
        }

        CommandMenu("Controls") {
            Button("Play/Pause") { player.togglePlayPause() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(isTyping || !hasFile)
            item(.nextFile)
            item(.previousFile)
            Divider()
            item(.back5Seconds)
            item(.forward5Seconds)
            Divider()
            Menu("Loops") {
                item(.loopsOnOff)
                item(.startLoopHere)
                item(.endLoopHere)
                item(.nextLoop)
                item(.previousLoop)
                Divider()
                item(.deleteLoop)
            }
            .disabled(isTyping || !hasFile)
            Menu("Speed") {
                item(.slower)
                item(.faster)
                item(.normalSpeed)
                Divider()
                ForEach(PlayerController.speeds, id: \.self) { speed in
                    Toggle(SpeedText.label(speed), isOn: Binding(get: { player.rate == speed }, set: { _ in player.setRate(speed) }))
                }
            }
            Divider()
            // The waveform's zoom: no shortcuts (⌘−, ⌘= and ⌘0 are speed), pinch and ⌘-scroll do it (v2-simple.md §4).
            Button("Zoom In") { model.waveform.zoomStep(in: true, playhead: player.currentTime) }
                .disabled(!hasFile || !model.waveform.canZoomIn)
            Button("Zoom Out") { model.waveform.zoomStep(in: false, playhead: player.currentTime) }
                .disabled(!hasFile || !model.waveform.canZoomOut)
            Button("Zoom to Fit") { model.waveform.zoomToFit() }
                .disabled(!hasFile || model.waveform.isFitted)
        }
    }

    private func item(_ shortcut: ControlShortcut) -> some View {
        Button(shortcut.title) { shortcut.perform(model) }
            .keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
            .disabled(!shortcut.isEnabled(model))
    }
}

/// Controls shortcuts that a key press runs at once (AppDelegate's key monitor), before AppKit searches the menus for
/// it: that search first updates the SwiftUI menu items, several ms of the main thread per press, more after anything
/// in the window changed, and the first one after launch also sets up AppKit's menu-item donations (~50 ms in all; the
/// 16 ms budget, §8). Their menu items show the same shortcuts and do the same.
enum ControlShortcut: CaseIterable {
    case nextFile, previousFile, back5Seconds, forward5Seconds
    case loopsOnOff, startLoopHere, endLoopHere, nextLoop, previousLoop, deleteLoop
    case slower, faster, normalSpeed

    /// The menu item's title, also how the key monitor finds the key it was given (see ``character``).
    var menuTitle: String {
        switch self {
        case .nextFile: "Next File"
        case .previousFile: "Previous File"
        case .back5Seconds: "Back 5 Seconds"
        case .forward5Seconds: "Forward 5 Seconds"
        case .loopsOnOff: "Turn Loops On/Off"
        case .startLoopHere: "Start Loop Here"
        case .endLoopHere: "End Loop Here"
        case .nextLoop: "Next Loop"
        case .previousLoop: "Previous Loop"
        case .deleteLoop: "Delete Loop"
        case .slower: "Slower"
        case .faster: "Faster"
        case .normalSpeed: "Normal Speed"
        }
    }

    var title: LocalizedStringKey { LocalizedStringKey(menuTitle) }

    var key: KeyEquivalent {
        switch self {
        case .nextFile, .forward5Seconds, .nextLoop: .rightArrow
        case .previousFile, .back5Seconds, .previousLoop: .leftArrow
        case .loopsOnOff: "l"
        case .startLoopHere: "["
        case .endLoopHere: "]"
        case .deleteLoop: .delete
        case .slower: "-"
        case .faster: "="
        case .normalSpeed: "0"
        }
    }

    var modifiers: EventModifiers {
        switch self {
        case .nextFile, .previousFile, .slower, .faster, .normalSpeed: .command
        case .back5Seconds, .forward5Seconds, .startLoopHere, .endLoopHere: [.command, .option]
        case .nextLoop, .previousLoop: [.command, .shift]
        case .loopsOnOff: [.command, .control]
        case .deleteLoop: []
        }
    }

    /// While its menu item is disabled, the key press goes on as usual (to a text field being edited, say).
    @MainActor func isEnabled(_ model: AppModel) -> Bool {
        let hasFile = model.player.currentTrack != nil || model.expectedFile != nil
        let isTyping = model.textInput.isEditingText
        return switch self {
        case .nextFile: !isTyping && model.player.hasNext
        case .previousFile, .loopsOnOff, .startLoopHere, .endLoopHere, .nextLoop, .previousLoop: !isTyping && hasFile
        case .deleteLoop: !isTyping && model.player.currentTrack.flatMap { model.loops.selection(in: $0.id) } != nil
        case .back5Seconds, .forward5Seconds: hasFile
        case .slower, .faster, .normalSpeed: true
        }
    }

    /// Whether the key monitor runs it: as its menu item would get the key press. ⌫ goes to File › Remove from Sidebar
    /// first while a sidebar folder has focus (that menu comes first).
    @MainActor func takesKeyPress(_ model: AppModel) -> Bool {
        isEnabled(model) && (self != .deleteLoop || model.browser.focusedSidebarFolder == nil)
    }

    @MainActor func perform(_ model: AppModel) {
        let player = model.player
        switch self {
        case .nextFile: player.next()
        case .previousFile: player.previous()
        case .back5Seconds: player.skipBackward()
        case .forward5Seconds: player.skipForward()
        case .loopsOnOff: LoopActions.forMenu(model).setEnabled(player.currentLoops?.isEnabled != true)
        case .startLoopHere: LoopActions.forMenu(model).markStart()
        case .endLoopHere: LoopActions.forMenu(model).markEnd()
        case .nextLoop: player.nextLoopSection()
        case .previousLoop: player.previousLoopSection()
        case .deleteLoop: model.waveform.deleteSelectedLoop(undoManager: NSApp.keyWindow?.undoManager)
        case .slower: player.slower()
        case .faster: player.faster()
        case .normalSpeed: player.setRate(1)
        }
    }

    /// The shortcut `event` presses, if any.
    @MainActor init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 51 { // ⌫ (kVK_Delete): its key equivalent is U+0008, the key types U+007F
            guard flags.isEmpty else { return nil }
            self = .deleteLoop
            return
        }
        guard let key = event.charactersIgnoringModifiers?.lowercased().first else { return nil }
        let menuKeys = flags.contains(.command) ? Self.menuKeys() : [:]
        guard let shortcut = Self.allCases.first(where: { ($0.character(menuKeys) == key) && $0.modifierFlags == flags })
        else { return nil }
        self = shortcut
    }

    /// The key this shortcut's menu item answers to. SwiftUI moves punctuation shortcuts to the keyboard layout (on a
    /// JIS keyboard Faster's ⌘= is on the ; key), so for those it's the menu item's own key equivalent.
    private func character(_ menuKeys: [String: Character]) -> Character? {
        menuKeys[menuTitle] ?? key.character
    }

    /// The menu's key equivalents for the shortcuts SwiftUI may move, by title: one walk of the menu bar (no update).
    @MainActor private static func menuKeys() -> [String: Character] {
        let titles = Set([slower, faster, startLoopHere, endLoopHere].map(\.menuTitle))
        var keys: [String: Character] = [:]
        func walk(_ menu: NSMenu) {
            for item in menu.items {
                if titles.contains(item.title), let key = item.keyEquivalent.lowercased().first { keys[item.title] = key }
                if let submenu = item.submenu { walk(submenu) }
            }
        }
        if let menu = NSApp.mainMenu { walk(menu) }
        return keys
    }

    private var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }
}

/// "0.8×", "1×", "1.25×".
enum SpeedText {
    static func label(_ speed: Float) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}

/// Add Folder… and Locate…: the system panel, folders only.
enum FolderPanel {
    @MainActor static func choose(for model: AppModel) {
        if let url = chooseFolder(prompt: String(localized: "Add")) { model.open(url) }
    }

    @MainActor static func chooseFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.message = String(localized: "Choose the folder that holds your audio files.")
        return panel.runModal() == .OK ? panel.url : nil
    }
}
