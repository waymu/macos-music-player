import Foundation

/// An immutable, indexed snapshot of the library that every library view reads: albums, artists, genres,
/// the folder tree, and precomputed sort and search keys.
///
/// Build it off the main actor after each scan (`O(n log n)`; ~50k tracks well under a second). Missing
/// tracks are included everywhere (the UI dims them). Derivation rules follow the Android app: an album
/// is (album artist, name) with the album artist falling back to the track artist; tracks without an
/// album tag belong to no album; artists include album-only artists; genres come pre-split.
public struct LibraryIndex: Sendable {
    public static let empty = LibraryIndex(tracks: [], roots: [])

    /// All tracks, in the order given.
    public let tracks: [Track]
    /// Library root folders, in the order given.
    public let roots: [URL]
    /// Sorted by name (then album artist).
    public let albums: [Album]
    /// Sorted by name.
    public let artists: [Artist]
    /// Sorted by name.
    public let genres: [Genre]
    /// One node per root, in the order of ``roots``.
    public let rootFolders: [FolderNode]
    /// Number of tracks whose file is missing.
    public let missingTrackCount: Int
    /// Total duration of all tracks, in seconds.
    public let totalDuration: TimeInterval
    /// Unique per build: use it to tell that the index changed (e.g. as a `.task(id:)` key).
    public let buildID = UUID()

    /// Per-track keys, parallel to ``tracks``.
    let entries: [Entry]
    let positions: [Track.ID: Int]
    let albumPositions: [Album.ID: Int]
    let artistPositions: [String: Int]
    let genrePositions: [String: Int]
    let folders: [String: FolderNode]

    struct Entry: Sendable {
        let title: SortKey
        let artist: SortKey
        let album: SortKey
        let fileName: SortKey
        let titleSearch: SearchKey
        let fileNameSearch: SearchKey
        let artistSearch: SearchKey
        let albumSearch: SearchKey
    }

    /// Builds the index. Synchronous and CPU-bound: call it from a background task.
    public init(tracks: [Track], roots: [URL]) {
        let signpost = Log.signposter.beginInterval("Index build", id: Log.signposter.makeSignpostID(), "\(tracks.count) tracks")
        defer { Log.signposter.endInterval("Index build", signpost) }
        self.tracks = tracks
        self.roots = roots
        let entries = tracks.map { track in
            Entry(
                title: SortKey(track.displayTitle), artist: SortKey(track.artist), album: SortKey(track.album),
                fileName: SortKey(track.fileName),
                titleSearch: SearchKey(track.displayTitle), fileNameSearch: SearchKey(track.fileName),
                artistSearch: SearchKey(track.artist), albumSearch: SearchKey(track.album)
            )
        }
        self.entries = entries
        positions = Dictionary(tracks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        missingTrackCount = tracks.count { $0.isMissing }
        totalDuration = tracks.reduce(0) { $0 + $1.duration }

        let order = TrackOrder(tracks: tracks, entries: entries)
        let albums = Self.makeAlbums(tracks: tracks, order: order)
        self.albums = albums
        albumPositions = Dictionary(albums.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let artists = Self.makeArtists(tracks: tracks, albums: albums, order: order)
        self.artists = artists
        artistPositions = Dictionary(artists.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        let genres = Self.makeGenres(tracks: tracks, order: order)
        self.genres = genres
        genrePositions = Dictionary(genres.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        let folders = FolderTreeBuilder(tracks: tracks, roots: roots, order: order).build()
        self.folders = folders
        rootFolders = roots.compactMap { folders[$0.libraryPath] }
    }

    // MARK: Building

    private static func makeAlbums(tracks: [Track], order: TrackOrder) -> [Album] {
        var groups: [Album.ID: [Int]] = [:]
        for (position, track) in tracks.enumerated() {
            if let id = Album.ID(track.metadata) { groups[id, default: []].append(position) }
        }
        let albums = groups.map { id, members in
            let sorted = members.sorted { order.albumOrder($0, $1) < 0 }
            let albumTracks = sorted.map { tracks[$0] }
            return Album(
                id: id, trackIDs: albumTracks.map(\.id), duration: albumTracks.reduce(0) { $0 + $1.duration },
                artworkTrackID: albumTracks.first { $0.metadata.hasArtwork }?.id,
                year: albumTracks.lazy.compactMap(\.metadata.year).first,
                hasMultipleArtists: Set(albumTracks.map(\.artist)).count > 1,
                discNumbers: Set(albumTracks.compactMap(\.metadata.discNumber)).sorted(),
                nameKey: SortKey(id.name), artistKey: SortKey(id.artist),
                search: [SearchKey(id.name), SearchKey(id.artist)]
            )
        }
        return albums.sorted { ($0.nameKey, $0.artistKey, $0.name, $0.artist ?? "") < ($1.nameKey, $1.artistKey, $1.name, $1.artist ?? "") }
    }

    private static func makeArtists(tracks: [Track], albums: [Album], order: TrackOrder) -> [Artist] {
        var trackGroups: [String: [Int]] = [:]
        for (position, track) in tracks.enumerated() {
            if let artist = track.artist, !artist.isEmpty { trackGroups[artist, default: []].append(position) }
        }
        var albumGroups: [String: [Album.ID]] = [:]
        for album in albums { // already sorted by name
            if let artist = album.artist, !artist.isEmpty { albumGroups[artist, default: []].append(album.id) }
        }
        let names = Set(trackGroups.keys).union(albumGroups.keys)
        let artists = names.map { name in
            let members = (trackGroups[name] ?? []).sorted { order.artistOrder($0, $1) < 0 }
            return Artist(
                name: name, trackIDs: members.map { tracks[$0].id }, albumIDs: albumGroups[name] ?? [],
                nameKey: SortKey(name), search: SearchKey(name)
            )
        }
        return artists.sorted { ($0.nameKey, $0.name) < ($1.nameKey, $1.name) }
    }

    private static func makeGenres(tracks: [Track], order: TrackOrder) -> [Genre] {
        var groups: [String: [Int]] = [:]
        for (position, track) in tracks.enumerated() {
            for genre in Set(track.metadata.genres) { groups[genre, default: []].append(position) }
        }
        let genres = groups.map { name, members in
            let sorted = members.sorted { order.artistAlbumOrder($0, $1) < 0 }
            return Genre(
                name: name, trackIDs: sorted.map { tracks[$0].id },
                duration: sorted.reduce(0) { $0 + tracks[$1].duration },
                nameKey: SortKey(name), search: SearchKey(name)
            )
        }
        return genres.sorted { ($0.nameKey, $0.name) < ($1.nameKey, $1.name) }
    }
}

/// Three-way comparisons of track positions using precomputed keys.
struct TrackOrder {
    let tracks: [Track]
    let entries: [LibraryIndex.Entry]

    /// Disc, then track number (missing first), then file name.
    func albumOrder(_ a: Int, _ b: Int) -> Int {
        let (ma, mb) = (tracks[a].metadata, tracks[b].metadata)
        if let result = nonZero(compareNilFirst(ma.discNumber, mb.discNumber)) { return result }
        if let result = nonZero(compareNilFirst(ma.trackNumber, mb.trackNumber)) { return result }
        if let result = nonZero(SortKey.compare(entries[a].fileName, entries[b].fileName)) { return result }
        return compareNilFirst(tracks[a].id, tracks[b].id)
    }

    /// Album, then album order.
    func artistOrder(_ a: Int, _ b: Int) -> Int {
        nonZero(SortKey.compare(entries[a].album, entries[b].album)) ?? albumOrder(a, b)
    }

    /// Artist, then album, then album order.
    func artistAlbumOrder(_ a: Int, _ b: Int) -> Int {
        nonZero(SortKey.compare(entries[a].artist, entries[b].artist)) ?? artistOrder(a, b)
    }

    /// Title, then artist, then album.
    func titleOrder(_ a: Int, _ b: Int) -> Int {
        nonZero(SortKey.compare(entries[a].title, entries[b].title)) ?? artistAlbumOrder(a, b)
    }

    /// File name, then id.
    func fileNameOrder(_ a: Int, _ b: Int) -> Int {
        nonZero(SortKey.compare(entries[a].fileName, entries[b].fileName)) ?? compareNilFirst(tracks[a].id, tracks[b].id)
    }

    /// The comparison for a song sort key (ascending).
    func comparison(for key: SongSortKey) -> (Int, Int) -> Int {
        switch key {
        case .title: titleOrder
        case .artist: artistAlbumOrder
        case .album: artistOrder
        case .fileName: fileNameOrder
        case .duration: { nonZero(compareNilFirst(tracks[$0].duration, tracks[$1].duration)) ?? titleOrder($0, $1) }
        case .dateAdded: { nonZero(compareNilFirst(tracks[$0].dateAdded, tracks[$1].dateAdded)) ?? titleOrder($0, $1) }
        case .size: { nonZero(compareNilFirst(tracks[$0].stamp.size, tracks[$1].stamp.size)) ?? titleOrder($0, $1) }
        }
    }
}

func nonZero(_ value: Int) -> Int? { value == 0 ? nil : value }

/// Three-way comparison where `nil` sorts first.
func compareNilFirst<T: Comparable>(_ a: T?, _ b: T?) -> Int {
    switch (a, b) {
    case (nil, nil): 0
    case (nil, _): -1
    case (_, nil): 1
    case let (a?, b?): a < b ? -1 : (a == b ? 0 : 1)
    }
}
