import Foundation
import Testing
@testable import PlayerCore

/// ID3v2 parsing/serialization edge cases, on synthetic tags (no fixtures needed).
@Suite("TagWriter – ID3v2 parsing")
struct EditingID3v2ParsingTests {
    private func frame(_ id: String, _ body: [UInt8], syncsafe: Bool, flags: UInt16 = 0) -> Data {
        var data = Data(id.utf8)
        data.append(syncsafe ? ByteEncoding.syncsafe(body.count) : ByteEncoding.uint32BE(UInt32(body.count)))
        data.append(contentsOf: [UInt8(flags >> 8), UInt8(flags & 0xFF)])
        data.append(contentsOf: body)
        return data
    }

    @Test func undoesTagLevelUnsynchronisationInV23() throws {
        // TIT2 body "\0" + FF E0 + "A": unsynchronised as FF 00 E0.
        let body = frame("TIT2", [0, 0xFF, 0xE0, 0x41], syncsafe: false)
        let unsynced = Data([UInt8](body).flatMap { $0 == 0xFF ? [0xFF, 0x00] : [$0] }) + Data(count: 4)
        let tag = try ID3v2Tag(version: 3, flags: 0x80, body: unsynced, totalSize: 10 + unsynced.count)
        #expect(tag.frames == [ID3v2Frame(id: "TIT2", flags: 0, body: Data([0, 0xFF, 0xE0, 0x41]))])
        // Re-serialized without unsynchronisation.
        let serialized = try tag.serialized()
        #expect(serialized[serialized.startIndex + 5] == 0)
        #expect(try ID3v2Tag(parsing: serialized).frames == tag.frames)
    }

    @Test func undoesFrameLevelUnsynchronisationInV24() throws {
        let body = frame("TIT2", [3, 0xFF, 0x00, 0xE0], syncsafe: true, flags: 0x0002)
        let tag = try ID3v2Tag(version: 4, flags: 0, body: body, totalSize: 10 + body.count)
        #expect(tag.frames == [ID3v2Frame(id: "TIT2", flags: 0, body: Data([3, 0xFF, 0xE0]))])
    }

    @Test func skipsExtendedHeaders() throws {
        let frames = frame("TALB", [0] + Array("Album".utf8), syncsafe: false)
        let v23 = Data([0, 0, 0, 6, 0, 0, 0, 0, 0, 0]) + frames
        #expect(try ID3v2Tag(version: 3, flags: 0x40, body: v23, totalSize: 10 + v23.count).frames.map(\.id) == ["TALB"])
        let frames24 = frame("TALB", [3] + Array("Album".utf8), syncsafe: true)
        let v24 = Data([0, 0, 0, 6, 1, 0]) + frames24
        #expect(try ID3v2Tag(version: 4, flags: 0x40, body: v24, totalSize: 10 + v24.count).frames.map(\.id) == ["TALB"])
    }

    @Test func acceptsV24TagsWithPlainFrameSizes() throws {
        // Old iTunes wrote 32-bit sizes in ID3v2.4: 200 = 0x000000C8 isn't a valid synchsafe number.
        let text = [UInt8](repeating: 0x61, count: 199)
        let body = frame("TIT2", [3] + text, syncsafe: false) + frame("TPE1", [3, 0x62], syncsafe: false)
        let tag = try ID3v2Tag(version: 4, flags: 0, body: body, totalSize: 10 + body.count)
        #expect(tag.frames.map(\.id) == ["TIT2", "TPE1"])
        #expect(tag.frames.first?.textValue(version: 4) == String(repeating: "a", count: 199))
    }

    @Test func footerCountsTowardsTagSize() throws {
        var header = Data("ID3".utf8) + Data([4, 0, 0x10])
        header.append(ByteEncoding.syncsafe(100))
        #expect(try ID3v2Tag.totalSize(header: header) == 120)
    }

    @Test func rejectsGarbageFrameLayout() {
        let body = Data("TIT2".utf8) + Data([0, 0, 0x7F, 0x7F, 0, 0]) // size runs past the end
        #expect(throws: TagFormatError.self) { try ID3v2Tag(version: 3, flags: 0, body: body, totalSize: 10 + body.count) }
    }

    @Test func encodesTextPerVersion() {
        #expect(ID3v2Frame.text("TIT2", "Zoë 日本", version: 4).body == Data([3]) + Data("Zoë 日本".utf8))
        #expect(ID3v2Frame.text("TIT2", "Zoë", version: 3).body == Data([0, 0x5A, 0x6F, 0xEB]))
        let utf16 = ID3v2Frame.text("TIT2", "日", version: 3).body
        #expect(utf16 == Data([1, 0xFF, 0xFE, 0xE5, 0x65]))
        #expect(ID3v2Frame.text("TIT2", "日", version: 3).textValue(version: 3) == "日")
    }

    @Test func commentFramesHaveEmptyDescriptionAndLanguage() {
        let comment = ID3v2Frame.languageText("COMM", language: Data("fra".utf8), "Été 日本", version: 3)
        let parsed = comment.languageAndDescription(version: 3)
        #expect(parsed?.language == Data("fra".utf8))
        #expect(parsed?.description == "")
        #expect(comment.body.suffix(4) == Data([0xE5, 0x65, 0x2C, 0x67]))
    }

    @Test func replacingFramesInsertsWhereTheFirstMatchWas() {
        var tag = ID3v2Tag(version: 4, frames: ["TIT2", "COMM", "TALB", "COMM"].map { ID3v2Frame(id: $0, flags: 0, body: Data([3])) })
        tag.replaceFrames(where: { $0.id == "COMM" }, with: [ID3v2Frame(id: "COMM", flags: 0, body: Data([3, 1]))])
        #expect(tag.frames.map(\.id) == ["TIT2", "COMM", "TALB"])
        #expect(tag.frames[1].body == Data([3, 1]))
    }
}

@Suite("TagWriter – ID3v2 files", .enabled(if: Fixtures.isAvailable))
struct EditingID3v2FileTests {
    @Test func rejectsID3v22() async throws {
        let audio = try AudioPayload.mp3(Data(contentsOf: Fixtures.mp3WithSyncedLyrics))
        var tag = Data("ID3".utf8) + Data([2, 0, 0])
        let frames = Data("TT2".utf8) + Data([0, 0, 4, 0]) + Data("Old".utf8)
        tag.append(ByteEncoding.syncsafe(frames.count))
        let copy = try EditableCopy(contents: tag + frames + audio, name: "old.mp3")
        defer { copy.remove() }
        let before = try copy.bytes()
        await #expect(throws: TagWriterError.unsupportedFormat) {
            try await TagWriter().write(TagEdit(title: "New"), to: copy.url)
        }
        #expect(try copy.bytes() == before)
    }
}
