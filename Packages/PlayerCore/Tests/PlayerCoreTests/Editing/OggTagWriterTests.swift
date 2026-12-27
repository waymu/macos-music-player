import Foundation
import Testing
@testable import PlayerCore

/// Ogg Opus / Vorbis tag writing (parity FA-7: the full app's "Tag editor: added .opus format support").
@Suite("TagWriter – Ogg")
struct OggTagWriterTests {
    // MARK: Pure parts

    @Test func crcMatchesTheOggPolynomial() {
        #expect(OggCRC.checksum(Data("123456789".utf8)) == 0x89A1_897F) // CRC-32/MPEG-2 without the init/xor → Ogg
        #expect(OggCRC.checksum(Data()) == 0)
    }

    @Test func paginationLacesPacketsAndEndsThePageWithTheLastPacket() throws {
        let packets = [Data(repeating: 1, count: 300), Data(repeating: 2, count: 510), Data(repeating: 3, count: 70_000)]
        let pages = OggTagWriter.paginate(packets, serial: 7, firstSequence: 1)
        var reassembled: [Data] = []
        var packet = Data()
        for (index, page) in pages.enumerated() {
            #expect(page.starts(with: Data("OggS".utf8)))
            #expect(ByteEncoding.uint32LEValue(page[18..<22]) == UInt32(1 + index), "sequence numbers")
            var zeroed = page
            zeroed.replaceSubrange(22..<26, with: Data(count: 4))
            #expect(ByteEncoding.uint32LEValue(page[22..<26]) == OggCRC.checksum(zeroed), "CRC")
            let lacing = [UInt8](page[27..<27 + Int(page[26])])
            var body = page[(27 + lacing.count)...]
            for lace in lacing {
                packet.append(body.prefix(Int(lace)))
                body = body.dropFirst(Int(lace))
                if lace < 255 { reassembled.append(packet); packet = Data() }
            }
            #expect(body.isEmpty)
        }
        #expect(reassembled == packets, "510 bytes = 2×255 needs a terminating 0 lace")
        #expect(packet.isEmpty, "the last packet ends the last page")
        #expect(pages.count == 2, "280 lacing values: 255 on the first page, 25 on the second")
        #expect(pages[0][5] == 0x00 && pages[1][5] == 0x01, "the second page continues the long packet")
        #expect(ByteEncoding.uint32LEValue(pages[0][6..<10]) == 0, "a page where packets end has granule 0")
    }

    // MARK: Real files (ffmpeg makes them; skipped without it)

    static func makeFile(_ name: String, codec: [String]) throws -> EditableCopy {
        let folder = try TemporaryFolder()
        let url = folder.url.appending(path: name)
        try MediaTools.run(MediaTools.ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=3"]
            + codec + ["-metadata", "TITLE=Original", "-metadata", "ARTIST=Someone", "-metadata", "ENCODER=x", url.path])
        let copy = try EditableCopy(url, name: name)
        folder.remove()
        return copy
    }

    @Test(.enabled(if: MediaTools.hasFFmpeg), arguments: [
        ("tone.opus", ["-c:a", "libopus", "-b:a", "32k"]),
        ("tone.ogg", ["-c:a", "vorbis", "-strict", "-2", "-ac", "2"]),
    ])
    func editsTagsAndKeepsTheAudio(name: String, codec: [String]) async throws {
        let copy = try Self.makeFile(name, codec: codec)
        defer { copy.remove() }
        let before = try copy.bytes()
        try await TagWriter().write(TagEdit(title: "Été Indien", artist: "Zoë", genres: ["Chanson", "Pop"], trackNumber: 3, lyrics: sampleLRC), to: copy.url)
        let m = try await MetadataReader().read(copy.url)
        #expect(m.title == "Été Indien")
        #expect(m.artist == "Zoë")
        #expect(m.genres == ["Chanson", "Pop"])
        #expect(m.trackNumber == 3)
        #expect(m.lyrics == sampleLRC)
        #expect(MediaTools.ffmpegDecodes(copy.url), "still a valid stream")
        #expect(try Self.audioPages(of: copy.bytes()) == Self.audioPages(of: before), "audio pages copied verbatim")
    }

    @Test(.enabled(if: MediaTools.hasFFmpeg))
    func aLargerHeaderAddsPagesAndRenumbersTheRest() async throws {
        let copy = try Self.makeFile("tone.opus", codec: ["-c:a", "libopus", "-b:a", "32k"])
        defer { copy.remove() }
        let before = try copy.bytes()
        let lyrics = String(repeating: "la la la\n", count: 12_000) // ~108 KB: the comment header spans 2+ pages
        try await TagWriter().write(TagEdit(lyrics: lyrics), to: copy.url)
        #expect(try await MetadataReader().read(copy.url).title == "Original", "other tags kept")
        #expect(MediaTools.ffmpegDecodes(copy.url), "renumbered pages and CRCs are valid")
        #expect(try Self.audioPages(of: copy.bytes()) == Self.audioPages(of: before), "same audio pages")
        try await TagWriter().write(TagEdit(lyrics: .some(nil)), to: copy.url) // and back to one page
        #expect(try await MetadataReader().read(copy.url).lyrics == nil)
        #expect(MediaTools.ffmpegDecodes(copy.url))
        #expect(try Self.audioPages(of: copy.bytes()) == Self.audioPages(of: before))
    }

    @Test(.enabled(if: MediaTools.hasFFmpeg))
    func artworkIsAddedAndRemoved() async throws {
        let copy = try Self.makeFile("tone.opus", codec: ["-c:a", "libopus", "-b:a", "32k"])
        defer { copy.remove() }
        let artwork = try TestImage.png(width: 64, height: 64, red: 0.3)
        try await TagWriter().write(TagEdit(artwork: .replace(artwork)), to: copy.url)
        #expect(try await MetadataReader().artworkData(copy.url) == artwork)
        try await TagWriter().write(TagEdit(artwork: .remove), to: copy.url)
        #expect(!(try await MetadataReader().read(copy.url).hasArtwork))
        #expect(MediaTools.ffmpegDecodes(copy.url))
    }

    /// Pages after the header (bodies and granule positions), for comparing audio before and after an edit.
    struct AudioPage: Equatable {
        var granule: Data
        var body: Data
    }

    static func audioPages(of data: Data) throws -> [AudioPage] {
        var pages: [AudioPage] = []
        var offset = data.startIndex
        var packets = 0
        var headerPackets: Int?
        while offset + 27 <= data.endIndex, data[offset..<offset + 4] == Data("OggS".utf8) {
            let count = Int(data[offset + 26])
            let lacing = [UInt8](data[offset + 27..<offset + 27 + count])
            let bodyStart = offset + 27 + count
            let bodyLength = lacing.reduce(0) { $0 + Int($1) }
            if headerPackets == nil { headerPackets = data[bodyStart..<bodyStart + 8] == Data("OpusHead".utf8) ? 2 : 3 }
            if packets >= headerPackets ?? 3 {
                pages.append(AudioPage(granule: data[offset + 6..<offset + 14], body: data[bodyStart..<bodyStart + bodyLength]))
            }
            packets += lacing.filter { $0 < 255 }.count
            offset = bodyStart + bodyLength
        }
        return pages
    }
}
