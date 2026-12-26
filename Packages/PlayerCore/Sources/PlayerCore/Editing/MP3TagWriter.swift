import Foundation

/// Builds the new layout of a file for a tag edit. Implementations only read from `source`.
protocol TagFormatWriter: Sendable {
    func plan(for edit: NormalizedEdit, source: SourceFile) throws -> [FileSegment]
}

/// MP3: rewrites the leading ID3v2 tag and copies the audio frames verbatim.
///
/// The existing tag's major version is kept (2.3 or 2.4; files without a tag get 2.4), so untouched frames
/// stay byte-identical. A trailing ID3v1 tag, if present, is updated to match (Latin-1, truncated to its
/// fixed field sizes) so other apps don't show stale values; anything else after the audio (APE, Lyrics3)
/// is copied unchanged.
struct MP3TagWriter: TagFormatWriter {
    func plan(for edit: NormalizedEdit, source: SourceFile) throws -> [FileSegment] {
        let existing = try ID3v2Tag.read(from: source)
        var tag = existing ?? ID3v2Tag()
        tag.apply(edit)
        let audioStart = Int64(existing?.originalSize ?? 0)
        try Self.rejectOtherContainers(source, at: audioStart)
        let id3v1Offset = try ID3v1Tag.offset(in: source, audioStart: audioStart)
        let audioEnd = id3v1Offset ?? source.size
        var segments: [FileSegment] = [.bytes(try tag.serialized())]
        if audioEnd > audioStart { segments.append(.copy(audioStart..<audioEnd)) }
        if let id3v1Offset {
            segments.append(.bytes(ID3v1Tag.updating(try source.read(id3v1Offset..<source.size), with: edit)))
        }
        return segments
    }

    /// A file named `.mp3` that is really FLAC/WAV/AIFF/Ogg/MP4 must not get an ID3 tag prepended.
    private static func rejectOtherContainers(_ source: SourceFile, at offset: Int64) throws {
        let head = try source.readPrefix(at: offset, count: 12)
        let signatures = ["fLaC", "RIFF", "FORM", "OggS"].map { Array($0.utf8) }
        if signatures.contains(where: { head.hasBytes($0) }) || head.hasBytes(Array("ftyp".utf8), at: 4) {
            throw TagFormatError.unsupported("not an MPEG audio stream")
        }
    }
}

/// The fixed 128-byte ID3v1(.1) tag at the end of an MP3 file.
enum ID3v1Tag {
    static let size: Int64 = 128

    /// The offset of a trailing ID3v1 tag that starts at or after `audioStart`, if any.
    static func offset(in source: SourceFile, audioStart: Int64) throws -> Int64? {
        let start = source.size - size
        guard start >= audioStart else { return nil }
        return try source.read(start..<source.size).hasBytes(Array("TAG".utf8)) ? start : nil
    }

    /// The tag with the edited fields that ID3v1 has (title, artist, album, comment, track, genre) updated.
    static func updating(_ tag: Data, with edit: NormalizedEdit) -> Data {
        var bytes = [UInt8](tag)
        guard bytes.count == Int(size) else { return tag }
        func write(_ change: FieldChange<String>, at offset: Int, length: Int) {
            let value: [UInt8] = switch change {
            case .keep: Array(bytes[offset..<offset + length])
            case .remove: []
            case let .set(text): text.unicodeScalars.map { $0.value < 0x100 ? UInt8($0.value) : UInt8(ascii: "?") }
            }
            let field = Array(value.prefix(length))
            bytes.replaceSubrange(offset..<offset + length, with: field + Array(repeating: 0, count: length - field.count))
        }
        write(edit.title, at: 3, length: 30)
        write(edit.artist, at: 33, length: 30)
        write(edit.album, at: 63, length: 30)
        // ID3v1.1 stores the track in the last byte of the comment, after a zero byte.
        let hasTrack = bytes[125] == 0 && bytes[126] != 0
        let willHaveTrack = if case .set = edit.trackNumber { true } else { hasTrack && edit.trackNumber == .keep }
        write(edit.comment, at: 97, length: willHaveTrack ? 28 : 30)
        switch edit.trackNumber {
        case .keep: break
        case .remove: if hasTrack { bytes[126] = 0 }
        case let .set(number): bytes[125] = 0; bytes[126] = number <= 255 ? UInt8(number) : 0
        }
        switch edit.genres {
        case .keep: break
        case .remove: bytes[127] = 255
        case let .set(genres): bytes[127] = genres.lazy.compactMap(genreIndex).first ?? 255
        }
        return Data(bytes)
    }

    private static func genreIndex(_ name: String) -> UInt8? {
        (0..<256).first { ID3v1Genres.name(for: $0)?.caseInsensitiveCompare(name) == .orderedSame }.map { UInt8($0) }
    }
}
