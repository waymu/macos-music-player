import Foundation

/// Re-reads a rewritten file and checks it against the original metadata plus the requested edit.
enum TagWriteVerifier {
    /// Allowed duration difference between the original and the rewritten file.
    static let durationTolerance: TimeInterval = 0.05

    static func verify(_ url: URL, original: TrackMetadata, edit: NormalizedEdit, reader: MetadataReader) async throws {
        let written: TrackMetadata
        do {
            written = try await reader.read(url)
        } catch {
            throw TagWriterError.failed("The rewritten file couldn’t be read back, so the original was left untouched.")
        }
        var problems = mismatches(expected: expectedMetadata(original: original, edit: edit), actual: written, original: original)
        if case let .replace(image) = edit.artwork, try await reader.artworkData(url) != image.data {
            problems.append("artwork")
        }
        guard problems.isEmpty else {
            tagWriterLog.error("Tag verification failed for fields: \(problems.joined(separator: ", "), privacy: .public)")
            throw TagWriterError.failed(
                "The tags couldn’t be saved correctly (\(problems.joined(separator: ", "))), so the original was left untouched."
            )
        }
    }

    /// What ``MetadataReader`` should return for the rewritten file.
    static func expectedMetadata(original: TrackMetadata, edit: NormalizedEdit) -> TrackMetadata {
        var expected = original
        apply(edit.title, to: &expected.title)
        apply(edit.artist, to: &expected.artist)
        apply(edit.album, to: &expected.album)
        apply(edit.albumArtist, to: &expected.albumArtist)
        apply(edit.comment, to: &expected.comment)
        apply(edit.lyrics, to: &expected.lyrics)
        switch edit.genres {
        case .keep: break
        case .remove: expected.genres = []
        case let .set(genres): expected.genres = genres
        }
        applyNumber(edit.trackNumber, number: &expected.trackNumber, total: &expected.trackCount)
        applyNumber(edit.discNumber, number: &expected.discNumber, total: &expected.discCount)
        switch edit.year {
        case .keep: break
        case .remove: expected.year = nil
        case let .set(year): expected.year = year
        }
        switch edit.artwork {
        case .keep: break
        case .remove: expected.hasArtwork = false
        case .replace: expected.hasArtwork = true
        }
        return expected
    }

    /// Names of the fields that differ. Bit rate isn't compared (FLAC's is derived from the file size).
    static func mismatches(expected: TrackMetadata, actual: TrackMetadata, original: TrackMetadata) -> [String] {
        var problems: [String] = []
        func check<T: Equatable>(_ name: String, _ keyPath: KeyPath<TrackMetadata, T>) {
            if expected[keyPath: keyPath] != actual[keyPath: keyPath] { problems.append(name) }
        }
        check("title", \.title)
        check("artist", \.artist)
        check("album", \.album)
        check("album artist", \.albumArtist)
        check("genre", \.genres)
        check("track", \.trackNumber)
        check("disc", \.discNumber)
        check("year", \.year)
        check("comment", \.comment)
        check("lyrics", \.lyrics)
        check("artwork", \.hasArtwork)
        check("sample rate", \.sampleRate)
        check("channels", \.channelCount)
        // A total stored separately (Vorbis `TRACKTOTAL` without `TRACKNUMBER`) only becomes visible once a number is set.
        if expected.trackCount != actual.trackCount, !(expected.trackCount == nil && original.trackNumber == nil) {
            problems.append("track count")
        }
        if expected.discCount != actual.discCount, !(expected.discCount == nil && original.discNumber == nil) {
            problems.append("disc count")
        }
        if abs(expected.duration - actual.duration) > durationTolerance { problems.append("duration") }
        return problems
    }

    private static func apply(_ change: FieldChange<String>, to value: inout String?) {
        switch change {
        case .keep: break
        case .remove: value = nil
        case let .set(text): value = text
        }
    }

    private static func applyNumber(_ change: FieldChange<Int>, number: inout Int?, total: inout Int?) {
        switch change {
        case .keep: break
        case .remove: number = nil; total = nil
        case let .set(value): number = value
        }
    }
}
