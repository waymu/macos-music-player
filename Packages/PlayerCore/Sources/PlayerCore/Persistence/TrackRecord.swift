import Foundation
import GRDB

/// Row of the `track` table.
struct TrackRecord: Codable, FetchableRecord, MutablePersistableRecord, Sendable {
    static let databaseTableName = "track"

    var id: Int64?
    var path: String
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var genres: String
    var trackNumber: Int?
    var trackCount: Int?
    var discNumber: Int?
    var discCount: Int?
    var year: Int?
    var comment: String?
    var lyrics: String?
    var duration: Double
    var hasArtwork: Bool
    var bitRate: Int?
    var sampleRate: Double?
    var channelCount: Int?
    var fileSize: Int64
    var fileModifiedAt: Date
    var dateAdded: Date
    var dateModified: Date
    var missingSince: Date?
    var fileID: Int64?
    var excludedAt: Date?
    /// A ``TrackFileError`` raw value (v6): `unreadable` or `unsupportedFormat`; NULL when the file is fine.
    var fileError: String?

    enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id, path, title, artist, album, albumArtist, genres
        case trackNumber, trackCount, discNumber, discCount, year, comment, lyrics
        case duration, hasArtwork, bitRate, sampleRate, channelCount
        case fileSize, fileModifiedAt, dateAdded, dateModified, missingSince, fileID, excludedAt, fileError
    }

    /// Every column except `lyrics`, which can be large and is loaded on demand.
    static var listSelection: [any SQLSelectable] {
        CodingKeys.allCases.filter { $0 != .lyrics }.map { $0 as any SQLSelectable }
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    /// Separator used to store multiple genres in one column (ASCII unit separator).
    static let genreSeparator: Character = "\u{1F}"
}

extension TrackRecord {
    init(file: ScannedFile, dateAdded: Date) {
        self.init(id: nil, path: file.url.libraryPath, file: file, dateAdded: dateAdded)
    }

    init(id: Int64?, path: String, file: ScannedFile, dateAdded: Date) {
        let m = file.metadata
        self.id = id
        self.path = path
        title = m.title
        artist = m.artist
        album = m.album
        albumArtist = m.albumArtist
        genres = m.genres.joined(separator: String(Self.genreSeparator))
        trackNumber = m.trackNumber
        trackCount = m.trackCount
        discNumber = m.discNumber
        discCount = m.discCount
        year = m.year
        comment = m.comment
        lyrics = m.lyrics
        duration = m.duration
        hasArtwork = m.hasArtwork
        bitRate = m.bitRate
        sampleRate = m.sampleRate
        channelCount = m.channelCount
        fileSize = file.stamp.size
        fileModifiedAt = file.stamp.modifiedAt
        self.dateAdded = dateAdded
        dateModified = file.stamp.modifiedAt
        missingSince = nil
        fileID = file.fileID.map { Int64(bitPattern: $0) }
        excludedAt = nil
        fileError = file.isUnreadable ? TrackFileError.unreadable.rawValue : nil
    }

    /// Applies a rescan of the same file, following the library's merge rules: text tags are only
    /// overwritten by non-empty values (clearing a tag elsewhere keeps the library value), while
    /// track/disc numbers, genres and audio properties always follow the file. A file read again was changed (or was
    /// unreadable), so its error mark goes (SO-15); an unreadable read keeps the library's tags.
    mutating func merge(_ file: ScannedFile) {
        let m = file.metadata
        path = file.url.libraryPath
        fileError = file.isUnreadable ? TrackFileError.unreadable.rawValue : nil
        if file.isUnreadable { // e.g. a missing song's file came back damaged: keep what the library knew
            fileSize = file.stamp.size
            fileModifiedAt = file.stamp.modifiedAt
            dateModified = max(dateModified, file.stamp.modifiedAt)
            missingSince = nil
            if let id = file.fileID { fileID = Int64(bitPattern: id) }
            return
        }
        if let v = m.title { title = v }
        if let v = m.artist { artist = v }
        if let v = m.album { album = v }
        if let v = m.albumArtist { albumArtist = v }
        if let v = m.comment { comment = v }
        if let v = m.lyrics { lyrics = v }
        if let v = m.year { year = v }
        genres = m.genres.joined(separator: String(Self.genreSeparator))
        trackNumber = m.trackNumber
        trackCount = m.trackCount
        discNumber = m.discNumber
        discCount = m.discCount
        if m.duration > 0 { duration = m.duration }
        hasArtwork = m.hasArtwork
        bitRate = m.bitRate
        sampleRate = m.sampleRate
        channelCount = m.channelCount
        fileSize = file.stamp.size
        fileModifiedAt = file.stamp.modifiedAt
        dateModified = max(dateModified, file.stamp.modifiedAt)
        missingSince = nil
        if let id = file.fileID { fileID = Int64(bitPattern: id) }
    }

    var stamp: FileStamp { FileStamp(size: fileSize, modifiedAt: fileModifiedAt) }

    func makeTrack() -> Track {
        Track(
            id: id ?? 0,
            url: URL(fileURLWithPath: path),
            metadata: TrackMetadata(
                title: title, artist: artist, album: album, albumArtist: albumArtist,
                genres: genres.isEmpty ? [] : genres.split(separator: Self.genreSeparator).map(String.init),
                trackNumber: trackNumber, trackCount: trackCount,
                discNumber: discNumber, discCount: discCount,
                year: year, comment: comment, lyrics: nil,
                duration: duration, hasArtwork: hasArtwork,
                bitRate: bitRate, sampleRate: sampleRate, channelCount: channelCount
            ),
            stamp: stamp,
            dateAdded: dateAdded,
            dateModified: dateModified,
            missingSince: missingSince,
            excludedAt: excludedAt,
            fileError: fileError.flatMap(TrackFileError.init(rawValue:))
        )
    }
}
