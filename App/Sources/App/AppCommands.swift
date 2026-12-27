import AppKit
import PlayerCore
import SwiftUI

/// The menu bar (docs/design/v2-simple.md §4). There's no Settings item.
struct AppCommands: Commands {
    let model: AppModel

    private var player: PlayerController { model.player }
    private var hasFile: Bool { player.currentTrack != nil }
    /// While a text field is being edited, Space and the arrow shortcuts reach it.
    private var isTyping: Bool { LoopsSession.shared.textInput.isEditingText }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { model.updates.checkNow() }
        }
        CommandGroup(replacing: .appSettings) {}

        // File
        CommandGroup(replacing: .newItem) {
            Button("Open Folder…") { FolderPanel.choose(for: model) }
                .keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(model.browser.recentFolders, id: \.path) { recent in
                    Button(recent.name) { model.browser.openRecent(recent) }
                }
            }
            .disabled(model.browser.recentFolders.isEmpty)
            Button("Back") { model.browser.goBack() }
                .keyboardShortcut("[")
                .disabled(!model.browser.isInSubfolder)
        }

        CommandMenu("Controls") {
            Button(player.isPlaying ? "Pause" : "Play") { player.togglePlayPause() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(isTyping || !hasFile)
            Button("Next File") { player.next() }
                .keyboardShortcut(.rightArrow)
                .disabled(isTyping || !player.hasNext)
            Button("Previous File") { player.previous() }
                .keyboardShortcut(.leftArrow)
                .disabled(isTyping || !hasFile)
            Divider()
            Button("Back 5 Seconds") { player.skipBackward() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!hasFile)
            Button("Forward 5 Seconds") { player.skipForward() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!hasFile)
            Divider()
            Menu("Loops") {
                Button(player.currentLoops?.isEnabled == true ? "Turn Loops Off" : "Turn Loops On") {
                    LoopActions.forMenu(player).setEnabled(player.currentLoops?.isEnabled != true)
                }
                .keyboardShortcut("l", modifiers: [.command, .control])
                Button("Start Loop Here") { LoopActions.forMenu(player).markStart() }
                    .keyboardShortcut("[", modifiers: [.command, .option])
                Button("End Loop Here") { LoopActions.forMenu(player).markEnd() }
                    .keyboardShortcut("]", modifiers: [.command, .option])
                Button("Next Loop") { player.nextLoopSection() }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
                Button("Previous Loop") { player.previousLoopSection() }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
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
            Button("Zoom In") { model.waveform.zoomStep(in: true, around: player.currentTime) }
                .disabled(!hasFile || !model.waveform.canZoomIn)
            Button("Zoom Out") { model.waveform.zoomStep(in: false, around: player.currentTime) }
                .disabled(!hasFile || !model.waveform.canZoomOut)
            Button("Zoom to Fit") { model.waveform.zoomToFit() }
                .disabled(!hasFile || model.waveform.isFitted)
        }
    }
}

/// "0.8×", "1×", "1.25×".
enum SpeedText {
    static func label(_ speed: Float) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}

/// Open Folder…: the system panel, folders only.
enum FolderPanel {
    @MainActor static func choose(for model: AppModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Open")
        panel.message = String(localized: "Choose the folder that holds your audio files.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.open(url)
    }
}
