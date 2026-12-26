import PlayerCore
import SwiftUI

/// The menu bar (docs/research/android-ui.md B16).
struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    private var player: PlayerController { model.player }
    private var navigator: Navigator { model.navigator }
    private var isTyping: Bool { model.textInput.isEditingText }

    var body: some Commands {
        // File
        CommandGroup(replacing: .newItem) {
            Button("New Playlist") { Task { await model.newPlaylist() } }
                .keyboardShortcut("n")
            Divider()
            Button("Add Folder to Library…") { FolderPicker.addFolder(to: model.library) }
                .keyboardShortcut("o")
            Divider()
            Button("Get Info") { if let id = player.currentTrack?.id { model.getInfo(id) } }
                .keyboardShortcut("i")
                .disabled(player.currentTrack == nil)
            Button("Show in Finder") { if let id = player.currentTrack?.id { model.showInFinder([id]) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(player.currentTrack == nil)
            Divider()
            Button("Rescan Library") { model.library.scan() }
        }

        // View
        CommandGroup(before: .sidebar) {
            ForEach(Array(SidebarItem.libraryItems.enumerated()), id: \.offset) { offset, item in
                Button(item.title) { navigator.show(item) }
                    .keyboardShortcut(KeyEquivalent(Character("\(offset + 1)")))
            }
            Divider()
            Button(navigator.isInspectorPresented && navigator.inspectorTab == .queue ? "Hide Queue" : "Show Queue") {
                navigator.toggleInspector(.queue)
            }
            .keyboardShortcut("u", modifiers: [.command, .option])
            Button(navigator.isInspectorPresented && navigator.inspectorTab == .lyrics ? "Hide Lyrics" : "Show Lyrics") {
                navigator.toggleInspector(.lyrics)
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            Button(navigator.isInspectorPresented && navigator.inspectorTab == .loops ? "Hide Loops" : "Show Loops") {
                navigator.toggleInspector(.loops)
            }
            .keyboardShortcut("o", modifiers: [.command, .option])
            Divider()
        }

        // Controls
        CommandMenu("Controls") {
            Button(player.isPlaying ? "Pause" : "Play") { player.togglePlayPause() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(isTyping || !player.hasCurrentItem)
            Button("Next") { player.next() }
                .keyboardShortcut(.rightArrow)
                .disabled(isTyping || !player.hasCurrentItem)
            Button("Previous") { player.previous() }
                .keyboardShortcut(.leftArrow)
                .disabled(isTyping || !player.hasCurrentItem)
            Button("Skip Forward 10 Seconds") { player.skipForward() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!player.hasCurrentItem)
            Button("Skip Back 10 Seconds") { player.skipBackward() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!player.hasCurrentItem)
            Divider()
            Button("Increase Volume") { player.setVolume(player.volume + 0.1) }
                .keyboardShortcut(.upArrow)
            Button("Decrease Volume") { player.setVolume(player.volume - 0.1) }
                .keyboardShortcut(.downArrow)
            Divider()
            Toggle("Shuffle", isOn: Binding(get: { player.isShuffled }, set: { player.setShuffled($0) }))
            Picker("Repeat", selection: Binding(get: { player.repeatMode }, set: { player.setRepeatMode($0) })) {
                Text("Off").tag(RepeatMode.off)
                Text("All").tag(RepeatMode.all)
                Text("One").tag(RepeatMode.one)
                Text("Stop After Current Song").tag(RepeatMode.stopAfterCurrent)
            }
            Divider()
            LoopCommands(player: player, navigator: navigator)
            Divider()
            Button("Go to Current Song") { model.goToCurrentSong() }
                .keyboardShortcut("l")
                .disabled(player.currentTrack == nil)
            Button("Equalizer…") { openWindow(id: WindowID.equalizer) }
                .keyboardShortcut("e", modifiers: [.command, .option])
        }
    }
}

/// Loops (A-B repeat) items in the Controls menu (docs/design/ab-repeat.md §2).
private struct LoopCommands: View {
    let player: PlayerController
    let navigator: Navigator

    var body: some View {
        let isMarking = if case .marking = player.loopState { true } else { false }
        Menu("Loops") {
            Toggle("Loops", isOn: Binding(get: { player.currentLoops?.isEnabled == true }, set: { player.setLoopsEnabled($0) }))
                .keyboardShortcut("l", modifiers: [.command, .control])
                .disabled(player.currentTrack == nil)
            Divider()
            Button(isMarking ? "Set Loop End" : "Set Loop Start") {
                if isMarking { player.markLoopEnd() } else { player.markLoopStart() }
            }
            .keyboardShortcut(isMarking ? "]" : "[", modifiers: [.command, .option])
            .disabled(!player.hasCurrentItem)
            Button("Add Loop Here") { player.addLoop() }
                .disabled(!player.hasCurrentItem)
            Divider()
            Button("Next Loop") { player.nextLoopSection() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
                .disabled(player.currentLoops?.isActive != true)
            Button("Previous Loop") { player.previousLoopSection() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
                .disabled(player.currentLoops?.isActive != true)
        }
    }
}

extension SidebarItem {
    var title: LocalizedStringKey {
        switch self {
        case .songs: "Songs"
        case .artists: "Artists"
        case .albums: "Albums"
        case .genres: "Genres"
        case .folders: "Folders"
        case .playlist: "Playlist"
        }
    }

    var systemImage: String {
        switch self {
        case .songs: "music.note"
        case .artists: "music.mic"
        case .albums: "square.stack"
        case .genres: "guitars"
        case .folders: "folder"
        case .playlist: "music.note.list"
        }
    }
}
