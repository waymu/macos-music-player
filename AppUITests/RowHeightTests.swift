import XCTest

/// Row heights stay uniform in every table: after a header sort (the table is rebuilt), after scrolling, and across
/// tables. Users saw Songs rows jump between a tall and a short height after sorting and scrolling (v1.0.0), when the
/// fixed row height reached a rebuilt table only after its first layout.
final class RowHeightTests: CoverageTestCase {
    func testSongsRowHeightsStayUniformAfterSortingAndScrolling() {
        show(.songs)
        let table = element("songs.table")
        waitFor(table.item("Afterglow"), "Songs")
        let height = assertUniformRows(table, "Songs at launch")
        sortTwiceAndScroll(table, header: "Title", height: height, context: "Songs")
    }

    func testDetailTablesHaveTheSameRowHeightAfterSorting() {
        show(.songs)
        let songs = element("songs.table")
        waitFor(songs.item("Afterglow"), "Songs")
        let height = assertUniformRows(songs, "Songs")

        show(.genres)
        select("Ambient", in: "genres.list")
        waitFor(app.buttons["detail.play"], "genre detail")
        sortTwiceAndScroll(detailTable, header: "Title", height: height, context: "genre detail")

        show(.artists)
        select("Aurora Fields", in: "artists.list")
        waitFor(app.buttons["detail.play"], "artist detail")
        sortTwiceAndScroll(detailTable, header: "Title", height: height, context: "artist detail")

        show(.albums)
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile").matching(NSPredicate(format: "label == %@", "Northern Lights")).firstMatch
        waitFor(tile, "the Northern Lights album")
        tile.doubleClick()
        waitFor(app.buttons["detail.play"], "album detail")
        assertUniformRows(detailTable, "album detail", height: height)
        goBack()
    }

    func testPlaylistFolderAndQueueRowsAreUniform() {
        show(.songs)
        let songs = element("songs.table")
        waitFor(songs.item("Afterglow"), "Songs")
        let height = assertUniformRows(songs, "Songs")

        // A playlist with three songs.
        app.typeKey("n", modifierFlags: .command)
        app.typeText("Heights\r")
        waitFor(app.sidebar.item("Heights"), "the new playlist")
        for title in ["Afterglow", "Boardwalk", "Cactus Flower"] {
            show(.songs)
            let row = app.songRow(title)
            waitFor(row, "“\(title)”")
            row.rightClick()
            let submenu = app.contextMenuItem("Add to Playlist")
            waitFor(submenu, "Add to Playlist")
            submenu.hover()
            let item = submenu.menuItems["Heights"]
            waitFor(item, "“Heights” in Add to Playlist")
            item.click()
        }
        app.sidebar.item("Heights").click()
        let playlist = element("playlist.table")
        waitFor(playlist.item("Cactus Flower"), "the playlist’s songs")
        assertUniformRows(playlist, "playlist detail", height: height)

        // Folders: uniform within the table (folder rows have their own height).
        show(.folders)
        let roots = element("folders.roots")
        waitFor(roots.staticTexts.firstMatch, "a library folder")
        roots.staticTexts.firstMatch.doubleClick()
        let folders = element("folders.table")
        waitFor(folders.item("Mira Solano"), "the folder’s contents")
        let folderHeight = assertUniformRows(folders, "folders")
        sortTwiceAndScroll(folders, header: "Name", height: folderHeight, context: "folders")

        // Queue: play the playlist, so the queue has three rows.
        app.sidebar.item("Heights").click()
        waitFor(playlist.item("Afterglow"), "the playlist")
        playlist.item("Afterglow").doubleClick()
        showInspector(.queue)
        let queue = element("queue.list")
        waitFor(queue.item("Cactus Flower"), "the queue")
        assertUniformRows(queue, "queue")
    }

    // MARK: Helpers

    /// The heights of the table's first rows (at most 10); fails unless they're all equal, and equal to `height`
    /// when given. Returns the height.
    @discardableResult
    private func assertUniformRows(_ table: XCUIElement, _ context: String, height expected: CGFloat? = nil,
                                   file: StaticString = #filePath, line: UInt = #line) -> CGFloat {
        let heights = table.outlineRows.allElementsBoundByIndex.prefix(10).map(\.frame.height).filter { $0 > 0 }
        XCTAssertFalse(heights.isEmpty, "\(context): rows", file: file, line: line)
        let reference = expected ?? heights.first ?? 0
        let off = heights.filter { abs($0 - reference) > 0.5 }
        XCTAssertTrue(off.isEmpty, "\(context): row heights \(heights) differ from \(reference)", file: file, line: line)
        return reference
    }

    /// Clicks the header twice (descending, then ascending; each rebuilds the table), scrolling down and back up after
    /// each click, and checks the rows keep `height`.
    private func sortTwiceAndScroll(_ table: XCUIElement, header title: String, height: CGFloat, context: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let header = table.buttons[title].firstMatch
        waitFor(header, "the \(title) header in \(context)", file: file, line: line)
        for pass in 1...2 {
            header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            Thread.sleep(forTimeInterval: 0.5) // let the rebuilt table lay out
            assertUniformRows(table, "\(context) after sort \(pass)", height: height, file: file, line: line)
            table.scroll(byDeltaX: 0, deltaY: -400)
            table.scroll(byDeltaX: 0, deltaY: 400)
            assertUniformRows(table, "\(context) after sort \(pass) and scrolling", height: height, file: file, line: line)
        }
        assertAlive("after re-sorting \(context)", file: file, line: line)
    }

    /// The song table of the current detail page.
    private var detailTable: XCUIElement {
        mainWindow.outlines.matching(NSPredicate(format: "identifier ENDSWITH '.table'")).firstMatch
    }

    private func select(_ title: String, in identifier: String) {
        let row = app.item(title, in: identifier)
        waitFor(row, "“\(title)” in \(identifier)")
        row.click()
    }
}
