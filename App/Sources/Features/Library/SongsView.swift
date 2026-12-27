import PlayerCore
import SwiftUI

/// All songs (UI spec B4.2): the shared song table with header sorting, search and Shuffle All.
struct SongsView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator
    @Environment(AppSettings.self) private var settings
    @AppStorage("songs.sort") private var sort = SongSort.songs
    @State private var search = SearchMemory.query(for: "songs")
    @State private var rows: [SongTableRow]?
    /// The sort `rows` are in (see `rebuiltWhenResorted`).
    @State private var rowsSort: SongSort?
    @State private var selection: Set<SongTableRow.ID> = []
    @State private var scrollRequest: ScrollRequest?
    @State private var pendingReveal: Track.ID?

    /// Search results get a queue of their own ("Search: …").
    private var queueSource: QueueSource { search.isEmpty ? .songs : .search(search) }

    private var query: SongListQuery {
        SongListQuery(sort: sort, search: search, matchesFileNames: settings.showsFileNames)
    }

    var body: some View {
        LibraryContent {
            if let rows {
                if rows.isEmpty, !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    SongTable(
                        rows: rows, selection: $selection, sort: $sort, viewID: "songs",
                        onPlay: { app.play($0, in: queueSource) },
                        scrollRequest: scrollRequest
                    )
                    .rebuiltWhenResorted(rowsSort)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Songs")
        .navigationSubtitle(LibraryText.count(shown: rows?.count, total: library.index.tracks.count, searching: !search.isEmpty, format: Formatting.songCount))
        .searchable(text: $search, placement: .toolbar, prompt: "Search Songs")
        .toolbar {
            ToolbarItemGroup {
                // The visible rows from the first, honoring the shuffle mode of a new queue (deep pass NAV-5).
                Button("Play", systemImage: "play.fill") {
                    app.play(rows?.map(\.track.id) ?? [], in: queueSource)
                }
                .help("Play All")
                .disabled(rows?.isEmpty ?? true)
                .accessibilityIdentifier("songs.play")
                Button("Shuffle All", systemImage: "shuffle") {
                    app.shuffle(rows?.map(\.track.id) ?? [], in: queueSource)
                }
                .help("Shuffle All")
                .disabled(rows?.isEmpty ?? true)
            }
        }
        .derived($rows, key: DerivedKey(query: query, build: library.index.buildID), search: search, onUpdate: { [sort] rows in
            if rowsSort != sort {
                rowsSort = sort
                scrollRequest = selection.first.map { ScrollRequest(rowID: $0) } // the rebuilt table starts at the top
            }
            revealPending(rows)
        }) {
            [index = library.index, query] in query.rows(in: index)
        }
        .onChange(of: search) { _, text in SearchMemory.set(text, for: "songs") }
        .onChange(of: navigator.revealRequest, initial: true) { _, request in
            if let id = RevealTracker.claim(request, if: { library.tracksByID[$0] != nil }) { reveal(id) }
        }
    }

    nonisolated private struct DerivedKey: Hashable, Sendable {
        let query: SongListQuery
        let build: UUID
    }

    /// Selects and scrolls to a song, clearing the search if it hides the song.
    private func reveal(_ id: Track.ID) {
        if rows?.contains(where: { $0.id == id }) == true {
            selection = [id]
            scrollRequest = ScrollRequest(rowID: id)
        } else {
            pendingReveal = id
            search = ""
        }
    }

    private func revealPending(_ rows: [SongTableRow]) {
        guard let id = pendingReveal, rows.contains(where: { $0.id == id }) else { return }
        pendingReveal = nil
        selection = [id]
        scrollRequest = ScrollRequest(rowID: id)
    }
}
