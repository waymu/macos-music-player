import Foundation
import PlayerCore

/// A row of a ``SongTable``. `id` is the track id, or a playlist entry id where a track can repeat.
nonisolated struct SongTableRow: Identifiable, Hashable, Sendable {
    let id: Int64
    let track: Track
    /// The "#" column: track number (albums) or position (playlists).
    var number: Int?
    /// Pre-formatted duration (`m:ss`).
    let time: String

    init(id: Int64? = nil, track: Track, number: Int? = nil) {
        self.id = id ?? track.id
        self.track = track
        self.number = number
        time = Formatting.duration(track.duration)
    }

    // Header-click proxies. The table only uses these key paths to tell which column was clicked;
    // sorting itself uses the library index's precomputed keys (see ``SongSort``).
    var sortTitle: String { track.displayTitle }
    var sortArtist: String { track.artist ?? "" }
    var sortAlbum: String { track.album ?? "" }
    var sortDuration: TimeInterval { track.duration }
    var sortDateAdded: Date { track.dateAdded }
    var sortSize: Int64 { track.stamp.size }
    var sortFileName: String { track.fileName }
}

/// What a song table asks to play: pass it to `AppModel.play(_:startingAt:from:togglesIfCurrent:)`.
nonisolated struct SongTablePlayRequest: Sendable, Equatable {
    let rows: [SongTableRow]
    let start: Int
    /// `true` only for a single-row activation (double-click/Return on one row): toggles play/pause when that
    /// row is already the current song. Menu and header Play never toggle.
    let togglesIfCurrent: Bool
    /// Only the selected rows (several), not the whole list: they get a queue of their own.
    var isSelection = false

    var trackIDs: [Track.ID] { rows.map(\.track.id) }
}

/// A sort key plus direction, storable in `@AppStorage` as e.g. `"title.forward"`.
nonisolated struct ListSort<Key: RawRepresentable & Hashable & Sendable>: Hashable, Sendable, RawRepresentable where Key.RawValue == String {
    var key: Key
    var order: SortOrder

    init(_ key: Key, _ order: SortOrder = .forward) {
        self.key = key
        self.order = order
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ".")
        guard parts.count == 2, let key = Key(rawValue: String(parts[0])) else { return nil }
        self.init(key, parts[1] == "reverse" ? .reverse : .forward)
    }

    var rawValue: String { "\(key.rawValue).\(order == .forward ? "forward" : "reverse")" }
}

typealias SongSort = ListSort<SongSortKey>
typealias AlbumSort = ListSort<AlbumSortKey>
typealias GroupSort = ListSort<GroupSortKey>

extension ListSort where Key == SongSortKey {
    static let songs = SongSort(LibraryDefaults.songSort.key, LibraryDefaults.songSort.order)
    static let artistSongs = SongSort(LibraryDefaults.artistSongSort.key, LibraryDefaults.artistSongSort.order)
    static let genreSongs = SongSort(LibraryDefaults.genreSongSort.key, LibraryDefaults.genreSongSort.order)
    static let folders = SongSort(.fileName)
}

/// Which songs a list shows, in what order: everything needed to compute its rows off the main actor.
nonisolated struct SongListQuery: Hashable, Sendable {
    /// The songs to show, in their intrinsic order; `nil` means the whole library.
    var trackIDs: [Track.ID]?
    /// `nil` keeps the intrinsic order (albums, playlists).
    var sort: SongSort?
    var search = ""
    /// Match the file name instead of the title (the "show file names" setting).
    var matchesFileNames = false

    /// Returns early (empty) once the calling task is cancelled, e.g. when a newer search supersedes it.
    func trackIDs(in index: LibraryIndex) -> [Track.ID] {
        var ids = trackIDs ?? index.tracks.map(\.id)
        if let sort { ids = index.sortedTrackIDs(ids, by: sort.key, order: sort.order) }
        guard !Task.isCancelled else { return [] }
        return index.searchTracks(SearchQuery(search), in: ids, matchingFileNames: matchesFileNames)
    }

    func rows(in index: LibraryIndex) -> [SongTableRow] {
        let ids = trackIDs(in: index)
        guard !Task.isCancelled else { return [] }
        return ids.compactMap { index.track($0).map { SongTableRow(track: $0) } }
    }
}

/// Pure rules shared by song tables.
nonisolated enum SongListLogic {
    /// What double-click / Return plays (UI spec B4.1): one row plays the whole visible list from that row
    /// (and toggles play/pause if it's already the current song); several selected rows play just the
    /// selection, in table order, without toggling.
    static func playRequest(rows: [SongTableRow], selected: Set<SongTableRow.ID>) -> SongTablePlayRequest? {
        guard !selected.isEmpty else { return nil }
        if selected.count == 1, let index = rows.firstIndex(where: { selected.contains($0.id) }) {
            return SongTablePlayRequest(rows: rows, start: index, togglesIfCurrent: true)
        }
        let chosen = rows.filter { selected.contains($0.id) }
        return chosen.isEmpty ? nil : SongTablePlayRequest(rows: chosen, start: 0, togglesIfCurrent: false, isSelection: true)
    }

    /// The song menu's Play on `selected` rows (in table order): one song plays alone in the list's own queue
    /// (deep pass QM-15, SO-3); several get a queue of their own (SO-14). `nil` when none of them is shown.
    static func menuPlayRequest(rows: [SongTableRow], selected: Set<SongTableRow.ID>) -> SongTablePlayRequest? {
        let chosen = rows.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return nil }
        return SongTablePlayRequest(rows: chosen, start: 0, togglesIfCurrent: false, isSelection: chosen.count > 1)
    }

    /// Whether songs dropped onto a table are that table's own drag coming back (a reorder): every dropped
    /// song is one of the dragged rows' songs, counting repeats. Accepts one or all of the dragged rows.
    static func isMove(dropped: [Track.ID], dragged: [Track.ID]) -> Bool {
        guard !dropped.isEmpty, !dragged.isEmpty else { return false }
        var remaining = Dictionary(dragged.map { ($0, 1) }, uniquingKeysWith: +)
        for id in dropped {
            guard let count = remaining[id], count > 0 else { return false }
            remaining[id] = count - 1
        }
        return true
    }

    /// Consecutive rows grouped by disc number, for multi-disc albums.
    static func discSections(_ rows: [SongTableRow]) -> [DiscSection] {
        var sections: [DiscSection] = []
        for row in rows {
            let disc = row.track.metadata.discNumber
            // `sections.last?.disc == disc` would be `nil == nil` (true) for an empty list and a row without a
            // disc number, then index sections[-1].
            if let last = sections.last, last.disc == disc {
                sections[sections.count - 1].rows.append(row)
            } else {
                sections.append(DiscSection(disc: disc, rows: [row]))
            }
        }
        return sections
    }

    struct DiscSection: Identifiable, Hashable {
        var disc: Int?
        var rows: [SongTableRow]
        var id: Int { disc ?? 0 }
        var title: String { disc.map { String(localized: "Disc \($0)") } ?? String(localized: "No Disc") }
    }

    /// Album grid layout for a content width (UI spec B4.4: tiles 160–220 pt with 20 pt spacing).
    static func gridLayout(width: CGFloat, minimum: CGFloat = 160, maximum: CGFloat = 220, spacing: CGFloat = 20) -> (columns: Int, tileWidth: CGFloat) {
        let available = width.isFinite ? max(width, minimum) : minimum
        let columns = max(1, Int((available + spacing) / (minimum + spacing)))
        let tile = (available - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        return (columns, min(max(tile, minimum), maximum).rounded(.down))
    }

    /// The Move to Trash confirmation title (B14).
    static func trashTitle(for tracks: [Track]) -> String {
        if tracks.count == 1, let track = tracks.first {
            return String(localized: "Move “\(track.displayTitle)” to the Trash?")
        }
        return String(localized: "Move \(tracks.count) songs to the Trash?")
    }
}
