import Foundation

/// A set of tag changes to write to an audio file with ``TagWriter``.
///
/// Every field is optional: `nil` leaves the field unchanged. For text and number fields, `.some(nil)`,
/// an empty (or whitespace-only) string, or a number ≤ 0 removes the field. Text is trimmed before writing.
///
/// ```swift
/// var edit = TagEdit()
/// edit.title = "Été Indien"
/// edit.comment = .some(nil)        // remove the comment
/// edit.genres = ["Pop", "French"]  // replaces all genres
/// try await TagWriter().write(edit, to: url)
/// ```
public struct TagEdit: Sendable, Equatable {
    public var title: String??
    public var artist: String??
    public var album: String??
    public var albumArtist: String??
    /// Replaces all genres. `nil` = unchanged; `[]` = remove the genre field.
    /// Names are trimmed, de-duplicated (case-insensitively) and split on `,`, `;` like the reader does.
    public var genres: [String]?
    /// Track number; the existing track count (e.g. the `12` in `3/12`) is kept. Removing it removes the count too.
    public var trackNumber: Int??
    /// Disc number; the existing disc count is kept. Removing it removes the count too.
    public var discNumber: Int??
    /// Release year (1–9999), written as a four-digit year. Removing it removes every date field the reader
    /// takes a year from.
    public var year: Int??
    public var comment: String??
    /// Plain or LRC lyrics (multi-line text is kept as is, apart from trimming the ends).
    public var lyrics: String??
    public var artwork: ArtworkChange

    public init(
        title: String?? = nil, artist: String?? = nil, album: String?? = nil, albumArtist: String?? = nil,
        genres: [String]? = nil, trackNumber: Int?? = nil, discNumber: Int?? = nil, year: Int?? = nil,
        comment: String?? = nil, lyrics: String?? = nil, artwork: ArtworkChange = .unchanged
    ) {
        self.title = title; self.artist = artist; self.album = album; self.albumArtist = albumArtist
        self.genres = genres; self.trackNumber = trackNumber; self.discNumber = discNumber; self.year = year
        self.comment = comment; self.lyrics = lyrics; self.artwork = artwork
    }

    /// `true` when the edit changes nothing (writing it is a no-op).
    public var isEmpty: Bool {
        title == nil && artist == nil && album == nil && albumArtist == nil && genres == nil
            && trackNumber == nil && discNumber == nil && year == nil && comment == nil && lyrics == nil && artwork == .unchanged
    }
}

/// How to change the embedded artwork.
public enum ArtworkChange: Sendable, Equatable {
    case unchanged
    /// Removes every embedded picture.
    case remove
    /// Embeds these JPEG or PNG bytes (as given; resize beforehand if needed) as the front cover.
    /// Other picture types (back cover, artist, …) are kept in ID3 and FLAC files.
    case replace(Data)
}

// MARK: - Normalized form used by the format writers

/// A single field change after normalization.
enum FieldChange<Value: Sendable & Equatable>: Sendable, Equatable {
    case keep
    case remove
    case set(Value)

    var isKeep: Bool { self == .keep }
}

/// Artwork change with a validated image.
enum ArtworkEdit: Sendable, Equatable {
    case keep
    case remove
    case replace(ArtworkImage)
}

/// ``TagEdit`` with trimmed text, split genres, validated numbers and a decoded image.
struct NormalizedEdit: Sendable, Equatable {
    var title: FieldChange<String> = .keep
    var artist: FieldChange<String> = .keep
    var album: FieldChange<String> = .keep
    var albumArtist: FieldChange<String> = .keep
    var genres: FieldChange<[String]> = .keep
    var trackNumber: FieldChange<Int> = .keep
    var discNumber: FieldChange<Int> = .keep
    var year: FieldChange<Int> = .keep
    var comment: FieldChange<String> = .keep
    var lyrics: FieldChange<String> = .keep
    var artwork: ArtworkEdit = .keep

    /// Largest track/disc number every supported format can store (MP4 uses 16 bits).
    static let maxNumber = 65_535
    /// Largest year: the reader takes the first run of exactly four digits.
    static let maxYear = 9999

    init() {}

    init(_ edit: TagEdit) throws(TagWriterError) {
        title = Self.text(edit.title)
        artist = Self.text(edit.artist)
        album = Self.text(edit.album)
        albumArtist = Self.text(edit.albumArtist)
        comment = Self.text(edit.comment)
        lyrics = Self.text(edit.lyrics)
        if let genres = edit.genres {
            let names = TagParsing.genres(genres.map(Self.stripNUL))
            self.genres = names.isEmpty ? .remove : .set(names)
        }
        trackNumber = try Self.number(edit.trackNumber)
        discNumber = try Self.number(edit.discNumber)
        year = try Self.year(edit.year)
        switch edit.artwork {
        case .unchanged: artwork = .keep
        case .remove: artwork = .remove
        case let .replace(data):
            guard let image = ArtworkImage(data) else {
                throw .failed("The artwork must be a JPEG or PNG image.")
            }
            artwork = .replace(image)
        }
    }

    var isEmpty: Bool { self == NormalizedEdit() }

    private static func stripNUL(_ text: String) -> String {
        text.replacingOccurrences(of: "\0", with: "")
    }

    private static func text(_ value: String??) -> FieldChange<String> {
        guard let value else { return .keep }
        guard let text = TagParsing.text(value.map(stripNUL)) else { return .remove }
        return .set(text)
    }

    private static func year(_ value: Int??) throws(TagWriterError) -> FieldChange<Int> {
        guard let value else { return .keep }
        guard let year = value, year > 0 else { return .remove }
        guard year <= maxYear else { throw .failed("The year must be \(maxYear) or earlier.") }
        return .set(year)
    }

    /// A year as stored in every format: four digits.
    static func yearText(_ year: Int) -> String {
        let digits = String(year)
        return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }

    private static func number(_ value: Int??) throws(TagWriterError) -> FieldChange<Int> {
        guard let value else { return .keep }
        guard let number = value, number > 0 else { return .remove }
        guard number <= maxNumber else { throw .failed("Track and disc numbers must be \(maxNumber) or less.") }
        return .set(number)
    }
}
