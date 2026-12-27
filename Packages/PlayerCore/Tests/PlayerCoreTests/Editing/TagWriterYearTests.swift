import Foundation
import Testing
@testable import PlayerCore

@Suite("TagWriter – year", .enabled(if: Fixtures.isAvailable))
struct TagWriterYearTests {
    let writer = TagWriter()
    let reader = MetadataReader()

    static let fixtures: [URL] = [
        Fixtures.mp3WithSyncedLyrics, // ID3v2.3
        Fixtures.untaggedMp3,         // gets a new ID3v2.4 tag
        Fixtures.m4aWithPlainLyrics,
        Fixtures.flacMultiGenre,
    ]

    @Test(arguments: fixtures)
    func setsChangesAndRemovesTheYear(fixture: URL) async throws {
        let copy = try EditableCopy(fixture)
        defer { copy.remove() }
        let original = try await reader.read(copy.url)

        try await writer.write(TagEdit(year: 1987), to: copy.url)
        var m = try await reader.read(copy.url)
        #expect(m.year == 1987)
        #expect(m.title == original.title && m.artist == original.artist && m.trackNumber == original.trackNumber)

        try await writer.write(TagEdit(year: 2024), to: copy.url)
        m = try await reader.read(copy.url)
        #expect(m.year == 2024)

        try await writer.write(TagEdit(year: .some(nil)), to: copy.url)
        m = try await reader.read(copy.url)
        #expect(m.year == nil)
        #expect(abs(m.duration - original.duration) < 0.05)
    }

    @Test func id3v23UsesTYERAndV24UsesTDRC() async throws {
        // The fixture has an ID3v2.3 tag (kept as v2.3); without any tag, a new v2.4 tag is written.
        let v23 = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { v23.remove() }
        let original = try v23.bytes()
        let tagless = try EditableCopy(contents: try AudioPayload.mp3(original), name: "tagless.mp3")
        defer { tagless.remove() }
        for (copy, version, expected, other) in [(v23, UInt8(3), "TYER", "TDRC"), (tagless, UInt8(4), "TDRC", "TYER")] {
            try await writer.write(TagEdit(year: 2001), to: copy.url)
            let tag = try ID3v2Tag(parsing: try copy.bytes())
            #expect(tag.version == version)
            let frames = tag.frames.filter { $0.id == expected }
            #expect(frames.count == 1)
            #expect(frames.first?.textValue(version: tag.version) == "2001")
            #expect(!tag.frames.contains { $0.id == other })
            #expect(try await reader.read(copy.url).year == 2001)
        }
    }

    @Test func smallYearsArePaddedToFourDigits() async throws {
        let copy = try EditableCopy(Fixtures.m4aWithPlainLyrics)
        defer { copy.remove() }
        try await writer.write(TagEdit(year: 999), to: copy.url)
        #expect(try await reader.read(copy.url).year == 999)
    }

    @Test func rejectsYearsAfter9999() async throws {
        let copy = try EditableCopy(Fixtures.m4aWithPlainLyrics)
        defer { copy.remove() }
        let before = try copy.bytes()
        await #expect(throws: TagWriterError.self) { try await writer.write(TagEdit(year: 10_000), to: copy.url) }
        #expect(try copy.bytes() == before)
    }

    @Test func yearTextIsFourDigits() {
        #expect(NormalizedEdit.yearText(7) == "0007")
        #expect(NormalizedEdit.yearText(2026) == "2026")
    }
}
