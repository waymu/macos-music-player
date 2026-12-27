import PlayerCore
import SwiftUI

/// Where a song menu is shown; decides which items appear (UI spec B6).
enum SongMenuContext: Hashable {
    /// Songs, Artist, Album and Genre views.
    case library
    /// Folders view: no "Show in Folders".
    case folders
    /// Playlist detail: adds "Remove from Playlist".
    case playlist
    /// Queue item: "Play" jumps to the item (pass `onPlay`); adds "Remove from Queue".
    case queue
    /// The current song (player bar artwork/title): starts with "Go to Current Song".
    case currentSong
}

/// The context menu for one or more songs (UI spec B6). Every item applies to all `trackIDs`.
/// Needs a `.trashConfirmation()` (or a `SongTable`) above it for "Move to Trash…".
struct SongContextMenu: View {
    let trackIDs: [Track.ID]
    var context: SongMenuContext = .library
    /// Overrides "Play": song tables play one song in the list's queue (``SongListLogic/menuPlayRequest(rows:selected:)``),
    /// the queue jumps to the item. Without it (the current song), the songs get a queue of their own.
    var onPlay: (() -> Void)?
    /// "Remove from Playlist" / "Remove from Queue" (playlist and queue contexts).
    var onRemove: (() -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(\.requestTrash) private var requestTrash

    var body: some View {
        switch context {
        case .library, .folders, .playlist:
            playButton
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { app.playNext(trackIDs) }
            Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { app.addToQueue(trackIDs) }
            AddToPlaylistMenu(trackIDs: trackIDs)
            FavoriteButton(trackIDs: trackIDs)
            Divider()
        case .queue:
            playButton
            Divider()
            AddToPlaylistMenu(trackIDs: trackIDs)
            FavoriteButton(trackIDs: trackIDs)
        case .currentSong:
            Button("Go to Current Song", systemImage: "arrow.forward.circle") { app.goToCurrentSong() }
                .keyboardShortcut("l")
            AddToPlaylistMenu(trackIDs: trackIDs)
            FavoriteButton(trackIDs: trackIDs)
        }
        Button("Get Info", systemImage: "info.circle") { if let id = trackIDs.first { app.getInfo(id) } }
            .keyboardShortcut("i")
            .disabled(trackIDs.count != 1)
        if context != .folders {
            Button("Show in Folders", systemImage: "folder") { if let id = trackIDs.first { app.showInFolders(id) } }
                .disabled(trackIDs.count != 1)
        }
        Button("Show in Finder", systemImage: "arrow.right.circle") { app.showInFinder(trackIDs) }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        Divider()
        if let onRemove, context == .playlist {
            Button("Remove from Playlist", systemImage: "text.badge.minus", action: onRemove)
                .keyboardShortcut(.delete, modifiers: [])
        }
        if let onRemove, context == .queue {
            Button("Remove from Queue", systemImage: "minus.circle", action: onRemove)
                .keyboardShortcut(.delete, modifiers: [])
        }
        Button("Move to Trash…", systemImage: "trash") { requestTrash(trackIDs) }
            .keyboardShortcut(.delete, modifiers: .command)
    }

    private var playButton: some View {
        Button("Play", systemImage: "play") {
            if let onPlay { onPlay() } else { app.play(trackIDs, startingAt: 0, in: .chosenSongs(trackIDs.compactMap(app.track))) }
        }
    }
}

/// "Add to Favorites" / "Remove from Favorites" (all the songs are favorites already) (parity FA-3).
struct FavoriteButton: View {
    let trackIDs: [Track.ID]
    @Environment(PlaylistsModel.self) private var playlists

    var body: some View {
        let allFavorite = !trackIDs.isEmpty && trackIDs.allSatisfy(playlists.favoriteTrackIDs.contains)
        Button(allFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: allFavorite ? "heart.slash" : "heart") {
            playlists.setFavorite(trackIDs, !allFavorite)
        }
        .disabled(trackIDs.isEmpty)
    }
}

/// "Add to Playlist ▸": New Playlist… first, then every playlist by name (UI spec B6).
struct AddToPlaylistMenu: View {
    let trackIDs: [Track.ID]
    /// Resolves the songs when an item is chosen (containers); overrides `trackIDs`.
    var resolve: (() -> [Track.ID])?
    @Environment(AppModel.self) private var app
    @Environment(PlaylistsModel.self) private var playlists

    var body: some View {
        Menu("Add to Playlist", systemImage: "text.badge.plus") {
            Button("New Playlist…") { Task { await app.newPlaylist(with: songs()) } }
            let sorted = playlists.playlists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if !sorted.isEmpty { Divider() }
            ForEach(sorted) { playlist in
                Button(playlist.name) { Task { await app.addToPlaylist(songs(), playlist: playlist.id) } }
            }
        }
        .disabled(resolve == nil && trackIDs.isEmpty)
    }

    private func songs() -> [Track.ID] {
        resolve?() ?? trackIDs
    }
}

// MARK: Move to Trash confirmation

/// Asks for confirmation before moving songs to the Trash; installed by ``SwiftUICore/View/trashConfirmation(_:)``.
struct TrashAction {
    var perform: ([Track.ID]) -> Void = { _ in }

    func callAsFunction(_ trackIDs: [Track.ID]) {
        perform(trackIDs)
    }
}

extension EnvironmentValues {
    /// Requests the Move to Trash confirmation for songs (see ``SwiftUICore/View/trashConfirmation(_:)``).
    @Entry var requestTrash = TrashAction()
}

extension View {
    /// Shows the B14 "Move to Trash?" alert when `request` is set (by this binding, or by any
    /// ``SongContextMenu`` inside via `\.requestTrash`), moves the files and reports failures.
    func trashConfirmation(_ request: Binding<[Track.ID]?>) -> some View {
        modifier(TrashConfirmation(request: request))
    }

    /// ``trashConfirmation(_:)`` with its own state, for views that only trash from menus.
    func trashConfirmation() -> some View {
        modifier(OwnedTrashConfirmation())
    }
}

private struct OwnedTrashConfirmation: ViewModifier {
    @State private var request: [Track.ID]?

    func body(content: Content) -> some View {
        content.trashConfirmation($request)
    }
}

private struct TrashConfirmation: ViewModifier {
    @Binding var request: [Track.ID]?
    @Environment(LibraryModel.self) private var library
    @State private var failures: [String] = []

    func body(content: Content) -> some View {
        content
            .environment(\.requestTrash, TrashAction { ids in if !ids.isEmpty { request = ids } })
            .focusedValue(\.trashSongs, TrashAction { ids in if !ids.isEmpty { request = ids } })
            .alert(title, isPresented: isPresented, presenting: request) { ids in
                Button("Move to Trash", role: .destructive) {
                    Task { failures = await library.moveToTrash(ids) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The files will be removed from your library and moved to the Trash.")
            }
            .alert(failureTitle, isPresented: hasFailures) {
                Button("OK") {}
            } message: {
                Text(failures.count == 1 ? "" : failures.joined(separator: "\n"))
            }
    }

    private var title: String {
        SongListLogic.trashTitle(for: (request ?? []).compactMap { library.tracksByID[$0] })
    }

    private var failureTitle: String {
        failures.count == 1 ? failures[0] : String(localized: "Some songs couldn’t be moved to the Trash.")
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { request != nil }, set: { if !$0 { request = nil } })
    }

    private var hasFailures: Binding<Bool> {
        Binding(get: { !failures.isEmpty }, set: { if !$0 { failures = [] } })
    }
}
