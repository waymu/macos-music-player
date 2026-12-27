import XCTest

/// Row states (theme T-L7; deep pass SO-5, SO-10, SO-15, SO-16): an unreadable file is listed, dimmed, with why, and a
/// song tagged only with an album artist is that artist's song. The rules are unit-tested in PlayerCore
/// (LibraryScannerTests, LibraryStoreTests, FileErrorTests, LibraryIndexTests).
///
/// Library: the fixtures' hidden ".rowstates" folder (scripts/make-fixtures.sh), copied by the app into a library of
/// its own: "broken.mp3" (not audio) and "lone song.mp3" ("Lone Song", album "Solo", only an album artist, "Only Album
/// Artist").
final class RowStatesTests: CoverageTestCase {
    override var readySong: String { "Lone Song" }

    override func makeApp() -> XCUIApplication {
        let app = UITest.makeApp()
        app.launchArguments += ["-SMPWritableLibrary", "\(UITest.fixtureFolder)/.rowstates|broken.mp3;lone song.mp3"]
        return app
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
}
