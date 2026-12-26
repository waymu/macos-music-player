import PlayerCore
import SwiftUI

/// Artists master–detail (UI spec B4.3).
struct ArtistsView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator
    @AppStorage("artists.sort") private var sort = GroupSort(LibraryDefaults.artistSort.key, LibraryDefaults.artistSort.order)
    @SceneStorage("artists.selection") private var selectedName: String?
    @State private var search = SearchMemory.query(for: "artists")
    @State private var revealTrackID: Track.ID?
    @State private var tagEdit: TagEditRequest?

    private var artists: [Artist] {
        let index = library.index
        return index.sortedArtists(index.searchArtists(SearchQuery(search)), by: sort.key, order: sort.order)
    }

    var body: some View {
        let artists = artists
        LibraryContent(
            emptyTitle: "No Artists", emptySymbol: "music.mic",
            emptyDescription: "They appear here once your songs have artist tags.", isEmpty: library.index.artists.isEmpty
        ) {
            // List + detail side by side. The HStack's minimum width (240 pt list + the detail's own
            // minimum) must not become the split-view column minimum: with the sidebar and inspector it
            // exceeds the window width at narrow sizes, the split view can't satisfy its constraints and
            // re-lays out until AppKit throws. Hence `minWidth: 0` below (and no HSplitView, which loops
            // on its own inside NavigationSplitView).
            HStack(spacing: 0) {
                list(artists)
                    .frame(width: 240)
                Divider()
                Group {
                    if let name = selectedName, let artist = library.index.artist(named: name) {
                        ArtistDetailView(artist: artist, revealTrackID: $revealTrackID)
                            .id(artist.name)
                    } else {
                        ContentUnavailableView("No Artist Selected", systemImage: "music.mic")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Artists")
        .navigationSubtitle(Formatting.artistCount(library.index.artists.count))
        .searchable(text: $search, placement: .toolbar, prompt: "Search Artists")
        .toolbar {
            ToolbarItem { SortMenu(sort: $sort) { $0 == .name ? String(localized: "Name") : String(localized: "Song Count") } }
        }
        .onChange(of: artists.first?.name, initial: true) { _, first in
            if selectedName.flatMap(library.index.artist(named:)) == nil { selectedName = first }
        }
        .onAppear {
            // Album artist link from an album's header.
            guard let name = LibraryNavigation.pendingArtist else { return }
            LibraryNavigation.pendingArtist = nil
            if !artists.contains(where: { $0.name == name }) { search = "" }
            selectedName = name
        }
        .onChange(of: search) { _, text in SearchMemory.set(text, for: "artists") }
        .tagEditing($tagEdit) { result in
            if case .artist(let name) = result { selectedName = name }
        }
        .onChange(of: navigator.revealRequest, initial: true) { _, request in
            let index = library.index
            guard let id = RevealTracker.claim(request, if: { index.track($0)?.artist.flatMap(index.artist(named:)) != nil }),
                  let name = index.track(id)?.artist else { return }
            if !artists.contains(where: { $0.name == name }) { search = "" }
            selectedName = name
            revealTrackID = id
        }
    }

    private func list(_ artists: [Artist]) -> some View {
        List(selection: $selectedName) {
            ForEach(artists) { artist in
                VStack(alignment: .leading, spacing: 2) {
                    Text(artist.name).lineLimit(1)
                    Text(Formatting.artistSummary(artist)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        }
        .contextMenu(forSelectionType: String.self) { names in
            if let artist = names.first.flatMap(library.index.artist(named:)) {
                ArtistMenu(artist: artist).menuEnvironment(app, tagEdit: TagEditAction(perform: { tagEdit = $0 }, isAvailable: true))
            }
        }
        .overlay {
            if artists.isEmpty, !search.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .accessibilityIdentifier("artists.list")
    }
}

/// Artist detail: header, the artist's albums, and their songs.
struct ArtistDetailView: View {
    let artist: Artist
    @Binding var revealTrackID: Track.ID?
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @AppStorage("artist.songs.sort") private var sort = SongSort.artistSongs
    @State private var selection: Set<SongTableRow.ID> = []
    @State private var scrollRequest: ScrollRequest?

    var body: some View {
        let index = library.index
        let rows = SongListQuery(trackIDs: artist.trackIDs, sort: sort).rows(in: index)
        let albums = index.albums(of: artist)
        let playable = rows.isEmpty ? index.playableTrackIDs(for: artist) : rows.map(\.track.id)
        VStack(alignment: .leading, spacing: 0) {
            DetailHeader(
                title: artist.name, subtitleLine: Formatting.artistSummary(artist), isEmpty: playable.isEmpty,
                play: { app.play(playable, startingAt: 0) }, shuffle: { app.shuffle(playable) }
            )
            if !albums.isEmpty {
                sectionTitle("Albums")
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(albums) { AlbumTile(album: $0, size: 110, cornerRadius: 6, detail: .songCount) }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.never)
                .fixedSize(horizontal: false, vertical: true) // don't take height from the song table
            }
            sectionTitle("Songs")
            if rows.isEmpty {
                ContentUnavailableView("No Songs", systemImage: "music.note")
            } else {
                SongTable(
                    rows: rows, selection: $selection, sort: $sort, columns: [.status, .title, .album, .time, .dateAdded, .size, .fileName],
                    viewID: "artistSongs", onPlay: { rows, start in app.play(rows.map(\.track.id), startingAt: start) },
                    scrollRequest: scrollRequest
                )
            }
        }
        .onChange(of: revealTrackID, initial: true) { _, id in
            guard let id, rows.contains(where: { $0.id == id }) else { return }
            selection = [id]
            scrollRequest = ScrollRequest(rowID: id)
            revealTrackID = nil
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.title3.weight(.semibold)).padding(.horizontal, 20).padding(.bottom, 8)
    }
}
