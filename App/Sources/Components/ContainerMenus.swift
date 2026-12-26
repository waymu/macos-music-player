import PlayerCore
import SwiftUI

/// Play · Shuffle · Play Next · Add to Queue · Add to Playlist ▸, shared by the container menus (UI spec B6).
/// `tracks` is resolved only when an item is chosen.
struct ContainerPlayItems: View {
    let tracks: () -> [Track.ID]
    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Play", systemImage: "play") { app.play(tracks(), startingAt: 0) }
        Button("Shuffle", systemImage: "shuffle") { app.shuffle(tracks()) }
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { app.playNext(tracks()) }
        Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { app.addToQueue(tracks()) }
        AddToPlaylistMenu(resolve: tracks)
    }
}

struct AlbumMenu: View {
    let album: Album

    var body: some View {
        ContainerPlayItems { album.trackIDs }
        Divider()
        Button("Edit Album Info…", systemImage: "pencil") {}
            .disabled(true) // P1
    }
}

struct ArtistMenu: View {
    let artist: Artist
    @Environment(LibraryModel.self) private var library

    var body: some View {
        ContainerPlayItems { [index = library.index] in index.playableTrackIDs(for: artist) }
        Divider()
        Button("Rename Artist…", systemImage: "pencil") {}
            .disabled(true) // P1
    }
}

struct GenreMenu: View {
    let genre: Genre

    var body: some View {
        ContainerPlayItems { genre.trackIDs }
        Divider()
        Button("Rename Genre…", systemImage: "pencil") {}
            .disabled(true) // P1
    }
}

/// Menu for a folder inside the library, or for a library root folder (`onRemoveRoot` set).
struct FolderMenu: View {
    let path: String
    let url: URL
    /// For a library root: "Remove from Library…" (the caller confirms).
    var onRemoveRoot: (() -> Void)?

    @Environment(LibraryModel.self) private var library
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        ContainerPlayItems { [index = library.index] in index.allTrackIDs(inFolder: path) }
        Divider()
        Button("Show in Finder", systemImage: "arrow.right.circle") {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        if let onRemoveRoot {
            Button("Rescan Folder", systemImage: "arrow.clockwise") { library.scan(paths: [url]) }
            Divider()
            Button("Remove from Library…", systemImage: "minus.circle", action: onRemoveRoot)
        } else {
            Divider()
            Button("Exclude from Library", systemImage: "eye.slash") { exclude() }
        }
    }

    /// Excludes immediately; undoable ("Undo Exclude Folder").
    private func exclude() {
        let library = library
        Task { await library.exclude(url) }
        undoManager?.registerUndo(withTarget: library) { [url] library in
            Task { @MainActor in await library.include(url) }
        }
        undoManager?.setActionName(String(localized: "Exclude Folder"))
    }
}

extension AddToPlaylistMenu {
    /// A submenu whose songs are resolved only when an item is chosen.
    init(resolve: @escaping () -> [Track.ID]) {
        self.init(trackIDs: [], resolve: resolve)
    }
}
