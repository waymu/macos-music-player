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
    private var hasFile: Bool { player.currentTrack != nil }
    /// While a text field is being edited, Space and the arrow shortcuts reach it.
    private var isTyping: Bool { LoopsSession.shared.textInput.isEditingText }
    /// A folder you added, selected in the sidebar while it has focus (so ⌫ there doesn't reach Delete Loop).
    @FocusedValue(\.sidebarFolder) private var sidebarFolder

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
                Button("Start Loop Here") { LoopActions.forMenu(player).markStart() }
                    .keyboardShortcut("[", modifiers: [.command, .option])
                Button("End Loop Here") { LoopActions.forMenu(player).markEnd() }
                    .keyboardShortcut("]", modifiers: [.command, .option])
                item(.nextLoop)
                item(.previousLoop)
                Divider()
                Button("Delete Loop") { model.waveform.deleteSelectedLoop(undoManager: NSApp.keyWindow?.undoManager) }
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(player.currentTrack.flatMap { LoopsSession.shared.selection(in: $0.id) } == nil)
            }
            .disabled(isTyping || !hasFile)
            Menu("Speed") {
                Button("Slower") { player.slower() }
                    .keyboardShortcut("-")
                Button("Faster") { player.faster() }
                    .keyboardShortcut("=")
                Button("Normal Speed") { player.setRate(1) }
                    .keyboardShortcut("0")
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
/// in the window changed (the 16 ms budget, §8). Their menu items show the same shortcuts and do the same.
enum ControlShortcut: CaseIterable {
    case nextFile, previousFile, back5Seconds, forward5Seconds, loopsOnOff, nextLoop, previousLoop

    var title: LocalizedStringKey {
        switch self {
        case .nextFile: "Next File"
        case .previousFile: "Previous File"
        case .back5Seconds: "Back 5 Seconds"
        case .forward5Seconds: "Forward 5 Seconds"
        case .loopsOnOff: "Turn Loops On/Off"
        case .nextLoop: "Next Loop"
        case .previousLoop: "Previous Loop"
        }
    }

    var key: KeyEquivalent {
        switch self {
        case .nextFile, .forward5Seconds, .nextLoop: .rightArrow
        case .previousFile, .back5Seconds, .previousLoop: .leftArrow
        case .loopsOnOff: "l"
        }
    }

    var modifiers: EventModifiers {
        switch self {
        case .nextFile, .previousFile: .command
        case .back5Seconds, .forward5Seconds: [.command, .option]
        case .nextLoop, .previousLoop: [.command, .shift]
        case .loopsOnOff: [.command, .control]
        }
    }

    /// While its menu item is disabled, the key press goes on as usual (to a text field being edited, say).
    @MainActor func isEnabled(_ model: AppModel) -> Bool {
        let hasFile = model.player.currentTrack != nil
        let isTyping = LoopsSession.shared.textInput.isEditingText
        return switch self {
        case .nextFile: !isTyping && model.player.hasNext
        case .previousFile, .loopsOnOff, .nextLoop, .previousLoop: !isTyping && hasFile
        case .back5Seconds, .forward5Seconds: hasFile
        }
    }

    @MainActor func perform(_ model: AppModel) {
        let player = model.player
        switch self {
        case .nextFile: player.next()
        case .previousFile: player.previous()
        case .back5Seconds: player.skipBackward()
        case .forward5Seconds: player.skipForward()
        case .loopsOnOff: LoopActions.forMenu(player).setEnabled(player.currentLoops?.isEnabled != true)
        case .nextLoop: player.nextLoopSection()
        case .previousLoop: player.previousLoopSection()
        }
    }

    /// The shortcut `event` presses, if any.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard let key = event.charactersIgnoringModifiers?.lowercased().first,
              let shortcut = Self.allCases.first(where: { $0.key.character == key && $0.modifierFlags == flags })
        else { return nil }
        self = shortcut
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
