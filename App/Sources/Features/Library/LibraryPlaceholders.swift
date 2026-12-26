import SwiftUI

// PLACEHOLDERS — owned by the library UI engineer (session macos-music-player-cb), who replaces this file.

struct SongsView: View {
    var body: some View { ContentUnavailableView("Songs", systemImage: "music.note") }
}

struct ArtistsView: View {
    var body: some View { ContentUnavailableView("Artists", systemImage: "music.mic") }
}

struct AlbumsView: View {
    var body: some View { ContentUnavailableView("Albums", systemImage: "square.stack") }
}

struct GenresView: View {
    var body: some View { ContentUnavailableView("Genres", systemImage: "guitars") }
}

struct FoldersView: View {
    var body: some View { ContentUnavailableView("Folders", systemImage: "folder") }
}

struct AlbumDetailView: View {
    let artist: String?
    let name: String
    var body: some View { ContentUnavailableView(name, systemImage: "square.stack") }
}

struct FolderView: View {
    let path: String
    var body: some View { ContentUnavailableView(path, systemImage: "folder") }
}
