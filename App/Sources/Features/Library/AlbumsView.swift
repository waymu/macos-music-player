import PlayerCore
import SwiftUI

/// Albums grid (UI spec B4.4).
struct AlbumsView: View {
    @Environment(LibraryModel.self) private var library
    @AppStorage("albums.sort") private var sort = AlbumSort(LibraryDefaults.albumSort.key, LibraryDefaults.albumSort.order)
    @State private var search = SearchMemory.query(for: "albums")
    @State private var width: CGFloat = 800
    @State private var tagEdit: TagEditRequest?
    /// Searched and sorted off the main actor (`nil` until the first result). The grid width stays out of it.
    @State private var computedAlbums: [Album]?

    var body: some View {
        let albums = computedAlbums ?? []
        LibraryContent(
            emptyTitle: "No Albums", emptySymbol: "square.stack",
            emptyDescription: "They appear here once your songs have album tags.", isEmpty: library.index.albums.isEmpty
        ) {
            if computedAlbums?.isEmpty == true, !search.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                grid(albums)
            }
        }
        .navigationTitle("Albums")
        .navigationSubtitle(LibraryText.count(shown: computedAlbums?.count, total: library.index.albums.count, searching: !search.isEmpty, format: Formatting.albumCount))
        .searchable(text: $search, placement: .toolbar, prompt: "Search Albums")
        .toolbar {
            ToolbarItem {
                SortMenu(sort: $sort) { key in
                    switch key {
                    case .name: String(localized: "Name")
                    case .artist: String(localized: "Artist")
                    case .trackCount: String(localized: "Song Count")
                    }
                }
            }
        }
        .onChange(of: search) { _, text in SearchMemory.set(text, for: "albums") }
        .tagEditing($tagEdit)
        .derived($computedAlbums, key: DerivedListKey(search: search, sort: sort, build: library.index.buildID), search: search) {
            [index = library.index, search, sort] in
            index.sortedAlbums(index.searchAlbums(SearchQuery(search)), by: sort.key, order: sort.order)
        }
    }

    private func grid(_ albums: [Album]) -> some View {
        let layout = SongListLogic.gridLayout(width: width - 40)
        return ScrollView {
            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(layout.tileWidth), spacing: 20, alignment: .top), count: layout.columns),
                alignment: .leading, spacing: 20
            ) {
                ForEach(albums) { AlbumTile(album: $0, size: layout.tileWidth) }
            }
            .padding(20)
            // The grid's fixed columns depend on the measured width; don't let them become the minimum
            // width too, or the split view re-lays out in a loop.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityIdentifier("albums.grid")
    }
}

/// An album tile: artwork, name, and the artist (grid) or song count (artist album strip). Clicking opens
/// the album; hovering shows a play button (grid).
struct AlbumTile: View {
    enum Detail { case artist, songCount }

    let album: Album
    var size: CGFloat
    var cornerRadius: CGFloat = 8
    var detail: Detail = .artist
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.requestTagEdit) private var requestTagEdit
    @State private var isHovered = false

    var body: some View {
        NavigationLink(value: Route.album(artist: album.artist, name: album.name)) {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkView(track: album.artworkTrackID.flatMap(library.index.track), size: size, cornerRadius: cornerRadius)
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.name).font(.body.weight(.medium)).lineLimit(1)
                    Text(detail == .artist ? Formatting.artistName(album.artist) : Formatting.songCount(album.trackCount))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: size, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topLeading) {
            if isHovered, detail == .artist {
                Button("Play", systemImage: "play.fill") { app.play(album.trackIDs, startingAt: 0, in: .album(album.id)) }
                    .labelStyle(.iconOnly)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(.regularMaterial, in: .circle)
                    .buttonStyle(.plain)
                    .padding(8)
                    .offset(y: size - 46)
                    .help("Play")
            }
        }
        .onHover { isHovered = $0 }
        .draggable(TrackDragPayload(trackIDs: album.trackIDs))
        .contextMenu { AlbumMenu(album: album).menuEnvironment(app, tagEdit: requestTagEdit) }
        .accessibilityIdentifier("album.tile")
        .accessibilityLabel(album.name)
    }
}
