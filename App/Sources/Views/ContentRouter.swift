import PlayerCore
import SwiftUI

/// Shows the view for the selected sidebar item.
struct ContentRouter: View {
    let item: SidebarItem?
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Group {
            if library.isLoaded, !library.hasFolders, item != nil, !isPlaylist {
                AddMusicView()
            } else {
                switch item {
                case .songs: SongsView()
                case .artists: ArtistsView()
                case .albums: AlbumsView()
                case .genres: GenresView()
                case .folders: FoldersView()
                case .playlist(let id): PlaylistDetailView(playlistID: id)
                case nil: ContentUnavailableView("Select an Item", systemImage: "sidebar.left")
                }
            }
        }
    }

    private var isPlaylist: Bool {
        if case .playlist = item { true } else { false }
    }
}

/// Destinations pushed inside a section (album detail, subfolders).
struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .album(let artist, let name): AlbumDetailView(artist: artist, name: name)
        case .folder(let path): FolderView(path: path)
        }
    }
}

/// First-run state when no music folders are set up (B15).
struct AddMusicView: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        ContentUnavailableView {
            Label("Add Your Music", systemImage: "music.note.house")
        } description: {
            Text("Choose a folder that contains music to build your library.")
        } actions: {
            Button("Add Folder…") { FolderPicker.addFolder(to: library) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }
}

/// Presents the folder chooser and adds the result to the library.
enum FolderPicker {
    @MainActor
    static func addFolder(to library: LibraryModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Add Folder")
        panel.message = String(localized: "Choose a folder that contains music.")
        panel.directoryURL = FolderAccess.userMusicFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await library.addFolder(url) }
    }
}
