import Foundation

/// A song in the library: an audio file on disk plus its metadata.
public struct Track: Identifiable, Hashable, Sendable {
    public typealias ID = Int64

    public let id: ID
    /// Absolute file URL.
    public var url: URL
    /// Tags and audio properties. `metadata.lyrics` is always `nil` here; lyrics are loaded on demand.
    public var metadata: TrackMetadata
    public var stamp: FileStamp
    /// When the file was first added to the library.
    public var dateAdded: Date
    /// When the file (or its library entry) last changed.
    public var dateModified: Date
    /// When the file went missing (e.g. its drive was unmounted), or `nil` if it is available.
    public var missingSince: Date?
    /// When the track's folder was excluded from the library ("Exclude from Library"); hidden while set.
    public var excludedAt: Date?

    public init(id: ID, url: URL, metadata: TrackMetadata, stamp: FileStamp, dateAdded: Date, dateModified: Date, missingSince: Date? = nil, excludedAt: Date? = nil) {
        self.id = id
        self.url = url
        self.metadata = metadata
        self.stamp = stamp
        self.dateAdded = dateAdded
        self.dateModified = dateModified
        self.missingSince = missingSince
        self.excludedAt = excludedAt
    }
}

public extension Track {
    /// File name including extension, e.g. "01 Morning Light.mp3".
    var fileName: String { url.lastPathComponent }

    /// File name without extension; used when the title tag is missing.
    var fileNameWithoutExtension: String { url.deletingPathExtension().lastPathComponent }

    /// Title tag, falling back to the file name (without extension).
    var displayTitle: String { metadata.title ?? fileNameWithoutExtension }

    var artist: String? { metadata.artist }
    var album: String? { metadata.album }
    var albumArtist: String? { metadata.albumArtist }
    var duration: TimeInterval { metadata.duration }

    /// Upper-cased file extension, e.g. "MP3", "FLAC".
    var formatName: String { url.pathExtension.uppercased() }

    var isMissing: Bool { missingSince != nil }
    var isExcluded: Bool { excludedAt != nil }

    /// The folder containing the file.
    var folderURL: URL { url.deletingLastPathComponent() }
}
