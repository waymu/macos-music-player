import XCTest

/// Library browsing and navigation (release-hardening item 3, "Library and navigation" and "Window and layout").
final class CoverageLibraryTests: CoverageTestCase {
    // MARK: Section switching

    /// Rapid ⌘1–⌘5 switching (the class of the earlier "⌘2 → Artists never appears" failures): after a burst of
    /// switches every section still appears promptly and the window keeps focus.
    func testRapidSectionSwitchingStaysResponsive() {
        for _ in 0..<12 {
            for section in LibrarySection.allCases {
                app.typeKey(section.key, modifierFlags: .command)
            }
        }
        for section in LibrarySection.allCases.reversed() {
            show(section)
        }
        assertAlive("after rapid section switching")
    }

    /// Switching sections while a song plays and the inspector shows each tab.
    func testSectionSwitchingWithEachInspectorTab() {
        play("Morning Light")
        for tab in [InspectorTab.queue, .lyrics, .loops] {
            showInspector(tab)
            for section in LibrarySection.allCases {
                show(section)
            }
        }
        assertAlive("after switching sections with each inspector tab")
    }

    // MARK: Drill-down

    func testAlbumsDrillDownAndBack() {
        show(.albums)
        for album in ["Desert Bloom", "Northern Lights", "Summer Mix"] {
            let tile = albumTile(album)
            waitFor(tile, "album tile “\(album)”", timeout: 10)
            tile.click()
            waitFor(app.buttons["detail.play"], "album detail for “\(album)”")
            waitUntil("the window title shows “\(album)”") { self.mainWindowTitle.hasPrefix(album) }
            goBack()
            waitFor(element("albums.grid"), "the grid after going back from “\(album)”")
        }
        assertAlive()
    }

    /// Artist detail: its songs and its album strip; a strip tile pushes the album, Back returns to the artist.
    func testArtistDetailShowsAlbumsAndOpensAnAlbum() {
        show(.artists)
        select("Glass Harbor", in: "artists.list")
        waitFor(app.buttons["detail.play"], "artist detail")
        let tidal = albumTile("Tidal")
        waitFor(tidal, "the artist's album “Tidal”")
        tidal.click()
        waitUntil("the Tidal album detail") { self.mainWindowTitle.hasPrefix("Tidal") }
        goBack()
        waitFor(element("artists.list"), "the artist list after going back")
        assertAlive()
    }

    /// Genres: "Cactus Flower" (tagged "Jazz;Latin") is listed under both genres.
    func testGenreDetailListsMultiGenreSongUnderEachGenre() {
        show(.genres)
        for genre in ["Jazz", "Latin"] {
            select(genre, in: "genres.list")
            waitFor(app.buttons["detail.play"], "genre detail for \(genre)")
            waitFor(detailTable.item("Cactus Flower"), "Cactus Flower under \(genre)")
        }
        assertAlive()
    }

    /// Folders: four levels down (folders before songs), then back up one level at a time.
    func testFoldersDrillDownAndBackOneLevelAtATime() {
        show(.folders)
        let table = element("folders.table")
        open(element("folders.roots").staticTexts.firstMatch, expecting: table.item("Mira Solano"))
        open(table.item("Mira Solano"), expecting: table.item("Desert Bloom"))
        open(table.item("Desert Bloom"), expecting: table.item("Disc 1"))
        XCTAssertLessThan(table.item("Disc 1").midY, table.item("Disc 2").midY, "folders are listed in order")
        open(table.item("Disc 1"), expecting: table.item("Mirage"))
        for parent in ["Disc 1", "Desert Bloom", "Mira Solano"] {
            goBack()
            waitFor(table.item(parent), "“\(parent)” after going back")
        }
        assertAlive()
    }

    // MARK: Sorting and search

    /// Clicking the Title header reverses the order; clicking it again restores ascending.
    func testTitleColumnHeaderSortsBothWays() {
        show(.songs)
        let table = element("songs.table")
        let header = table.buttons["Title"].firstMatch
        waitFor(header, "the Title column header")
        XCTAssertTrue(isNearTop(table.item("Afterglow"), in: table), "ascending by title at first")
        clickHeader(header)
        waitUntil("descending order (“voice memo 2024-03-02” first)") {
            self.isNearTop(table.item("voice memo 2024-03-02"), in: table)
        }
        clickHeader(header)
        waitUntil("ascending order again (“Afterglow” first)") { self.isNearTop(table.item("Afterglow"), in: table) }
    }

    /// P0 regression (2026-12-27): re-sorting from a column header in the other header-sortable tables (artist and
    /// genre detail, a folder) reverses their rows without crashing. Reversing many visible rows used to make
    /// AppKit's automatic row heights enumerate past the end (`NSTableRowData`, range {23, -2}).
    func testDetailAndFolderTablesResortFromTheirHeaders() {
        show(.genres)
        select("Jazz", in: "genres.list")
        waitFor(app.buttons["detail.play"], "genre detail")
        resortTwice(detailTable, header: "Title", row: "Mirage")
        show(.artists)
        select("Aurora Fields", in: "artists.list")
        waitFor(app.buttons["detail.play"], "artist detail")
        resortTwice(detailTable, header: "Title", row: "Snowfield")
        show(.folders)
        let folders = element("folders.table")
        open(element("folders.roots").staticTexts.firstMatch, expecting: folders.item("Mira Solano"))
        resortTwice(folders, header: "Name", row: "Mira Solano")
        assertAlive("after re-sorting the detail and folder tables")
    }

    /// The artist and genre lists re-sort from the toolbar's Sort menu (the same move-diff path as the tables).
    func testArtistAndGenreListsResortFromTheSortMenu() {
        for (section, first, last) in [(LibrarySection.artists, "Aurora Fields", "Zoë Laurent"), (.genres, "Ambient", "Pop")] {
            show(section)
            let list = element(section.identifier)
            waitFor(list.item(first), "\(first) in \(section)")
            for order in ["Descending", "Ascending"] {
                let sortMenu = mainWindow.toolbars.descendants(matching: .any)
                    .matching(NSPredicate(format: "label == 'Sort' OR title == 'Sort'")).firstMatch
                waitFor(sortMenu, "the Sort menu")
                sortMenu.click()
                let item = app.menuItems[order]
                waitFor(item, order)
                item.click()
                let top = order == "Descending" ? last : first
                waitUntil("\(top) first in \(section) (\(order))") { self.isNearTop(list.item(top), in: list) }
            }
        }
        assertAlive("after re-sorting the lists")
    }

    /// Search ignores case and accents in every searchable section, and clearing it restores the list.
    func testSearchIgnoresCaseAndAccentsInEachSection() {
        let cases: [(LibrarySection, query: String, finds: String, hides: String)] = [
            (.albums, "DESERT", "Desert Bloom", "Tidal"),
            (.artists, "zoe", "Zoë Laurent", "Night Owls"),
            (.genres, "latin", "Latin", "Ambient"),
        ]
        for (section, query, finds, hides) in cases {
            show(section)
            app.typeKey("f", modifierFlags: .command)
            app.typeText(query)
            let container = element(section.identifier)
            waitFor(container.item(finds), "“\(finds)” for “\(query)” in \(section)")
            waitForDisappearance(container.item(hides), "“\(hides)” for “\(query)” in \(section)")
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) // clears the field
            waitFor(container.item(hides), "“\(hides)” after clearing the search in \(section)")
        }
    }

    // MARK: Window

    /// Full screen in and out (⌃⌘F) with the inspector and sidebar toggled in between.
    func testFullScreenInAndOutWithSidebarAndInspectorToggles() {
        play("Morning Light")
        showInspector(.queue)
        let windowed = mainWindow.frame
        menu("View", "Enter Full Screen")
        waitUntil("full screen", timeout: 10) { self.mainWindow.frame.height > windowed.height }
        for section in [LibrarySection.albums, .artists] {
            show(section)
            app.typeKey("s", modifierFlags: [.command, .control]) // sidebar
            app.typeKey("u", modifierFlags: [.command, .option]) // inspector (Queue)
        }
        menu("View", "Exit Full Screen")
        waitUntil("back to the window size", timeout: 10) { self.mainWindow.frame.size == windowed.size }
        show(.songs)
        assertAlive("after leaving full screen")
    }

    // MARK: Helpers

    private var mainWindowTitle: String { mainWindow.title }

    /// Table header buttons report themselves as not hittable; click their centre.
    private func clickHeader(_ header: XCUIElement) {
        header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }

    /// The song table of the current detail page (artist or genre).
    private var detailTable: XCUIElement { mainWindow.outlines.matching(NSPredicate(format: "identifier ENDSWITH '.table'")).firstMatch }

    private func albumTile(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "album.tile").matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    private func select(_ title: String, in identifier: String) {
        let row = app.item(title, in: identifier)
        waitFor(row, "“\(title)” in \(identifier)")
        row.click()
    }

    /// Opens a list/table row (double-click, falling back to select + Return) and waits for `result`.
    private func open(_ row: XCUIElement, expecting result: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(row.waitForExistence(timeout: 5), "row to open", file: file, line: line)
        row.doubleClick()
        if !result.waitForExistence(timeout: 5), row.exists {
            row.click()
            app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        }
        XCTAssertTrue(result.waitForExistence(timeout: 5), "opened folder", file: file, line: line)
    }

    /// Clicks a column header twice (reverse, then back), checking the table still lists `row` each time.
    private func resortTwice(_ table: XCUIElement, header title: String, row: String, file: StaticString = #filePath, line: UInt = #line) {
        let header = table.buttons[title].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5), "the \(title) header", file: file, line: line)
        for _ in 0..<2 {
            clickHeader(header)
            XCTAssertTrue(table.item(row).waitForExistence(timeout: 5), "“\(row)” after re-sorting", file: file, line: line)
            assertAlive("after clicking the \(title) header", file: file, line: line)
        }
    }

    /// Whether `row` is among the first rows (within ~2 rows of the table's top).
    private func isNearTop(_ row: XCUIElement, in table: XCUIElement) -> Bool {
        row.exists && row.frame.minY - table.frame.minY < 100
    }
}
