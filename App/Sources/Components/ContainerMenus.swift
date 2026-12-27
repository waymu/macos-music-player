import PlayerCore
import SwiftUI

/// Play · Shuffle · Play Next · Add to Queue · Add to Playlist ▸, shared by the container menus (UI spec B6).
/// `tracks` is resolved only when an item is chosen. Play and Shuffle play in `source`'s queue.
struct ContainerPlayItems: View {
    let source: QueueSource
    let tracks: () -> [Track.ID]
    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Play", systemImage: "play") { app.play(tracks(), startingAt: 0, in: source) }
        Button("Shuffle", systemImage: "shuffle") { app.shuffle(tracks(), in: source) }
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { app.playNext(tracks()) }
        Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { app.addToQueue(tracks()) }
        AddToPlaylistMenu(resolve: tracks)
    }
}

struct AlbumMenu: View {
    let album: Album
    @Environment(\.requestTagEdit) private var requestTagEdit

    var body: some View {
        ContainerPlayItems(source: .album(album.id)) { album.trackIDs }
        Divider()
        Button("Edit Album Info…", systemImage: "pencil") { requestTagEdit(.album(album.id)) }
            .disabled(!requestTagEdit.isAvailable)
    }
}

struct ArtistMenu: View {
    let artist: Artist
    @Environment(LibraryModel.self) private var library
    @Environment(\.requestTagEdit) private var requestTagEdit

    var body: some View {
        ContainerPlayItems(source: .artist(artist.name)) { [index = library.index] in index.playableTrackIDs(for: artist) }
        Divider()
        Button("Rename Artist…", systemImage: "pencil") { requestTagEdit(.artist(artist.name)) }
            .disabled(!requestTagEdit.isAvailable)
    }
}

struct GenreMenu: View {
    let genre: Genre
    @Environment(\.requestTagEdit) private var requestTagEdit

    var body: some View {
        ContainerPlayItems(source: .genre(genre.name)) { genre.trackIDs }
        Divider()
        Button("Rename Genre…", systemImage: "pencil") { requestTagEdit(.genre(genre.name)) }
            .disabled(!requestTagEdit.isAvailable)
    }
}

/// Menu for a folder inside the library, or for a library root folder (`onRemoveRoot` set).
struct FolderMenu: View {
    let path: String
    let url: URL
    /// Registers "Undo Exclude Folder". Pass it from the host view: menus may not get `\.undoManager`.
    let undoManager: UndoManager?
    /// For a library root: "Remove from Library…" (the caller confirms).
    var onRemoveRoot: (() -> Void)?

    @Environment(LibraryModel.self) private var library
    @AppStorage("folders.sort") private var sort = SongSort.folders

    var body: some View {
        ContainerPlayItems(source: .folder(path: path)) { [index = library.index, sort] in index.folderTrackIDs(path, sort: sort) }
        Divider()
        Button("Show in Finder", systemImage: "arrow.right.circle") {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        if let onRemoveRoot {
            Button("Rescan Folder", systemImage: "arrow.clockwise") { library.scan(paths: [url], announcing: true) }
            Divider()
            Button("Remove from Library…", systemImage: "minus.circle", action: onRemoveRoot)
        } else {
            Divider()
            Button("Exclude from Library", systemImage: "eye.slash") { exclude() }
        }
    }

    /// Excludes immediately; undoable and redoable ("Undo/Redo Exclude Folder"). Exclusion is a soft flag,
    /// so undo restores the same tracks with their playlists.
    private func exclude() {
        let library = library
        Task { await library.exclude(url) }
        Self.registerUndoOfExclude(url, library: library, undoManager: undoManager)
    }

    private static func registerUndoOfExclude(_ url: URL, library: LibraryModel, undoManager: UndoManager?) {
        guard let undoManager else { return }
        let name = String(localized: "Exclude Folder")
        undoManager.registerUndo(withTarget: library) { library in
            Task { @MainActor in await library.include(url) }
            // Registered while undoing, so this becomes the redo.
            undoManager.registerUndo(withTarget: library) { library in
                Task { @MainActor in await library.exclude(url) }
                registerUndoOfExclude(url, library: library, undoManager: undoManager)
            }
            undoManager.setActionName(name)
        }
        undoManager.setActionName(name)
    }
}

extension AddToPlaylistMenu {
    /// A submenu whose songs are resolved only when an item is chosen.
    init(resolve: @escaping () -> [Track.ID]) {
        self.init(trackIDs: [], resolve: resolve)
    }
}
