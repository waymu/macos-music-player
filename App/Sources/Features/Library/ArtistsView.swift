import PlayerCore
import SwiftUI

/// Artists master–detail (UI spec B4.3).
struct ArtistsView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator
    @AppStorage("artists.sort") private var sort = GroupSort(LibraryDefaults.artistSort.key, LibraryDefaults.artistSort.order)
    @SceneStorage("artists.selection") private var selectedName: String?
    /// The list's width, as the user dragged it (in the app's defaults store; a throwaway suite in tests).
    @AppStorage("artists.listWidth") private var listWidth = 240.0
    @State private var search = SearchMemory.query(for: "artists")
    @State private var revealTrackID: Track.ID?
    @State private var tagEdit: TagEditRequest?
    /// Searched and sorted off the main actor (`nil` until the first result).
    @State private var computedArtists: [Artist]?
    /// The sort `computedArtists` is in (see `rebuiltWhenResorted`).
    @State private var artistsSort: GroupSort?

    var body: some View {
        let artists = computedArtists ?? []
        LibraryContent(
            emptyTitle: "No Artists", emptySymbol: "music.mic",
            emptyDescription: "They appear here once your songs have artist tags.", isEmpty: library.index.artists.isEmpty
        ) {
            // List + detail side by side, the list resizable. Never an HSplitView (it loops inside NavigationSplitView),
            // and the pair reports a zero minimum width: with the sidebar and inspector, the list plus the detail's
            // minimum can exceed the window, and the split view would re-lay out until AppKit throws.
            ResizableSplit(paneWidth: $listWidth, defaultWidth: 240, dividerLabel: String(localized: "List Width"),
                           dividerIdentifier: "artists.divider") {
                list(artists)
            } content: {
                if let name = selectedName, let artist = library.index.artist(named: name) {
                    ArtistDetailView(artist: artist, revealTrackID: $revealTrackID)
                        .id(artist.name)
                } else {
                    ContentUnavailableView("No Artist Selected", systemImage: "music.mic")
                }
            }
        }
        .navigationTitle("Artists")
        .navigationSubtitle(LibraryText.count(shown: computedArtists?.count, total: library.index.artists.count, searching: !search.isEmpty, format: Formatting.artistCount))
        .searchable(text: $search, placement: .toolbar, prompt: "Search Artists")
        .toolbar {
            ToolbarItem { SortMenu(sort: $sort) { $0 == .name ? String(localized: "Name") : String(localized: "Song Count") } }
        }
        .derived(
            $computedArtists, key: DerivedListKey(search: search, sort: sort, build: library.index.buildID), search: search,
            onUpdate: { [sort] artists in
                if artistsSort != sort { artistsSort = sort }
                restoreSelection(artists)
            }
        ) { [index = library.index, search, sort] in
            index.sortedArtists(index.searchArtists(SearchQuery(search)), by: sort.key, order: sort.order)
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
        .onChange(of: navigator.listSelection, initial: true) {
            guard let name = navigator.takeListSelection(for: .artists) else { return }
            if !artists.contains(where: { $0.name == name }) { search = "" }
            selectedName = name
        }
    }

    /// Keeps a valid selection: the restored one if it still exists, else the first artist. Skipped while the
    /// index is still empty (launch), so the saved selection isn't replaced (H6).
    private func restoreSelection(_ artists: [Artist]) {
        let index = library.index
        guard !index.tracks.isEmpty, selectedName.flatMap(index.artist(named:)) == nil else { return }
        selectedName = artists.first?.name
    }

    private func list(_ artists: [Artist]) -> some View {
        let index = library.index
        return List(selection: $selectedName) {
            ForEach(artists) { artist in
                VStack(alignment: .leading, spacing: 2) {
                    Text(artist.name).lineLimit(1)
                    Text(Formatting.artistSummary(artist)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
                .draggable(TrackDragPayload(trackIDs: index.playableTrackIDs(for: artist)))
            }
        }
        .contextMenu(forSelectionType: String.self) { names in
            if let artist = names.first.flatMap(library.index.artist(named:)) {
                ArtistMenu(artist: artist).menuEnvironment(app, tagEdit: TagEditAction(perform: { tagEdit = $0 }, isAvailable: true))
            }
        }
        .overlay {
            if computedArtists?.isEmpty == true, !search.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .rebuiltWhenResorted(artistsSort)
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
    /// Sorted off the main actor (`nil` until the first result).
    @State private var computedRows: [SongTableRow]?
    /// The sort `computedRows` is in (see `rebuiltWhenResorted`).
    @State private var rowsSort: SongSort?

    var body: some View {
        let index = library.index
        let rows = computedRows ?? []
        let albums = index.albums(of: artist)
        let playable = rows.isEmpty ? index.playableTrackIDs(for: artist) : rows.map(\.track.id)
        VStack(alignment: .leading, spacing: 0) {
            DetailHeader(
                title: artist.name, subtitleLine: Formatting.artistSummary(artist), isEmpty: playable.isEmpty,
                play: { app.play(playable, startingAt: 0, in: .artist(artist.name)) }, shuffle: { app.shuffle(playable, in: .artist(artist.name)) }
            ) {
                HeaderMoreMenu { SongsMoreMenuItems(trackIDs: playable) }
                    .menuEnvironment(app)
                    .disabled(playable.isEmpty)
            }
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
            if computedRows?.isEmpty == true {
                ContentUnavailableView("No Songs", systemImage: "music.note")
            } else {
                SongTable(
                    rows: rows, selection: $selection, sort: $sort, columns: [.status, .title, .album, .time, .dateAdded, .size, .fileName],
                    viewID: "artistSongs", stripesRows: false, onPlay: { app.play($0, in: .artist(artist.name)) },
                    scrollRequest: scrollRequest
                )
                .rebuiltWhenResorted(rowsSort)
            }
        }
        .derived(
            $computedRows, key: DerivedListKey(search: "", sort: sort, build: index.buildID, subject: artist.name), search: "",
            onUpdate: { [sort] rows in
                if rowsSort != sort {
                    rowsSort = sort
                    scrollRequest = selection.first.map { ScrollRequest(rowID: $0) }
                }
                revealIfPresent(in: rows)
            }
        ) { [index, artist, sort] in
            SongListQuery(trackIDs: artist.trackIDs, sort: sort).rows(in: index)
        }
        .onChange(of: revealTrackID, initial: true) { _, _ in revealIfPresent(in: computedRows ?? []) }
    }

    private func revealIfPresent(in rows: [SongTableRow]) {
        guard let id = revealTrackID, rows.contains(where: { $0.id == id }) else { return }
        selection = [id]
        scrollRequest = ScrollRequest(rowID: id)
        revealTrackID = nil
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.title3.weight(.semibold)).padding(.horizontal, 20).padding(.bottom, 8)
    }
}
