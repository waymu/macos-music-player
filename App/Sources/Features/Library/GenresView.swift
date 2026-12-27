import PlayerCore
import SwiftUI

/// Genres master–detail (UI spec B4.5).
struct GenresView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator
    @AppStorage("genres.sort") private var sort = GroupSort(LibraryDefaults.genreSort.key, LibraryDefaults.genreSort.order)
    @SceneStorage("genres.selection") private var selectedName: String?
    /// The list's width, as the user dragged it (in the app's defaults store; a throwaway suite in tests).
    @AppStorage("genres.listWidth") private var listWidth = 240.0
    @State private var search = SearchMemory.query(for: "genres")
    @State private var revealTrackID: Track.ID?
    @State private var tagEdit: TagEditRequest?
    /// Searched and sorted off the main actor (`nil` until the first result).
    @State private var computedGenres: [Genre]?
    /// The sort `computedGenres` is in (see `rebuiltWhenResorted`).
    @State private var genresSort: GroupSort?

    var body: some View {
        let genres = computedGenres ?? []
        LibraryContent(
            emptyTitle: "No Genres", emptySymbol: "guitars",
            emptyDescription: "They appear here once your songs have genre tags.", isEmpty: library.index.genres.isEmpty
        ) {
            // List + detail side by side, the list resizable. Never an HSplitView (it loops inside NavigationSplitView),
            // and the pair reports a zero minimum width: with the sidebar and inspector, the list plus the detail's
            // minimum can exceed the window, and the split view would re-lay out until AppKit throws.
            ResizableSplit(paneWidth: $listWidth, defaultWidth: 240, dividerLabel: String(localized: "List Width"),
                           dividerIdentifier: "genres.divider") {
                list(genres)
            } content: {
                if let name = selectedName, let genre = library.index.genre(named: name) {
                    GenreDetailView(genre: genre, revealTrackID: $revealTrackID)
                        .id(genre.name)
                } else {
                    ContentUnavailableView("No Genre Selected", systemImage: "guitars")
                }
            }
        }
        .navigationTitle("Genres")
        .navigationSubtitle(LibraryText.count(shown: computedGenres?.count, total: library.index.genres.count, searching: !search.isEmpty, format: Formatting.genreCount))
        .searchable(text: $search, placement: .toolbar, prompt: "Search Genres")
        .toolbar {
            ToolbarItem { SortMenu(sort: $sort) { $0 == .name ? String(localized: "Name") : String(localized: "Song Count") } }
        }
        .derived(
            $computedGenres, key: DerivedListKey(search: search, sort: sort, build: library.index.buildID), search: search,
            onUpdate: { [sort] genres in
                if genresSort != sort { genresSort = sort }
                restoreSelection(genres)
            }
        ) { [index = library.index, search, sort] in
            index.sortedGenres(index.searchGenres(SearchQuery(search)), by: sort.key, order: sort.order)
        }
        .onChange(of: search) { _, text in SearchMemory.set(text, for: "genres") }
        .tagEditing($tagEdit) { result in
            if case .genre(let name) = result { selectedName = name }
        }
        .onChange(of: navigator.revealRequest, initial: true) { _, request in
            let index = library.index
            guard let id = RevealTracker.claim(request, if: { index.track($0)?.metadata.genres.isEmpty == false }),
                  let track = index.track(id) else { return }
            // Keep the selected genre if the song is in it, otherwise show its first genre.
            let name = track.metadata.genres.contains(selectedName ?? "") ? selectedName : track.metadata.genres.first
            if let name, !genres.contains(where: { $0.name == name }) { search = "" }
            selectedName = name
            revealTrackID = id
        }
        .onChange(of: navigator.listSelection, initial: true) {
            guard let name = navigator.takeListSelection(for: .genres) else { return }
            if !genres.contains(where: { $0.name == name }) { search = "" }
            selectedName = name
        }
    }

    /// Keeps a valid selection; skipped while the index is still empty (launch) so the saved one survives (H6).
    private func restoreSelection(_ genres: [Genre]) {
        let index = library.index
        guard !index.tracks.isEmpty, selectedName.flatMap(index.genre(named:)) == nil else { return }
        selectedName = genres.first?.name
    }

    private func list(_ genres: [Genre]) -> some View {
        List(selection: $selectedName) {
            ForEach(genres) { genre in
                VStack(alignment: .leading, spacing: 2) {
                    Text(genre.name).lineLimit(1)
                    Text(Formatting.songsSummary(count: genre.trackCount, duration: genre.duration))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
                .draggable(TrackDragPayload(trackIDs: genre.trackIDs))
            }
        }
        .contextMenu(forSelectionType: String.self) { names in
            if let genre = names.first.flatMap(library.index.genre(named:)) {
                GenreMenu(genre: genre).menuEnvironment(app, tagEdit: TagEditAction(perform: { tagEdit = $0 }, isAvailable: true))
            }
        }
        .overlay {
            if computedGenres?.isEmpty == true, !search.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .rebuiltWhenResorted(genresSort)
        .accessibilityIdentifier("genres.list")
    }
}

/// Genre detail: header and the genre's songs.
struct GenreDetailView: View {
    let genre: Genre
    @Binding var revealTrackID: Track.ID?
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @AppStorage("genre.songs.sort") private var sort = SongSort.genreSongs
    @State private var selection: Set<SongTableRow.ID> = []
    @State private var scrollRequest: ScrollRequest?
    /// Sorted off the main actor (`nil` until the first result).
    @State private var computedRows: [SongTableRow]?
    /// The sort `computedRows` is in (see `rebuiltWhenResorted`).
    @State private var rowsSort: SongSort?

    var body: some View {
        let rows = computedRows ?? []
        let trackIDs = rows.isEmpty ? genre.trackIDs : rows.map(\.track.id)
        VStack(alignment: .leading, spacing: 0) {
            DetailHeader(
                title: genre.name, subtitleLine: Formatting.songsSummary(count: genre.trackCount, duration: genre.duration),
                isEmpty: genre.trackIDs.isEmpty, play: { app.play(trackIDs, startingAt: 0, in: .genre(genre.name)) },
                shuffle: { app.shuffle(trackIDs, in: .genre(genre.name)) }
            ) {
                HeaderMoreMenu { SongsMoreMenuItems(trackIDs: trackIDs) }
                    .menuEnvironment(app)
                    .disabled(trackIDs.isEmpty)
            }
            if computedRows?.isEmpty == true {
                ContentUnavailableView("No Songs", systemImage: "music.note")
            } else {
                SongTable(
                    rows: rows, selection: $selection, sort: $sort, viewID: "genreSongs", stripesRows: false,
                    onPlay: { app.play($0, in: .genre(genre.name)) },
                    scrollRequest: scrollRequest
                )
                .rebuiltWhenResorted(rowsSort)
            }
        }
        .derived(
            $computedRows, key: DerivedListKey(search: "", sort: sort, build: library.index.buildID, subject: genre.name), search: "",
            onUpdate: { [sort] rows in
                if rowsSort != sort {
                    rowsSort = sort
                    scrollRequest = selection.first.map { ScrollRequest(rowID: $0) }
                }
                revealIfPresent(in: rows)
            }
        ) { [index = library.index, genre, sort] in
            SongListQuery(trackIDs: genre.trackIDs, sort: sort).rows(in: index)
        }
        .onChange(of: revealTrackID, initial: true) { _, _ in revealIfPresent(in: computedRows ?? []) }
    }

    private func revealIfPresent(in rows: [SongTableRow]) {
        guard let id = revealTrackID, rows.contains(where: { $0.id == id }) else { return }
        selection = [id]
        scrollRequest = ScrollRequest(rowID: id)
        revealTrackID = nil
    }
}
