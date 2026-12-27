import XCTest

/// Row states (theme T-L7; deep pass SO-5, SO-10, SO-15, SO-16): an unreadable file is listed, dimmed, with why, and a
/// song tagged only with an album artist is that artist's song. The rules are unit-tested in PlayerCore
/// (LibraryScannerTests, LibraryStoreTests, FileErrorTests, LibraryIndexTests).
///
/// Library: a folder of its own, made before launch: "broken.mp3" (not audio) and "Lone Song", the fixture's untagged
/// "untitled jam.mp3" with only a title, an album and an album artist ("Only Album Artist").
final class RowStatesTests: CoverageTestCase {
    private var folder: URL!

    override var readySong: String { "Lone Song" }

    override func makeApp() -> XCUIApplication {
        folder = URL(fileURLWithPath: "/private/tmp/SMPRowStates-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(String(repeating: "not audio ", count: 500).utf8).write(to: folder.appendingPathComponent("broken.mp3"))
            let audio = try Data(contentsOf: URL(fileURLWithPath: UITest.fixtureFolder).appendingPathComponent("Unsorted/untitled jam.mp3"))
            let tag = Self.id3([("TIT2", "Lone Song"), ("TALB", "Solo"), ("TPE2", "Only Album Artist")])
            try (tag + Self.droppingID3(audio)).write(to: folder.appendingPathComponent("lone song.mp3"))
        } catch {
            XCTFail("Couldn't make the library: \(error)")
        }
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder!) }
        return UITest.makeApp(libraryFolder: folder.path)
    }

    func testAnUnreadableFileIsListedWithWhy() {
        let table = element("songs.table")
        let row = app.songRow("broken")
        waitFor(row, "the unreadable file, under its file name")
        waitFor(table.item("Unreadable file"), "its reason")
        row.doubleClick()
        waitFor(table.item("Unsupported format"), "the reason after a playback attempt")
        XCTAssertNotEqual(playerTitle, "broken", "it doesn't play")
    }

    func testASongWithOnlyAnAlbumArtistIsThatArtistsSong() {
        waitFor(element("songs.table").item("Only Album Artist"), "the album artist in the Artist column")
        show(.artists)
        let artist = element("artists.list").item("Only Album Artist")
        waitFor(artist, "the artist in Artists")
        artist.click()
        waitFor(element("artistSongs.table").item("Lone Song"), "the song under the artist's Songs")
    }

    // MARK: Tags

    /// An ID3v2.3 tag with text frames (ISO Latin 1).
    private static func id3(_ frames: [(id: String, text: String)]) -> Data {
        var body = Data()
        for frame in frames {
            let payload = Data([0]) + Data(frame.text.utf8)
            body += Data(frame.id.utf8)
            body += withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Data($0) }
            body += Data([0, 0]) + payload
        }
        let size = body.count
        let syncsafe = [21, 14, 7, 0].map { UInt8((size >> $0) & 0x7F) }
        return Data("ID3".utf8) + Data([3, 0, 0] + syncsafe) + body
    }

    /// The audio without a leading ID3v2 tag, if it has one.
    private static func droppingID3(_ data: Data) -> Data {
        guard data.count > 10, data.prefix(3) == Data("ID3".utf8) else { return data }
        let bytes = [UInt8](data.prefix(10))
        let size = bytes[6...9].reduce(0) { ($0 << 7) | Int($1 & 0x7F) }
        let footer = bytes[5] & 0x10 != 0 ? 10 : 0
        return data.dropFirst(10 + size + footer)
    }
}
