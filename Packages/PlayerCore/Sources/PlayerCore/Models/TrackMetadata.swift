import Foundation

/// Tags and audio properties read from a single audio file.
///
/// Produced by the metadata reader during library scans; persisted as part of ``Track``.
/// Empty/whitespace-only tag values must be normalized to `nil` by the reader.
public struct TrackMetadata: Sendable, Hashable, Codable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    /// Individual genre names, already split and trimmed (e.g. "Jazz;Latin" → ["Jazz", "Latin"]).
    public var genres: [String]
    public var trackNumber: Int?
    public var trackCount: Int?
    public var discNumber: Int?
    public var discCount: Int?
    public var year: Int?
    public var comment: String?
    /// Lyrics as stored in the file (plain text or LRC). Not kept on ``Track``; stored separately.
    public var lyrics: String?
    /// Duration in seconds.
    public var duration: TimeInterval
    /// Whether the file has embedded artwork (the image itself is loaded lazily).
    public var hasArtwork: Bool
    /// Average bit rate in bits per second, if known.
    public var bitRate: Int?
    public var sampleRate: Double?
    public var channelCount: Int?

    public init(
        title: String? = nil, artist: String? = nil, album: String? = nil, albumArtist: String? = nil,
        genres: [String] = [], trackNumber: Int? = nil, trackCount: Int? = nil,
        discNumber: Int? = nil, discCount: Int? = nil, year: Int? = nil, comment: String? = nil,
        lyrics: String? = nil, duration: TimeInterval = 0, hasArtwork: Bool = false,
        bitRate: Int? = nil, sampleRate: Double? = nil, channelCount: Int? = nil
    ) {
        self.title = title; self.artist = artist; self.album = album; self.albumArtist = albumArtist
        self.genres = genres; self.trackNumber = trackNumber; self.trackCount = trackCount
        self.discNumber = discNumber; self.discCount = discCount; self.year = year; self.comment = comment
        self.lyrics = lyrics; self.duration = duration; self.hasArtwork = hasArtwork
        self.bitRate = bitRate; self.sampleRate = sampleRate; self.channelCount = channelCount
    }
}

/// Cheap change-detection fingerprint of a file on disk.
public struct FileStamp: Sendable, Hashable, Codable {
    public var size: Int64
    public var modifiedAt: Date

    public init(size: Int64, modifiedAt: Date) {
        self.size = size
        self.modifiedAt = modifiedAt
    }
}

/// An audio file found by the scanner, with its metadata.
public struct ScannedFile: Sendable, Hashable {
    public var url: URL
    public var stamp: FileStamp
    public var metadata: TrackMetadata
    /// File-system identity (`URLResourceValues.fileIdentifier`), used to recognize moved/renamed files.
    public var fileID: UInt64?
    /// The tags couldn't be read: a new file listed anyway, under its file name (Android, deep pass SO-5).
    public var isUnreadable: Bool

    public init(url: URL, stamp: FileStamp, metadata: TrackMetadata, fileID: UInt64? = nil, isUnreadable: Bool = false) {
        self.url = url
        self.stamp = stamp
        self.metadata = metadata
        self.fileID = fileID
        self.isUnreadable = isUnreadable
    }
}
