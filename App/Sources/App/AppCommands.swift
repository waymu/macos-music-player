import AppKit
import PlayerCore
import SwiftUI

/// The menu bar (docs/research/android-ui.md B16).
struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    /// The focused list's selected songs; Get Info / Show in Finder fall back to the current song.
    @FocusedValue(\.selectedSongs) private var selectedSongs
    /// The waveform of the key window (Loops panel strip or Edit Loops window), for the Loops menu.
    @FocusedValue(\.loopWaveform) private var waveform
    /// The focused list's Move to Trash confirmation (Song › Move to Trash…).
    @FocusedValue(\.trashSongs) private var trashSongs

    private var player: PlayerController { model.player }
    private var navigator: Navigator { model.navigator }
    private var isTyping: Bool { model.textInput.isEditingText }
    private var selectedPlaylistID: Playlist.ID? {
        if case .playlist(let id) = navigator.selection { id } else { nil }
    }

    var body: some Commands {
        // Simple Music Player › Check for Updates…, under About (the update notifier)
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { model.updates.checkNow() }
        }

        // File
        CommandGroup(replacing: .newItem) {
            Button("New Playlist") { Task { await model.newPlaylist() } }
                .keyboardShortcut("n")
            Divider()
            Button("Add Folder to Library…") { FolderPicker.addFolder(to: model.library) }
                .keyboardShortcut("o")
            Button("Import Playlist…") { PlaylistImporter.run(app: model) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Download from YouTube…") {
                // Not over another sheet (Get Info, Missing Files): it would pop up after that one closes.
                let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true }
                guard main?.attachedSheet == nil else { NSSound.beep(); return }
                navigator.showDownloadSheet()
            }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Export Playlist…") {
                if case .playlist(let id) = navigator.selection, let playlist = model.playlists.playlist(id) {
                    PlaylistExporter.export(playlist, app: model)
                }
            }
            .disabled(selectedPlaylistID == nil)
            Divider()
            Button("Rescan Library") { model.library.scan(announcing: true) }
        }

        // Edit › Find
        CommandGroup(after: .textEditing) {
            Button("Find") { SearchFieldFocus.focusToolbarSearch() }
                .keyboardShortcut("f")
        }

        // View
        SidebarCommands() // Show/Hide Sidebar, ⌃⌘S (without it there was neither)
        CommandGroup(before: .sidebar) {
            ForEach(Array(SidebarItem.libraryItems.enumerated()), id: \.offset) { offset, item in
                Button(item.title) { navigator.show(item) }
                    .keyboardShortcut(KeyEquivalent(Character("\(offset + 1)")))
            }
            Divider()
            Button(navigator.isInspectorPresented ? "Hide Inspector" : "Show Inspector") {
                navigator.isInspectorPresented.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            Button(navigator.isInspectorPresented && navigator.inspectorTab == .nowPlaying ? "Hide Now Playing" : "Show Now Playing") {
                navigator.toggleInspector(.nowPlaying)
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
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
        // Song: the focused list's selection, as in Music (UI polish #10). Play Next and Add to Queue moved here from
        // Controls (theme T-L8; deep pass SO-9, SO-17), Get Info and Show in Finder from File, with their shortcuts.
        CommandMenu("Song") {
            SongCommands(
                model: model, songs: selectedSongs ?? [], infoTarget: infoTarget, finderTargets: finderTargets,
                isTyping: isTyping, trash: trashSongs
            )
        }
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
                .disabled(isTyping || !player.hasCurrentItem)
            Button("Skip Back 10 Seconds") { player.skipBackward() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(isTyping || !player.hasCurrentItem)
            Divider()
            Button("Increase Volume") { player.setVolume(player.volume + 0.1) }
                .keyboardShortcut(.upArrow)
                .disabled(isTyping)
            Button("Decrease Volume") { player.setVolume(player.volume - 0.1) }
                .keyboardShortcut(.downArrow)
                .disabled(isTyping)
            Divider()
            Toggle("Shuffle", isOn: Binding(get: { player.isShuffled }, set: { player.setShuffled($0) }))
            Picker("Repeat", selection: Binding(get: { player.repeatMode }, set: { player.setRepeatMode($0) })) {
                Text("Off").tag(RepeatMode.off)
                Text("All").tag(RepeatMode.all)
                Text("One").tag(RepeatMode.one)
                Text("Stop After Each Song").tag(RepeatMode.stopAfterCurrent)
            }
            Toggle("Stop After Current Song", isOn: Binding(get: { player.stopsAfterCurrentSong }, set: { player.stopsAfterCurrentSong = $0 }))
                .disabled(!player.hasCurrentItem)
            Toggle("Favorite", isOn: Binding(
                get: { player.currentTrack.map { model.playlists.favoriteTrackIDs.contains($0.id) } ?? false },
                set: { isFavorite in if let id = player.currentTrack?.id { model.playlists.setFavorite([id], isFavorite) } }
            ))
            .disabled(player.currentTrack == nil || player.transientTrack != nil)
            Picker("Playback Speed", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                ForEach(Self.speeds, id: \.self) { rate in
                    Text(rate == 1 ? String(localized: "Normal") : rate.formatted(.number.precision(.fractionLength(0...2))) + "×").tag(rate)
                }
                if !Self.speeds.contains(player.rate) {
                    Text(player.rate.formatted(.number.precision(.fractionLength(2))) + "×").tag(player.rate)
                }
            }
            SleepTimerCommands(timer: model.sleepTimer, navigator: navigator)
            QueueCommands(app: model, player: player, navigator: navigator)
            Divider()
            Button("Go to Current Song") { model.goToCurrentSong() }
                .keyboardShortcut("l")
                .disabled(player.currentTrack == nil)
            Button("Equalizer…") { openWindow(id: WindowID.equalizer) }
                .keyboardShortcut("e", modifiers: [.command, .option])
        }
        // Loops, between Controls and Window (docs/design/loop-waveform-editor.md §5.1).
        CommandMenu("Loops") {
            LoopCommands(player: player, navigator: navigator, waveform: waveform, openEditor: { openWindow(id: WindowID.loopEditor) })
        }
    }
}

extension AppCommands {
    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    /// One selected song in the focused list, else the current song (several selected: none; batch Get
    /// Info is P2, matching the context menu).
    private var infoTarget: Track.ID? {
        guard let selectedSongs else { return currentLibrarySong }
        return selectedSongs.count == 1 ? selectedSongs.first : nil
    }

    private var finderTargets: [Track.ID] {
        selectedSongs ?? currentLibrarySong.map { [$0] } ?? []
    }

    /// The current song unless it's a file playing from Finder (not in the library).
    private var currentLibrarySong: Track.ID? {
        player.transientTrack == nil ? player.currentTrack?.id : nil
    }
}

/// Controls › Sleep Timer (docs/research/android-ui.md B10, docs/design/sleep-timer.md).
private struct SleepTimerCommands: View {
    let timer: SleepTimer
    let navigator: Navigator

    var body: some View {
        Menu("Sleep Timer") {
            SleepTimerMenuItems(timer: timer, navigator: navigator)
        }
    }
}

/// Controls › Queues (docs/design/queues.md).
private struct QueueCommands: View {
    let app: AppModel
    let player: PlayerController
    let navigator: Navigator

    var body: some View {
        Menu("Queues") {
            QueueMenuItems(app: app, player: player, navigator: navigator)
        }
    }
}

/// The Loops menu (docs/design/loop-waveform-editor.md §5.1; the first group moved from Controls with its
/// shortcuts, ab-repeat.md §2). Actions go through `LoopActions`, so they are undoable and behave like the panel.
/// The waveform items act on the key window's waveform; their unmodified keys (A, B, F, ⇥, ⌫) work only inside it
/// and aren't menu key equivalents, so these items carry none (§5.1).
private struct LoopCommands: View {
    let player: PlayerController
    let navigator: Navigator
    let waveform: LoopWaveformController?
    let openEditor: () -> Void

    var body: some View {
        let loops = player.currentLoops
        let hasLoops = loops.map { !$0.sections.isEmpty } ?? false
        let isMarking = if case .marking = player.loopState { true } else { false }
        let canMark = player.hasCurrentItem && player.duration >= 1
        // ⇧⌘←/→ pass through to a text field being edited (same rule as Space and ⌘←/⌘→).
        let isTyping = LoopsSession.shared.textInput.isEditingText
        Toggle("Loops", isOn: Binding(get: { hasLoops && loops?.isEnabled == true }, set: { LoopActions.forMenu(player).setEnabled($0) }))
            .keyboardShortcut("l", modifiers: [.command, .control])
            .disabled(!hasLoops)
        Button("Edit Loops…", action: openEditor)
            .disabled(player.currentTrack == nil)
        Divider()
        Button("Set Loop Start") { LoopActions.forMenu(player).markStart() }
            .keyboardShortcut("[", modifiers: [.command, .option])
            .disabled(!canMark)
        Button("Set Loop End") { LoopActions.forMenu(player).markEnd() }
            .keyboardShortcut("]", modifiers: [.command, .option])
            .disabled(!isMarking)
        Button("Next Loop") { player.nextLoopSection() }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
            .disabled(isTyping || loops?.isActive != true)
        Button("Previous Loop") { player.previousLoopSection() }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
            .disabled(isTyping || loops?.isActive != true)
        WaveformCommands(player: player, waveform: waveform)
    }
}

/// The waveform items of the Loops menu (§5.1), disabled without a waveform in the key window. "F" items also need
/// the waveform to have keyboard focus.
private struct WaveformCommands: View {
    let player: PlayerController
    let waveform: LoopWaveformController?

    var body: some View {
        let trackID = player.currentTrack?.id
        let selection = trackID.flatMap { LoopsSession.shared.selection(in: $0) }
        let focused = waveform?.hasKeyboardFocus == true
        let canAdd = player.hasCurrentItem && player.duration >= 1
        let undo = { NSApp.keyWindow?.undoManager }
        Button("Add Loop") {
            if let waveform { waveform.addLoopFromMenu(undoManager: undo()) } else { LoopActions.forMenu(player).addLoop() }
        }
        .disabled(!canAdd)
        Divider()
        Button("Select Next Loop") { waveform?.selectNeighbour(forward: true) }
            .disabled(!focused || waveform?.hasNeighbour(forward: true) != true)
        Button("Select Previous Loop") { waveform?.selectNeighbour(forward: false) }
            .disabled(!focused || waveform?.hasNeighbour(forward: false) != true)
        Button("Set Start to Playhead") { press(.a) }
            .disabled(!focused || !canAdd)
        Button("Set End to Playhead") { press(.b) }
            .disabled(!focused || !canAdd)
        Button("Delete Loop") { if let selection { waveform?.perform(.delete(selection), undoManager: undo()) } }
            .disabled(!focused || selection == nil)
        Divider()
        Button("Zoom In") { zoom(in: true) }
            .keyboardShortcut("+")
            .disabled(waveform?.canZoomIn != true)
        Button("Zoom Out") { zoom(in: false) }
            .keyboardShortcut("-")
            .disabled(waveform?.isFitted != false)
        Button("Zoom to Fit") { waveform?.animateZoom(toShow: nil, at: CACurrentMediaTime()) }
            .keyboardShortcut("0")
            .disabled(waveform?.isFitted != false)
        Button("Zoom to Selected Loop") {
            if let selection, let section = player.currentLoops?.sections.first(where: { $0.id == selection }) {
                waveform?.animateZoom(toShow: section.start...section.end, at: CACurrentMediaTime())
            }
        }
        .keyboardShortcut("0", modifiers: [.command, .shift])
        .disabled(waveform == nil || selection == nil)
        Toggle("Follow Playhead", isOn: Binding(get: { waveform?.isFollowing == true }, set: { _ in waveform?.perform(.toggleFollow, undoManager: nil) }))
            .disabled(waveform == nil)
    }

    private func press(_ key: WaveformKeys.Key) {
        guard let waveform else { return }
        waveform.perform(WaveformKeys.action(for: key, state: waveform.keyState), undoManager: NSApp.keyWindow?.undoManager)
    }

    private func zoom(in zoomsIn: Bool) {
        guard let waveform else { return }
        let now = CACurrentMediaTime()
        waveform.zoomStep(in: zoomsIn, playhead: waveform.playheadTime(at: now), at: now)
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
        case .downloads: "Downloads"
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
        case .downloads: "arrow.down.circle"
        }
    }
}

/// The Song menu: acts on the focused list's selected songs, in list order; Get Info and Show in Finder fall back to
/// the current song, like their shortcuts in song context menus.
private struct SongCommands: View {
    let model: AppModel
    let songs: [Track.ID]
    let infoTarget: Track.ID?
    let finderTargets: [Track.ID]
    let isTyping: Bool
    let trash: TrashAction?

    var body: some View {
        let none = songs.isEmpty
        Button("Play Next") { model.playNext(songs) }
            .keyboardShortcut(.return, modifiers: .option)
            .disabled(isTyping || none)
        Button("Add to Queue") { model.addToQueue(songs) }
            .keyboardShortcut(.return, modifiers: [.option, .shift])
            .disabled(isTyping || none)
        AddToPlaylistMenu(trackIDs: songs)
            .menuEnvironment(model)
            .disabled(none)
        FavoriteButton(trackIDs: songs)
            .menuEnvironment(model)
            .disabled(none)
        Divider()
        Button("Get Info") { if let id = infoTarget { model.getInfo(id) } }
            .keyboardShortcut("i")
            .disabled(infoTarget == nil)
        Button("Show in Finder") { model.showInFinder(finderTargets) }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(finderTargets.isEmpty)
        Button("Show in Folders") { if let id = songs.first { model.showInFolders(id) } }
            .disabled(songs.count != 1)
        Divider()
        // Disabled while typing, so ⌘⌫ still deletes to the start of the line in a text field.
        Button("Move to Trash…") { trash?(songs) }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(isTyping || none || trash == nil)
    }
}
