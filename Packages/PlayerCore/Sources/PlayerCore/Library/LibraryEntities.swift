import Foundation

/// An album: tracks sharing an album name and album artist (Android: `UNIQUE(artistId, name)`).
public struct Album: Identifiable, Hashable, Sendable {
    /// Album identity. Matches the app's `Route.album(artist:name:)`.
    public struct ID: Hashable, Sendable, Codable {
        /// The album artist: the `albumArtist` tag if present, otherwise the track artist.
        public var artist: String?
        public var name: String

        public init(artist: String?, name: String) {
            self.artist = artist
            self.name = name
        }

        /// The album a track belongs to, or `nil` when it has no album tag.
        public init?(_ metadata: TrackMetadata) {
            guard let name = metadata.album, !name.isEmpty else { return nil }
            self.init(artist: metadata.albumArtist ?? metadata.artist, name: name)
        }
    }

    public let id: ID
    public var name: String { id.name }
    public var artist: String? { id.artist }
    /// Ordered by disc, then track number (missing numbers first, as on Android), then file name.
    public let trackIDs: [Track.ID]
    public var trackCount: Int { trackIDs.count }
    /// Total duration in seconds.
    public let duration: TimeInterval
    /// The first track (in album order) with embedded artwork; use it for the album cover.
    public let artworkTrackID: Track.ID?
    /// The first year found in album order.
    public let year: Int?
    /// Whether the tracks have more than one distinct track artist (show an Artist column).
    public let hasMultipleArtists: Bool
    /// Distinct disc numbers, ascending (empty when untagged).
    public let discNumbers: [Int]

    let nameKey: SortKey
    let artistKey: SortKey
    let search: [SearchKey]
}

/// A track artist and/or album artist. Artists that only appear as album artists have no tracks.
public struct Artist: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    /// Tracks whose track artist is this artist, ordered by album, disc and track.
    public let trackIDs: [Track.ID]
    /// Albums whose album artist is this artist, ordered by name.
    public let albumIDs: [Album.ID]
    public var trackCount: Int { trackIDs.count }
    public var albumCount: Int { albumIDs.count }

    let nameKey: SortKey
    let search: SearchKey
}

/// A genre. Tracks with several genres appear in each.
public struct Genre: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    /// Ordered by artist, album, disc and track.
    public let trackIDs: [Track.ID]
    public var trackCount: Int { trackIDs.count }
    /// Total duration in seconds.
    public let duration: TimeInterval

    let nameKey: SortKey
    let search: SearchKey
}

/// A folder in the library tree: one root per library folder, one node per path segment below it.
public struct FolderNode: Identifiable, Hashable, Sendable {
    /// The folder's ``URL/libraryPath``.
    public var id: String { path }
    public let path: String
    public let url: URL
    public let name: String
    /// `nil` for a library root.
    public let parentPath: String?
    public var isRoot: Bool { parentPath == nil }
    /// Sub-folders, ordered by name.
    public let childFolderPaths: [String]
    /// Tracks directly inside this folder, ordered by file name.
    public let trackIDs: [Track.ID]
    /// Tracks in this folder and all sub-folders.
    public let recursiveTrackCount: Int
    public let recursiveDuration: TimeInterval
    public let recursiveSize: Int64
    /// The most recent date a track under this folder was added (Android "date of addition" for folders).
    public let latestDateAdded: Date?

    let nameKey: SortKey
    let search: SearchKey
}

/// Song orderings (Android "Sorting" options plus Album). Use with ``SortOrder`` for the direction.
public enum SongSortKey: String, CaseIterable, Codable, Sendable {
    /// Title (falling back to the file name), then artist, then album.
    case title
    /// Track artist, then album, disc, track.
    case artist
    /// Album, then disc, track.
    case album
    case duration
    case dateAdded
    case size
    case fileName
}

/// Album orderings. Default: name, ascending.
public enum AlbumSortKey: String, CaseIterable, Codable, Sendable {
    case name, artist, trackCount
}

/// Artist and genre orderings. Default: name, ascending.
public enum GroupSortKey: String, CaseIterable, Codable, Sendable {
    case name, trackCount
}

/// Default orderings per view (UI spec B4).
public enum LibraryDefaults {
    public static let songSort: (key: SongSortKey, order: SortOrder) = (.title, .forward)
    public static let albumSort: (key: AlbumSortKey, order: SortOrder) = (.name, .forward)
    public static let artistSort: (key: GroupSortKey, order: SortOrder) = (.name, .forward)
    public static let genreSort: (key: GroupSortKey, order: SortOrder) = (.name, .forward)
    /// Artist detail songs: album, then track.
    public static let artistSongSort: (key: SongSortKey, order: SortOrder) = (.album, .forward)
    /// Genre detail songs: artist.
    public static let genreSongSort: (key: SongSortKey, order: SortOrder) = (.artist, .forward)
}
