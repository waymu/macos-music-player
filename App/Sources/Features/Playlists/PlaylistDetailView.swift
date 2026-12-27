import PlayerCore
import SwiftUI

/// A playlist's songs in manual order (docs/research/android-ui.md B4.7).
struct PlaylistDetailView: View {
    let playlistID: Playlist.ID

    @Environment(AppModel.self) private var app
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator
    @Environment(\.undoManager) private var undoManager
    @State private var entries: [PlaylistEntry] = []
    @State private var rows: [SongTableRow] = []
    /// What the header counts: the visible songs, and how many are hidden (OUR-FIL-13).
    @State private var counts = PlaylistCounts()
    @State private var selection: Set<SongTableRow.ID> = []
    @State private var searchText = ""
    @State private var isConfirmingDelete = false

    private var playlist: Playlist? { playlists.playlist(playlistID) }
    private var queueSource: QueueSource { .playlist(playlistID, name: playlist?.name ?? "") }

    /// Rebuilds the visible rows; runs only when entries, the search or the library change.
    private func rebuildRows() {
        let all = entries.enumerated().compactMap { offset, entry in
            library.tracksByID[entry.trackID].map { SongTableRow(id: entry.id, track: $0, number: offset + 1) }
        }
        counts = PlaylistCounts(entries: entries, tracksByID: library.tracksByID)
        let query = SearchQuery(searchText)
        rows = query.isEmpty ? all : all.filter { query.matches($0.track.displayTitle, $0.track.artist, $0.track.album) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let playlist {
                PlaylistHeader(
                    playlist: playlist,
                    counts: counts,
                    onPlay: { app.play(entries.map(\.trackID), in: queueSource) },
                    onShuffle: { app.shuffle(entries.map(\.trackID), in: queueSource) },
                    onSort: sort,
                    onDelete: { isConfirmingDelete = true }
                )
                Divider()
            }
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("Playlist Is Empty", systemImage: "music.note.list")
                } description: {
                    Text("Drag songs here, or use Add to Playlist in any song’s menu.")
                }
                .dropDestination(for: TrackDragPayload.self) { payloads, _ in
                    insert(payloads.flatMap(\.trackIDs), at: 0)
                    return true
                }
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                SongTable(
                    rows: rows,
                    selection: $selection,
                    columns: .playlist,
                    viewID: "playlist",
                    menuContext: .playlist,
                    onPlay: { app.play($0, in: queueSource) },
                    onDelete: { remove($0) },
                    onMove: searchText.isEmpty ? { move($0, $1) } : nil,
                    onInsert: searchText.isEmpty ? { ids, index in insert(ids, at: index) } : nil
                )
            }
        }
        .navigationTitle(playlist?.name ?? "")
        .navigationSubtitle(playlist == nil ? "" : counts.summary)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search Playlist")
        .task(id: playlistID) { await observeEntries() }
        .onChange(of: entries) { rebuildRows() }
        .onChange(of: searchText) { rebuildRows() }
        .onChange(of: library.index.buildID) { rebuildRows() }
        .confirmationDialog(
            String(localized: "Delete the playlist “\(playlist?.name ?? "")”?"),
            isPresented: $isConfirmingDelete
        ) {
            Button("Delete", role: .destructive) {
                Task { await playlists.delete([playlistID]) }
                navigator.selection = .songs
            }
        } message: {
            Text("The songs stay in your library.")
        }
    }

    private func observeEntries() async {
        do {
            for try await latest in playlists.observeEntries(of: playlistID) {
                entries = latest
                playlists.cachedEntries[playlistID] = latest
            }
        } catch {
            Log.ui.error("Playlist entries observation failed: \(error, privacy: .public)")
        }
    }

    // MARK: Editing (all undoable)

    private func remove(_ ids: Set<SongTableRow.ID>) {
        let previous = entries.map(\.trackID)
        Task { await playlists.removeEntries(Array(ids), from: playlistID) }
        registerUndo(restoring: previous, actionName: String(localized: "Remove from Playlist"))
        selection.subtract(ids)
    }

    /// `source`/`destination` are row offsets; rows leave out entries of hidden songs, so they're mapped to
    /// entry offsets first (parity PL-10: otherwise the wrong entries moved).
    private func move(_ source: IndexSet, _ destination: Int) {
        let previous = entries.map(\.trackID)
        let rowIDs = rows.map(\.id), entryIDs = entries.map(\.id)
        let entrySource = PlaylistRowMapping.entryOffsets(forRows: source, rows: rowIDs, entries: entryIDs)
        let entryDestination = PlaylistRowMapping.entryOffset(forRowOffset: destination, rows: rowIDs, entries: entryIDs)
        Task { await playlists.moveEntries(in: playlistID, fromOffsets: entrySource, toOffset: entryDestination) }
        registerUndo(restoring: previous, actionName: String(localized: "Move Songs"))
    }

    private func insert(_ trackIDs: [Track.ID], at index: Int) {
        guard !trackIDs.isEmpty else { return }
        let previous = entries.map(\.trackID)
        let entryIndex = PlaylistRowMapping.entryOffset(forRowOffset: index, rows: rows.map(\.id), entries: entries.map(\.id))
        Task { [playlistID] in
            do {
                try await app.database.insertTracks(trackIDs, intoPlaylist: playlistID, at: entryIndex)
            } catch {
                Log.database.error("Couldn't add songs to playlist \(playlistID): \(error, privacy: .public)")
            }
        }
        registerUndo(restoring: previous, actionName: String(localized: "Add to Playlist"))
    }

    /// "Sort Playlist By" permanently reorders the entries.
    private func sort(_ key: SongSortKey, _ order: SortOrder) {
        let previous = entries.map(\.trackID)
        // Entries of hidden songs aren't in the index; they must survive the rewrite (parity PL-11).
        let sorted = library.index.sortedTrackIDsKeepingUnknown(previous, by: key, order: order)
        Task { [playlistID] in
            do {
                try await app.database.replaceEntries(of: playlistID, with: sorted)
            } catch {
                Log.database.error("Couldn't sort playlist \(playlistID): \(error, privacy: .public)")
            }
        }
        registerUndo(restoring: previous, actionName: String(localized: "Sort Playlist"))
    }

    private func registerUndo(restoring trackIDs: [Track.ID], actionName: String) {
        playlists.registerUndo(undoManager, playlistID: playlistID, restoring: trackIDs, actionName: actionName)
    }
}

private struct PlaylistHeader: View {
    let playlist: Playlist
    let counts: PlaylistCounts
    let onPlay: () -> Void
    let onShuffle: () -> Void
    let onSort: (SongSortKey, SortOrder) -> Void
    let onDelete: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var navigator

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name).font(.title).bold().lineLimit(1)
                Text(counts.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help(counts.hidden > 0 ? String(localized: "Hidden by an excluded folder or the minimum length", comment: "Help tag of a playlist's hidden-song count") : "")
            }
            Spacer()
            Button(action: onPlay) { Label("Play", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("detail.play")
            Button(action: onShuffle) { Label("Shuffle", systemImage: "shuffle") }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("detail.shuffle")
            Menu {
                Button("Rename") {
                    navigator.renamingPlaylistID = playlist.id
                }
                Menu("Sort Playlist By") {
                    Button("Name") { onSort(.title, .forward) }
                    Button("Artist") { onSort(.artist, .forward) }
                    Button("Album") { onSort(.album, .forward) }
                    Button("Duration") { onSort(.duration, .forward) }
                    Button("Date Added") { onSort(.dateAdded, .reverse) }
                }
                Button("Export Playlist…") { PlaylistExporter.export(playlist, app: app) }
                Divider()
                Button("Delete Playlist…", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
        }
        .controlSize(.large)
        .disabled(false)
        .padding(20)
    }
}

/// Maps positions among a playlist's visible rows to positions among all its entries. Rows leave out entries
/// whose songs are hidden (excluded folder, below the minimum length).
nonisolated enum PlaylistRowMapping {
    /// "Before row i" becomes "before that row's entry"; past the last row becomes right after its entry.
    static func entryOffset(forRowOffset offset: Int, rows: [PlaylistEntry.ID], entries: [PlaylistEntry.ID]) -> Int {
        if rows.indices.contains(offset), let index = entries.firstIndex(of: rows[offset]) { return index }
        if let last = rows.last, let index = entries.firstIndex(of: last) { return index + 1 }
        return entries.count
    }

    static func entryOffsets(forRows rowOffsets: IndexSet, rows: [PlaylistEntry.ID], entries: [PlaylistEntry.ID]) -> IndexSet {
        IndexSet(rowOffsets.compactMap { rows.indices.contains($0) ? entries.firstIndex(of: rows[$0]) : nil })
    }
}

/// A playlist's header numbers (OUR-FIL-13): only the songs it shows, as the rows do, plus how many it hides. Hidden
/// songs (in an excluded folder, or shorter than the minimum length) stay in the playlist so they come back.
struct PlaylistCounts: Equatable {
    var visible = 0
    var duration: TimeInterval = 0
    var hidden = 0

    init() {}

    init(entries: [PlaylistEntry], tracksByID: [Track.ID: Track]) {
        for entry in entries {
            if let track = tracksByID[entry.trackID] {
                visible += 1
                duration += track.duration
            } else {
                hidden += 1
            }
        }
    }

    /// "20 songs · 1 hr, 12 min · 4 hidden".
    var summary: String {
        let shown = Formatting.songsSummary(count: visible, duration: duration)
        guard hidden > 0 else { return shown }
        return String(localized: "\(shown) · \(hidden) hidden", comment: "Playlist header: visible songs · how many are hidden")
    }
}
