import Foundation
import Testing
@testable import PlayerCore

@Suite("TagWriter – MP4", .enabled(if: Fixtures.isAvailable))
struct EditingMP4Tests {
    let writer = TagWriter()
    let reader = MetadataReader()

    @Test(arguments: ["m4a", "m4b"])
    func setsEveryFieldAndKeepsEverythingElse(fileExtension: String) async throws {
        let copy = try EditableCopy(Fixtures.m4aWithPlainLyrics, name: "Paper Boats.\(fileExtension)")
        defer { copy.remove() }
        let before = try copy.bytes()
        let original = try await reader.read(copy.url)
        let samplesBefore = try await AudioPayload.mp4(copy.url)
        let itemsBefore = try AudioPayload.mp4Items(copy.url)
        let png = try TestImage.png()

        try await writer.write(fullEdit(artwork: png), to: copy.url)

        let m = try await reader.read(copy.url)
        #expect(m.title == "Été Indien")
        #expect(m.artist == "Zoë Laurent")
        #expect(m.album == "Ünïcødé — 日本語")
        #expect(m.albumArtist == "Ça Va Records")
        #expect(m.genres == ["Chanson", "Pop", "Hip-Hop/Rap", "R&B"])
        #expect(m.trackNumber == 3 && m.trackCount == 4)
        #expect(m.discNumber == 2 && m.discCount == 1)
        #expect(m.comment == "Комментарий: “quoted” ✓")
        #expect(m.lyrics == sampleLRC)
        #expect(try await reader.artworkData(copy.url) == png)
        #expect(m.year == original.year)
        #expect(abs(m.duration - original.duration) < 0.05)

        // Audio: same format, sample count and sample bytes; mdat copied verbatim.
        #expect(try await AudioPayload.mp4(copy.url) == samplesBefore)
        let after = try copy.bytes()
        let mdatBefore = try #require(try AudioPayload.mp4Atoms(Fixtures.m4aWithPlainLyrics).first { $0.type == "mdat" })
        let mdatAfter = try #require(try AudioPayload.mp4Atoms(copy.url).first { $0.type == "mdat" })
        #expect(after.subdata(in: Int(mdatAfter.range.lowerBound)..<Int(mdatAfter.range.upperBound))
            == before.subdata(in: Int(mdatBefore.range.lowerBound)..<Int(mdatBefore.range.upperBound)))
        // Untouched items are byte-identical.
        let itemsAfter = try AudioPayload.mp4Items(copy.url)
        for name: FourCC in ["©day", "©too"] {
            #expect(itemsAfter.filter { $0.type == name } == itemsBefore.filter { $0.type == name }, "\(name)")
        }
        #expect(itemsAfter.filter { $0.type == "covr" }.count == 1)
        if MediaTools.hasFFprobe {
            let tags = try MediaTools.ffprobeTags(copy.url)
            #expect(tags["title"] == "Été Indien")
            #expect(tags["genre"] == "Chanson, Pop, Hip-Hop/Rap, R&B")
            #expect(MediaTools.ffmpegDecodes(copy.url))
        }
    }

    @Test func clearsFields() async throws {
        let copy = try EditableCopy(Fixtures.m4aWithPlainLyrics)
        defer { copy.remove() }
        let samplesBefore = try await AudioPayload.mp4(copy.url)

        try await writer.write(clearingEdit, to: copy.url)

        let m = try await reader.read(copy.url)
        #expect(m.title == nil && m.artist == nil && m.album == nil && m.albumArtist == nil)
        #expect(m.genres.isEmpty)
        #expect(m.trackNumber == nil && m.trackCount == nil && m.discNumber == nil && m.discCount == nil)
        #expect(m.comment == nil && m.lyrics == nil)
        #expect(!m.hasArtwork)
        #expect(m.year == 2021)
        #expect(try await AudioPayload.mp4(copy.url) == samplesBefore)
    }

    @Test func keepsFreeformItems() async throws {
        let copy = try EditableCopy(Fixtures.m4aWithPlainLyrics)
        defer { copy.remove() }
        let freeform = try injectFreeformItem(into: copy.url)

        try await writer.write(TagEdit(title: "New", genres: ["Jazz"]), to: copy.url)

        let items = try AudioPayload.mp4Items(copy.url)
        #expect(items.filter { $0.type == "----" } == [freeform])
        #expect(try await reader.read(copy.url).title == "New")
    }

    @Test(.enabled(if: MediaTools.hasFFmpeg))
    func shiftsChunkOffsetsWhenMovieAtomComesFirst() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = folder.url.appending(path: "faststart.m4a")
        try MediaTools.run(MediaTools.ffmpeg, ["-v", "error", "-i", Fixtures.m4aWithPlainLyrics.path, "-map", "0",
                                               "-c", "copy", "-movflags", "+faststart", url.path])
        let atoms = try AudioPayload.mp4Atoms(url).map(\.type)
        #expect(try #require(atoms.firstIndex(of: "moov")) < #require(atoms.firstIndex(of: "mdat")))
        let samplesBefore = try await AudioPayload.mp4(url)

        // Grow the movie atom (bigger artwork), then shrink it (remove everything).
        try await writer.write(TagEdit(title: "Grown", artwork: .replace(try TestImage.png(width: 300, height: 300))), to: url)
        #expect(try await AudioPayload.mp4(url) == samplesBefore)
        #expect(try await reader.read(url).title == "Grown")
        try await writer.write(clearingEdit, to: url)
        #expect(try await AudioPayload.mp4(url) == samplesBefore)
        if MediaTools.hasFFprobe { #expect(MediaTools.ffmpegDecodes(url)) }
    }

    @Test(.enabled(if: MediaTools.hasFFmpeg))
    func createsItemListWhenFileHasNone() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = folder.url.appending(path: "bare.m4a")
        try MediaTools.run(MediaTools.ffmpeg, ["-v", "error", "-i", Fixtures.m4aWithPlainLyrics.path, "-map", "0:a",
                                               "-c", "copy", "-map_metadata", "-1", "-fflags", "+bitexact", url.path])
        let samplesBefore = try await AudioPayload.mp4(url)

        try await writer.write(TagEdit(title: "Fresh", trackNumber: 1, artwork: .replace(try TestImage.jpeg())), to: url)

        let m = try await reader.read(url)
        #expect(m.title == "Fresh")
        #expect(m.trackNumber == 1 && m.trackCount == nil)
        #expect(m.hasArtwork)
        #expect(try await AudioPayload.mp4(url) == samplesBefore)
    }

    /// Adds a `----:com.apple.iTunes:iTunSMPB` item to a file whose `moov` is the last atom.
    private func injectFreeformItem(into url: URL) throws -> MP4Box {
        func box(_ type: FourCC, _ payload: Data) -> Data { MP4Box(type: type, payload: payload).serialized() }
        let item = MP4Box(type: "----", payload: box("mean", Data(count: 4) + Data("com.apple.iTunes".utf8))
            + box("name", Data(count: 4) + Data("iTunSMPB".utf8))
            + box("data", Data([0, 0, 0, 1, 0, 0, 0, 0]) + Data(" 00000000 00000840 000001C0".utf8)))
        let data = try Data(contentsOf: url)
        let atom = try #require(try AudioPayload.mp4Atoms(url).last)
        #expect(atom.type == "moov")
        var moov = try MP4Box(type: "moov", content: data.subdata(in: Int(atom.range.lowerBound) + atom.headerSize..<data.count))
        try moov.withContainer("udta", make: { MP4Box(type: "udta", payload: Data(), children: []) }) { udta in
            try udta.withContainer("meta", make: { MP4Box(type: "meta", payload: Data(count: 4), children: []) }) { meta in
                try meta.withContainer("ilst", make: { MP4Box(type: "ilst", payload: Data(), children: []) }) { ilst in
                    ilst.children?.append(item)
                }
            }
        }
        try (data.prefix(Int(atom.range.lowerBound)) + moov.serialized()).write(to: url)
        return item
    }
}
