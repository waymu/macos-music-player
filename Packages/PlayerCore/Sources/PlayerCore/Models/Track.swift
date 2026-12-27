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
    /// Why the file can't be played, as saved in the library: its tags couldn't be read when it was added, or it
    /// failed to load (Android, deep pass SO-5, SO-15). The player's ``PlayerController/fileErrors`` is the live state.
    public var fileError: TrackFileError?

    public init(
        id: ID, url: URL, metadata: TrackMetadata, stamp: FileStamp, dateAdded: Date, dateModified: Date,
        missingSince: Date? = nil, excludedAt: Date? = nil, fileError: TrackFileError? = nil
    ) {
        self.id = id
        self.url = url
        self.metadata = metadata
        self.stamp = stamp
        self.dateAdded = dateAdded
        self.dateModified = dateModified
        self.missingSince = missingSince
        self.excludedAt = excludedAt
        self.fileError = fileError
    }
}

/// Why a song's file can't be played, shown on its row (Android, deep pass SO-5, SO-15).
public enum TrackFileError: String, Sendable, Hashable {
    /// The library couldn't read the file's tags when it was added: listed under its file name, with no duration.
    /// Scans read it again until they can.
    case unreadable
    /// The file exists but failed to load or decode. Kept across launches and rescans; a successful load, or a
    /// change to the file, clears it.
    case unsupportedFormat
    /// It failed to play for another reason (the file vanished, no output device). This session only.
    case playbackFailed
}

public extension Track {
    /// File name including extension, e.g. "01 Morning Light.mp3".
    var fileName: String { url.lastPathComponent }

    /// File name without extension; used when the title tag is missing.
    var fileNameWithoutExtension: String { url.deletingPathExtension().lastPathComponent }

    /// Title tag, falling back to the file name (without extension).
    var displayTitle: String { metadata.title ?? fileNameWithoutExtension }

    /// The artist tag, falling back to the album artist: a song tagged only with an album artist is shown, sorted,
    /// searched and grouped under that name everywhere (Android, deep pass SO-10, SO-16). Tag editing reads
    /// `metadata.artist`.
    var artist: String? { metadata.artist ?? metadata.albumArtist }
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
