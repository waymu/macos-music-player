import Foundation
import Testing
@testable import PlayerCore

@Suite("TagWriter – FLAC", .enabled(if: Fixtures.isAvailable))
struct EditingFLACTests {
    let writer = TagWriter()
    let reader = MetadataReader()

    private func comments(_ data: Data) throws -> VorbisComment {
        let block = try #require(try AudioPayload.flacBlocks(data).first { $0.type == FLACTagWriter.BlockType.vorbisComment })
        return try VorbisComment(parsing: block.body)
    }

    @Test func setsEveryFieldAndKeepsEverythingElse() async throws {
        let copy = try EditableCopy(Fixtures.flacMultiGenre)
        defer { copy.remove() }
        let before = try copy.bytes()
        let original = try await reader.read(copy.url)
        let jpeg = try TestImage.jpeg()

        try await writer.write(fullEdit(artwork: jpeg), to: copy.url)

        let m = try await reader.read(copy.url)
        #expect(m.title == "Été Indien")
        #expect(m.artist == "Zoë Laurent")
        #expect(m.album == "Ünïcødé — 日本語")
        #expect(m.albumArtist == "Ça Va Records")
        #expect(m.genres == ["Chanson", "Pop", "Hip-Hop/Rap", "R&B"])
        #expect(m.trackNumber == 3 && m.trackCount == 2) // "2/2" → "3/2"
        #expect(m.discNumber == 2 && m.discCount == 2)
        #expect(m.comment == "Комментарий: “quoted” ✓")
        #expect(m.lyrics == sampleLRC)
        #expect(try await reader.artworkData(copy.url) == jpeg)
        #expect(m.year == original.year)
        #expect(m.duration == original.duration)

        let after = try copy.bytes()
        #expect(try AudioPayload.flac(after) == AudioPayload.flac(before))
        let oldBlocks = try AudioPayload.flacBlocks(before)
        let newBlocks = try AudioPayload.flacBlocks(after)
        #expect(newBlocks.first == oldBlocks.first, "STREAMINFO first and unchanged")
        let old = try comments(before)
        let new = try comments(after)
        #expect(new.vendor == old.vendor)
        for key in ["DATE", "ENCODER"] {
            #expect(new.entries.filter { $0.key == key } == old.entries.filter { $0.key == key }, "\(key) byte-identical")
        }
        #expect(new.entries.filter { $0.key == "GENRE" }.map(\.value) == ["Chanson", "Pop", "Hip-Hop/Rap", "R&B"])
        #expect(new.entries.filter { $0.key == "TITLE" }.map(\.raw) == [Data("TITLE=Été Indien".utf8)])
        #expect(new.firstValue("TRACKNUMBER") == "3/2")
        if MediaTools.hasFFprobe {
            let tags = try MediaTools.ffprobeTags(copy.url)
            #expect(tags["title"] == "Été Indien")
            #expect(tags["album"] == "Ünïcødé — 日本語")
            #expect(MediaTools.ffmpegDecodes(copy.url))
        }
    }

    @Test func clearsFields() async throws {
        let copy = try EditableCopy(Fixtures.flacMultiGenre)
        defer { copy.remove() }
        let before = try copy.bytes()

        try await writer.write(clearingEdit, to: copy.url)

        let m = try await reader.read(copy.url)
        #expect(m.title == nil && m.artist == nil && m.album == nil && m.albumArtist == nil)
        #expect(m.genres.isEmpty)
        #expect(m.trackNumber == nil && m.trackCount == nil && m.discNumber == nil && m.discCount == nil)
        #expect(m.comment == nil && m.lyrics == nil)
        #expect(!m.hasArtwork)
        #expect(m.year == 2018)
        let after = try copy.bytes()
        #expect(try AudioPayload.flacBlocks(after).contains { $0.type == FLACTagWriter.BlockType.picture } == false)
        #expect(try AudioPayload.flac(after) == AudioPayload.flac(before))
    }

    @Test func keepsOtherBlocksAndPictureTypes() async throws {
        let copy = try EditableCopy(Fixtures.flacMultiGenre)
        defer { copy.remove() }
        // Add an APPLICATION block and a back-cover picture (type 4).
        let data = try copy.bytes()
        var blocks = try AudioPayload.flacBlocks(data).filter { $0.type != FLACTagWriter.BlockType.padding }
        let application = FLACTagWriter.Block(type: 2, body: Data("test".utf8) + Data([1, 2, 3]))
        var back = FLACPicture.frontCover(try #require(ArtworkImage(try TestImage.png(width: 8, height: 8, red: 0.1))))
        back.replaceSubrange(0..<4, with: ByteEncoding.uint32BE(4))
        let backBlock = FLACTagWriter.Block(type: FLACTagWriter.BlockType.picture, body: back)
        blocks += [application, backBlock]
        let audioStart = try AudioPayload.flacAudioStart(data)
        try (Data("fLaC".utf8) + FLACTagWriter.serialize(blocks, availableSpace: 0) + data.subdata(in: audioStart..<data.count)).write(to: copy.url)
        let before = try copy.bytes()

        let png = try TestImage.png()
        try await writer.write(TagEdit(title: "New", artwork: .replace(png)), to: copy.url)

        let after = try AudioPayload.flacBlocks(copy.bytes())
        let pictures = after.filter { $0.type == FLACTagWriter.BlockType.picture }
        #expect(pictures.count == 2)
        #expect(pictures.first.flatMap { FLACPicture.type(of: $0.body) } == 3)
        #expect(pictures.last == backBlock)
        #expect(after.contains(application))
        #expect(after.last?.type == FLACTagWriter.BlockType.padding)
        #expect(try await reader.artworkData(copy.url) == png)
        #expect(try AudioPayload.flac(copy.bytes()) == AudioPayload.flac(before))
    }

    @Test func smallEditKeepsAudioOffset() async throws {
        let copy = try EditableCopy(Fixtures.flacMultiGenre)
        defer { copy.remove() }
        let before = try copy.bytes()
        try await writer.write(TagEdit(title: "Cactus", comment: "Short"), to: copy.url)
        let after = try copy.bytes()
        #expect(after.count == before.count)
        #expect(try AudioPayload.flacAudioStart(after) == AudioPayload.flacAudioStart(before))
    }

    @Test func multiLineLyricsAndTrackTotalsRoundTrip() async throws {
        let copy = try EditableCopy(Fixtures.url("Classical/Études/Étude No. 1.flac"))
        defer { copy.remove() }
        try await writer.write(TagEdit(trackNumber: 9, lyrics: "Line 1\nLine 2\r\n\n[00:01.00]Ligne 3"), to: copy.url)
        let m = try await reader.read(copy.url)
        #expect(m.lyrics == "Line 1\nLine 2\r\n\n[00:01.00]Ligne 3")
        #expect(m.trackNumber == 9)
        #expect(m.trackCount == nil)
        #expect(m.title == "Étude No. 1 in C")
    }
}
