import Foundation

/// A FLAC `VORBIS_COMMENT` block body. Untouched comments keep their exact bytes (and key spelling).
struct VorbisComment: Sendable, Equatable {
    struct Entry: Sendable, Equatable {
        /// `KEY=value` as stored (UTF-8).
        var raw: Data

        init(raw: Data) {
            self.raw = raw
        }

        init(key: String, value: String) {
            raw = Data("\(key)=\(value)".utf8)
        }

        /// The upper-cased field name (Vorbis field names are case-insensitive ASCII).
        var key: String {
            let name = raw.prefix { $0 != UInt8(ascii: "=") }
            return name.latin1String.uppercased()
        }

        var value: String {
            guard let separator = raw.firstIndex(of: UInt8(ascii: "=")) else { return "" }
            return String(decoding: raw[(separator + 1)...], as: UTF8.self)
        }
    }

    var vendor: Data
    var entries: [Entry]
    /// Bytes after the last comment (normally none), preserved.
    var trailing = Data()

    init(vendor: Data = Data("SimpleMusicPlayer".utf8), entries: [Entry] = []) {
        self.vendor = vendor
        self.entries = entries
    }

    init(parsing data: Data) throws {
        var reader = ByteReader(data)
        vendor = try reader.bytes(Int(try reader.uint32LE()))
        let count = Int(try reader.uint32LE())
        guard count <= reader.remaining / 4 else { throw TagFormatError.corrupt("Invalid Vorbis comment count.") }
        entries = try (0..<count).map { _ in Entry(raw: try reader.bytes(Int(try reader.uint32LE()))) }
        trailing = reader.rest()
    }

    func serialized() -> Data {
        var data = ByteEncoding.uint32LE(UInt32(vendor.count))
        data.append(vendor)
        data.append(ByteEncoding.uint32LE(UInt32(entries.count)))
        for entry in entries {
            data.append(ByteEncoding.uint32LE(UInt32(entry.raw.count)))
            data.append(entry.raw)
        }
        data.append(trailing)
        return data
    }

    func firstValue(_ key: String) -> String? {
        entries.first { $0.key == key }?.value
    }

    /// Removes matching entries and inserts `newEntries` where the first removed one was (else at the end).
    mutating func replace(where matches: (Entry) -> Bool, with newEntries: [Entry]) {
        let insertionIndex = entries.firstIndex(where: matches) ?? entries.count
        var result = Array(entries[..<insertionIndex].filter { !matches($0) })
        result += newEntries
        result += entries[insertionIndex...].filter { !matches($0) }
        entries = result
    }

    mutating func replace(keys: Set<String>, with newEntries: [Entry]) {
        replace(where: { keys.contains($0.key) }, with: newEntries)
    }
}

/// Applies a ``NormalizedEdit`` to Vorbis comments (FLAC), replacing every key our reader maps to a field:
/// `TITLE`, `ARTIST`, `ALBUM`, `ALBUMARTIST` (+ `ALBUM ARTIST`, `ALBUM_ARTIST`), `GENRE` (one entry per genre),
/// `TRACKNUMBER`/`DISCNUMBER` (keeping an existing `/total` or `TRACKTOTAL`/`DISCTOTAL`; removal also removes
/// the totals), `DATE` (+ `YEAR`), `COMMENT` (+ `DESCRIPTION`), `LYRICS` (+ `UNSYNCEDLYRICS`, `UNSYNCED LYRICS`).
extension VorbisComment {
    mutating func apply(_ edit: NormalizedEdit) {
        replaceText(edit.title, keys: ["TITLE"], as: "TITLE")
        replaceText(edit.artist, keys: ["ARTIST"], as: "ARTIST")
        replaceText(edit.album, keys: ["ALBUM"], as: "ALBUM")
        replaceText(edit.albumArtist, keys: ["ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST"], as: "ALBUMARTIST")
        switch edit.genres {
        case .keep: break
        case .remove: replace(keys: ["GENRE"], with: [])
        case let .set(genres): replace(keys: ["GENRE"], with: genres.map { Entry(key: "GENRE", value: $0) })
        }
        replaceNumber(edit.trackNumber, key: "TRACKNUMBER", totals: ["TRACKTOTAL", "TOTALTRACKS"])
        replaceNumber(edit.discNumber, key: "DISCNUMBER", totals: ["DISCTOTAL", "TOTALDISCS"])
        replaceText(edit.year.map(NormalizedEdit.yearText), keys: ["DATE", "YEAR"], as: "DATE")
        replaceText(edit.comment, keys: ["COMMENT", "DESCRIPTION"], as: "COMMENT")
        replaceText(edit.lyrics, keys: ["LYRICS", "UNSYNCEDLYRICS", "UNSYNCED LYRICS"], as: "LYRICS")
        switch edit.artwork {
        case .keep: break
        case .remove: replace(keys: [Self.pictureKey], with: [])
        case .replace: replace(where: { $0.key == Self.pictureKey && Self.pictureType(of: $0) == 3 }, with: [])
        }
    }

    static let pictureKey = "METADATA_BLOCK_PICTURE"

    /// The picture type of a base64 `METADATA_BLOCK_PICTURE` comment.
    static func pictureType(of entry: Entry) -> UInt32? {
        guard let data = Data(base64Encoded: entry.value, options: .ignoreUnknownCharacters), data.count >= 4 else { return nil }
        return ByteEncoding.uint32Value(data.prefix(4))
    }

    private mutating func replaceText(_ change: FieldChange<String>, keys: Set<String>, as key: String) {
        switch change {
        case .keep: break
        case .remove: replace(keys: keys, with: [])
        case let .set(value): replace(keys: keys, with: [Entry(key: key, value: value)])
        }
    }

    private mutating func replaceNumber(_ change: FieldChange<Int>, key: String, totals: Set<String>) {
        switch change {
        case .keep:
            break
        case .remove:
            replace(keys: totals.union([key]), with: [])
        case let .set(number):
            let total = TagParsing.numberPair(firstValue(key)).total
            replace(keys: [key], with: [Entry(key: key, value: total.map { "\(number)/\($0)" } ?? "\(number)")])
        }
    }
}

/// FLAC `PICTURE` block bodies.
enum FLACPicture {
    /// The picture type (3 = front cover) of a `PICTURE` block body.
    static func type(of body: Data) -> UInt32? {
        body.count >= 4 ? ByteEncoding.uint32Value(body.prefix(4)) : nil
    }

    /// A front-cover `PICTURE` block body with an empty description.
    static func frontCover(_ image: ArtworkImage) -> Data {
        let mime = Data(image.kind.mimeType.utf8)
        var body = ByteEncoding.uint32BE(3)
        body.append(ByteEncoding.uint32BE(UInt32(mime.count)))
        body.append(mime)
        body.append(ByteEncoding.uint32BE(0)) // description length
        body.append(ByteEncoding.uint32BE(UInt32(image.width)))
        body.append(ByteEncoding.uint32BE(UInt32(image.height)))
        body.append(ByteEncoding.uint32BE(UInt32(image.bitsPerPixel)))
        body.append(ByteEncoding.uint32BE(0)) // indexed colors
        body.append(ByteEncoding.uint32BE(UInt32(image.data.count)))
        body.append(image.data)
        return body
    }
}
