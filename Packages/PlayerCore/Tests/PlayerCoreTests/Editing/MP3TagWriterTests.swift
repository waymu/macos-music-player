import Foundation
import Testing
@testable import PlayerCore

@Suite("TagWriter – MP3", .enabled(if: Fixtures.isAvailable))
struct EditingMP3Tests {
    let writer = TagWriter()
    let reader = MetadataReader()

    @Test func setsEveryFieldAndKeepsEverythingElse() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        let before = try copy.bytes()
        let original = try await reader.read(copy.url)
        let png = try TestImage.png()

        try await writer.write(fullEdit(artwork: png), to: copy.url)

        let m = try await reader.read(copy.url)
        #expect(m.title == "Été Indien")
        #expect(m.artist == "Zoë Laurent")
        #expect(m.album == "Ünïcødé — 日本語")
        #expect(m.albumArtist == "Ça Va Records")
        #expect(m.genres == ["Chanson", "Pop", "Hip-Hop/Rap", "R&B"])
        #expect(m.trackNumber == 3)
        #expect(m.trackCount == 5) // "1/5" → "3/5"
        #expect(m.discNumber == 2)
        #expect(m.discCount == 1)
        #expect(m.comment == "Комментарий: “quoted” ✓")
        #expect(m.lyrics == sampleLRC)
        #expect(m.hasArtwork)
        #expect(try await reader.artworkData(copy.url) == png)
        // Untouched
        #expect(m.year == original.year)
        #expect(abs(m.duration - original.duration) < 0.05)
        #expect(m.sampleRate == original.sampleRate)

        let after = try copy.bytes()
        #expect(try AudioPayload.mp3(after) == AudioPayload.mp3(before))
        let oldTag = try ID3v2Tag(parsing: before)
        let newTag = try ID3v2Tag(parsing: after)
        #expect(newTag.version == 3, "keeps the existing ID3v2.3 version")
        for id in ["TYER", "TSSE"] {
            #expect(newTag.frames.filter { $0.id == id } == oldTag.frames.filter { $0.id == id }, "\(id) is byte-identical")
        }
        // The lyrics were stored in TXXX:lyrics by ffmpeg: replaced by one USLT frame.
        #expect(newTag.frames.filter { $0.id == "USLT" }.count == 1)
        #expect(!newTag.frames.contains { $0.userTextDescription(version: 3)?.lowercased() == "lyrics" })
        if MediaTools.hasFFprobe {
            let tags = try MediaTools.ffprobeTags(copy.url)
            #expect(tags["title"] == "Été Indien")
            #expect(tags["artist"] == "Zoë Laurent")
            #expect(tags["genre"] == "Chanson, Pop, Hip-Hop/Rap, R&B")
            #expect(MediaTools.ffmpegDecodes(copy.url))
        }
    }

    @Test func clearsFields() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        let before = try copy.bytes()

        try await writer.write(clearingEdit, to: copy.url)

        let m = try await reader.read(copy.url)
        #expect(m.title == nil)
        #expect(m.artist == nil)
        #expect(m.album == nil)
        #expect(m.albumArtist == nil)
        #expect(m.genres.isEmpty)
        #expect(m.trackNumber == nil && m.trackCount == nil)
        #expect(m.discNumber == nil && m.discCount == nil)
        #expect(m.comment == nil)
        #expect(m.lyrics == nil)
        #expect(!m.hasArtwork)
        #expect(m.year == 2019)
        #expect(try AudioPayload.mp3(copy.bytes()) == AudioPayload.mp3(before))
    }

    @Test func createsID3v24TagInUntaggedFile() async throws {
        // ffmpeg wrote a TSSE-only tag: strip it to get a file without any ID3v2 tag.
        let copy = try EditableCopy(contents: AudioPayload.mp3(Data(contentsOf: Fixtures.untaggedMp3)), name: "jam.mp3")
        defer { copy.remove() }
        let before = try copy.bytes()
        #expect(try ID3v2Tag.totalSize(header: before.prefix(10)) == nil)

        try await writer.write(TagEdit(title: "Jam", artist: "Zoë", genres: ["Jazz", "Latin"], trackNumber: 4), to: copy.url)

        let m = try await reader.read(copy.url)
        #expect(m.title == "Jam")
        #expect(m.artist == "Zoë")
        #expect(m.genres == ["Jazz", "Latin"])
        #expect(m.trackNumber == 4 && m.trackCount == nil)
        let after = try copy.bytes()
        #expect(try ID3v2Tag(parsing: after).version == 4)
        #expect(try AudioPayload.mp3(after) == before)
    }

    @Test func replacingArtworkKeepsOtherPicturesAndRemoveDropsAll() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        // Add a back cover (picture type 4) after the front cover.
        var data = try copy.bytes()
        var tag = try ID3v2Tag(parsing: data)
        var backBody = Data([0]) + Data("image/png".utf8) + Data([0, 4, 0])
        backBody.append(try TestImage.png(width: 10, height: 10, red: 0.1))
        let back = ID3v2Frame(id: "APIC", flags: 0, body: backBody)
        tag.frames.append(back)
        data = try tag.serialized() + data.subdata(in: tag.originalSize..<data.count)
        try data.write(to: copy.url)

        let jpeg = try TestImage.jpeg()
        try await writer.write(TagEdit(artwork: .replace(jpeg)), to: copy.url)
        let pictures = try ID3v2Tag(parsing: copy.bytes()).frames.filter { $0.id == "APIC" }
        #expect(pictures.count == 2)
        #expect(pictures.first?.pictureType(version: 3) == 3)
        #expect(pictures.last == back)
        #expect(try await reader.artworkData(copy.url) == jpeg)

        try await writer.write(TagEdit(artwork: .remove), to: copy.url)
        #expect(try ID3v2Tag(parsing: copy.bytes()).frames.contains { $0.id == "APIC" } == false)
        #expect(try await reader.read(copy.url).hasArtwork == false)
    }

    @Test func updatesTrailingID3v1Tag() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        var v1 = Data("TAG".utf8)
        for field in ["Old Title", "Old Artist", "Old Album"] { v1.append(Data(field.utf8) + Data(count: 30 - field.utf8.count)) }
        v1.append(Data("2019".utf8))
        v1.append(Data("Old comment".utf8) + Data(count: 17))
        v1.append(contentsOf: [0, 1, 26]) // v1.1 track 1, genre Ambient
        try (try copy.bytes() + v1).write(to: copy.url)
        let before = try copy.bytes()

        try await writer.write(TagEdit(title: "Été Indien 日本", artist: .some(nil), genres: ["jazz"], trackNumber: 7), to: copy.url)

        let after = try copy.bytes()
        let tail = [UInt8](after.suffix(128))
        #expect(Data(tail[3..<33]) == Data([0xC9, 0x74, 0xE9]) + Data(" Indien ??".utf8) + Data(count: 17))
        #expect(tail[33..<63].allSatisfy { $0 == 0 })
        #expect(Data(tail[63..<72]) == Data("Old Album".utf8))
        #expect(Data(tail[93..<97]) == Data("2019".utf8))
        #expect(Data(tail[97..<108]) == Data("Old comment".utf8))
        #expect(tail[125] == 0 && tail[126] == 7)
        #expect(tail[127] == 8) // Jazz
        #expect(try AudioPayload.mp3(after) == AudioPayload.mp3(before))
        #expect(try await reader.read(copy.url).title == "Été Indien 日本")
    }

    @Test func rewritingTheSameEditIsStable() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        let edit = TagEdit(title: "Same", comment: "Twice")
        try await writer.write(edit, to: copy.url)
        let first = try copy.bytes()
        try await writer.write(edit, to: copy.url)
        #expect(try copy.bytes() == first)
        // The audio didn't move: the shorter tag reused the old space as padding.
        #expect(try ID3v2Tag.totalSize(header: first.prefix(10)) == ID3v2Tag.totalSize(header: Data(contentsOf: Fixtures.mp3WithSyncedLyrics).prefix(10)))
    }

    @Test func genreStartingWithParenthesisRoundTrips() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        try await writer.write(TagEdit(genres: ["(Live)", "Rock", "(Demo)"]), to: copy.url)
        #expect(try await reader.read(copy.url).genres == ["(Live)", "Rock", "(Demo)"])
    }
}

extension ID3v2Tag {
    /// Parses the tag at the start of a whole file's bytes (test helper).
    init(parsing file: Data) throws {
        let total = try #require(try ID3v2Tag.totalSize(header: file.prefix(10)))
        let header = [UInt8](file.prefix(10))
        let bodySize = ByteEncoding.syncsafeValue(Data(header[6..<10])) ?? 0
        try self.init(version: header[3], flags: header[5], body: file.subdata(in: 10..<10 + bodySize), totalSize: total)
    }
}
