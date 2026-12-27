import AppKit
import XCTest

/// Stability regression suite: drives every part of the UI hard enough to surface layout loops
/// (NSHostingView / split-view min-size feedback → AppKit "more Update Constraints passes than views"),
/// missing-environment assertions, and actor-isolation traps. Each test is focused on one area so a
/// crash pinpoints the action; every test ends by checking the app is still running.
///
/// Runs against the fixture library (`scripts/make-fixtures.sh`).
@MainActor
final class StabilityTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
        app = UITest.makeApp()
        app.launch()
    }

    override func tearDown() async throws {
        app.terminate()
    }

    // MARK: Navigation

    func testCyclingSidebarSections() {
        waitForLibrary()
        for _ in 0..<3 {
            for section in Section.allCases {
                show(section)
            }
        }
        assertAlive()
    }

    func testAlbumTilesOpenDetailAndGoBack() {
        waitForLibrary()
        show(.albums)
        for album in ["Desert Bloom", "Northern Lights", "Desert Bloom", "Northern Lights"] {
            let tile = albumTile(album)
            XCTAssertTrue(tile.waitForExistence(timeout: 10), "album tile “\(album)”")
            tile.click()
            XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 5), "album detail for “\(album)”")
            goBack()
            XCTAssertTrue(element("albums.grid").waitForExistence(timeout: 5), "back to the grid")
        }
        assertAlive()
    }

    func testSelectingArtistsAndGenres() {
        waitForLibrary()
        show(.artists)
        for name in ["Aurora Fields", "Glass Harbor", "Mira Solano", "Night Owls", "Aurora Fields"] {
            selectRow(name, in: "artists.list")
            XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 5), "artist detail for “\(name)”")
        }
        arrowThroughList("artists.list")
        show(.genres)
        for name in ["Jazz", "Ambient", "Electronic", "Indie Rock", "Jazz"] {
            selectRow(name, in: "genres.list")
            XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 5), "genre detail for “\(name)”")
        }
        arrowThroughList("genres.list")
        assertAlive()
    }

    func testFoldersDrillDownAndBack() {
        waitForLibrary()
        show(.folders)
        let roots = element("folders.roots")
        let table = element("folders.table")
        open(roots.staticTexts.firstMatch, expecting: item("Mira Solano", in: table), "folder contents")
        // Regression: a folder pushed on top of another folder used to show an empty table.
        open(item("Mira Solano", in: table), expecting: item("Desert Bloom", in: table), "Mira Solano folder")
        open(item("Desert Bloom", in: table), expecting: item("Disc 1", in: table), "Desert Bloom folder")
        open(item("Disc 1", in: table), expecting: item("Mirage", in: table), "songs in Disc 1")
        for _ in 0..<4 { goBack() }
        XCTAssertTrue(roots.waitForExistence(timeout: 5), "back at the folder roots")
        assertAlive()
    }

    func testSearchTypingAndClearingInEveryView() {
        waitForLibrary()
        for section in Section.allCases {
            show(section)
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5), "search field in \(section)")
            field.click()
            field.typeText("a")
            field.typeText("ur")
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            field.typeText("zzzz") // no results
            field.typeKey("a", modifierFlags: .command)
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            field.typeText("e")
            field.typeKey("a", modifierFlags: .command)
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        }
        assertAlive()
    }

    /// Regression: at the minimum window width with the inspector shown, the Artists/Genres master–detail
    /// content's minimum width exceeded the space left by the sidebar and inspector, and the split view
    /// re-laid out until AppKit threw ("more Update Constraints in Window passes than there are views").
    func testArtistsAndGenresAtMinimumWidthWithInspector() {
        waitForLibrary()
        resizeToMinimum()
        showInspector(.queue)
        for _ in 0..<2 {
            show(.artists)
            selectRow("Mira Solano", in: "artists.list")
            show(.genres)
            selectRow("Jazz", in: "genres.list")
        }
        for tab in [Tab.lyrics, .loops, .queue] {
            showInspector(tab)
            show(.artists)
            show(.genres)
        }
        assertAlive()
    }

    /// Regression: the inspector vanished when a route (album detail, folder) was pushed in the NavigationStack.
    func testInspectorStaysAcrossPushedRoutes() {
        waitForLibrary()
        showInspector(.queue)
        let tabs = element("inspector.tabs")
        show(.albums)
        let tile = albumTile("Desert Bloom")
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.click()
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 5), "album detail")
        XCTAssertTrue(tabs.waitForExistence(timeout: 5), "inspector still shown on album detail")
        goBack()
        show(.folders)
        open(element("folders.roots").staticTexts.firstMatch, expecting: item("Mira Solano", in: "folders.table"), "folder contents")
        XCTAssertTrue(tabs.waitForExistence(timeout: 5), "inspector still shown in a folder")
        showInspector(.lyrics)
        goBack()
        XCTAssertTrue(tabs.waitForExistence(timeout: 5), "inspector still shown after going back")
        assertAlive()
    }

    func testContextMenus() {
        play("Morning Light")
        showInspector(.queue)
        // Song rows.
        show(.songs)
        openAndDismissContextMenu(on: item("Afterglow", in: "songs.table"))
        // Queue rows.
        let queueRow = item("Morning Light", in: "queue.list") // the current item, scrolled into view
        if queueRow.waitForExistence(timeout: 5), queueRow.isHittable { openAndDismissContextMenu(on: queueRow) }
        // Player bar (current song).
        openAndDismissContextMenu(on: element("player.title"))
        // Album tiles.
        show(.albums)
        let tile = albumTile("Desert Bloom")
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        openAndDismissContextMenu(on: tile)
        // Artist / genre rows.
        show(.artists)
        openAndDismissContextMenu(on: item("Glass Harbor", in: "artists.list"))
        show(.genres)
        openAndDismissContextMenu(on: item("Jazz", in: "genres.list"))
        // Sidebar section row.
        openAndDismissContextMenu(on: item("Songs", in: sidebar), expectMenu: false)
        assertAlive()
    }

    // MARK: Inspector

    func testInspectorTabsAndToggling() {
        play("Morning Light") // has synced lyrics
        let tabs = element("inspector.tabs")
        showInspector(.queue)
        for tab in ["Queue", "Lyrics", "Loops", "Lyrics", "Queue", "Loops"] {
            let button = tabs.radioButtons[tab].exists ? tabs.radioButtons[tab] : tabs.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "inspector tab \(tab)")
            button.click()
        }
        // Keyboard and player-bar toggles, including hiding and re-showing the inspector.
        for key in ["u", "u", "l", "l", "o", "o", "u", "l", "o"] {
            app.typeKey(key, modifierFlags: [.command, .option])
        }
        for identifier in ["player.queue", "player.queue", "player.lyrics", "player.loops", "player.loops", "player.queue"] {
            app.buttons[identifier].click()
        }
        assertAlive()
    }

    func testLyricsFollowPlaybackWhileSkipping() {
        play("Morning Light")
        showInspector(.lyrics)
        XCTAssertTrue(element("lyrics.view").waitForExistence(timeout: 5))
        for _ in 0..<6 { app.typeKey(.rightArrow, modifierFlags: [.command, .option]) } // skip forward 10 s
        for _ in 0..<6 { app.typeKey(.leftArrow, modifierFlags: [.command, .option]) }
        app.typeKey(.rightArrow, modifierFlags: .command) // next song (plain lyrics / none)
        app.typeKey(.leftArrow, modifierFlags: .command)
        assertAlive()
    }

    func testAddingLoopsInLoopsPanel() {
        play("Morning Light")
        showInspector(.loops)
        let add = element("loops.add")
        XCTAssertTrue(add.waitForExistence(timeout: 5), "Add Loop button")
        add.click()
        XCTAssertTrue(element("loops.row.0").waitForExistence(timeout: 5), "first loop row")
        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        add.click()
        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        add.click()
        XCTAssertTrue(element("loops.row.1").waitForExistence(timeout: 5), "second loop row")
        // Mark a loop with the keyboard too (⌥⌘[ … ⌥⌘]).
        app.typeKey("[", modifierFlags: [.command, .option])
        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        app.typeKey("]", modifierFlags: [.command, .option])
        // Switch songs while loops exist, then come back.
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeKey(.leftArrow, modifierFlags: .command)
        assertAlive()
    }

    func testLoopEditorSteppersDeleteAndUndo() {
        play("Morning Light")
        showInspector(.loops)
        let add = element("loops.add")
        XCTAssertTrue(add.waitForExistence(timeout: 5), "Add Loop button")
        add.click()
        let row = element("loops.row.0")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "first loop row")
        let delete = element("loops.editor.delete")
        if !delete.waitForExistence(timeout: 3) { row.click() }
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "loop editor")
        for field in ["loops.editor.start", "loops.editor.end", "loops.editor.plays", "loops.editor.pause"] {
            let increment = element("\(field).increment")
            let decrement = element("\(field).decrement")
            guard increment.exists else { continue }
            for _ in 0..<3 { increment.click() }
            if decrement.exists { decrement.click() }
        }
        resizeToMinimum() // editor at the narrowest inspector
        dragCorner(by: CGVector(dx: 250, dy: 0))
        delete.click()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row)
        waitForExpectations(timeout: 5)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "⌘Z restores the deleted loop")
        app.typeKey("z", modifierFlags: [.command, .shift])
        app.typeKey("z", modifierFlags: .command)
        assertAlive()
    }

    // MARK: Playback

    func testRapidNextPreviousAndSpace() {
        play("Morning Light")
        for _ in 0..<15 { app.typeKey(.rightArrow, modifierFlags: .command) }
        for _ in 0..<15 { app.typeKey(.leftArrow, modifierFlags: .command) }
        for _ in 0..<8 { app.typeKey(" ", modifierFlags: []) }
        for _ in 0..<5 {
            app.buttons["player.next"].click()
            app.buttons["player.previous"].click()
            app.buttons["player.playPause"].click()
        }
        assertAlive()
    }

    func testSeekingRepeatAndShuffle() {
        play("Polar Drift")
        let seek = app.sliders["player.seek"]
        XCTAssertTrue(seek.waitForExistence(timeout: 5), "seek slider")
        for position in [0.1, 0.9, 0.5, 0.0, 0.75, 0.99] {
            seek.adjust(toNormalizedSliderPosition: position)
        }
        for _ in 0..<7 { app.buttons["player.repeat"].click() }
        for _ in 0..<5 { app.buttons["player.shuffle"].click() }
        let volume = app.sliders["player.volume"]
        if volume.exists {
            for position in [0.0, 1.0, 0.4] { volume.adjust(toNormalizedSliderPosition: position) }
        }
        assertAlive()
    }

    func testSpeedPopoverAndSleepTimer() {
        play("Glacier Song")
        let speed = app.buttons["player.speed"]
        XCTAssertTrue(speed.waitForExistence(timeout: 5), "speed button")
        speed.click()
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "speed popover")
        if let slider = app.popovers.firstMatch.sliders.allElementsBoundByIndex.first {
            slider.adjust(toNormalizedSliderPosition: 0.8)
            slider.adjust(toNormalizedSliderPosition: 0.2)
        }
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        // Controls › Sleep Timer › 15 minutes, then the chip's popover and the custom-duration sheet.
        selectMenuItem("Controls", submenu: "Sleep Timer", item: "15 minutes")
        let chip = app.buttons["player.sleepTimer"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "sleep timer chip")
        chip.click()
        let change = app.popovers.buttons["Change…"]
        XCTAssertTrue(change.waitForExistence(timeout: 5), "sleep timer popover")
        change.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5), "sleep timer sheet")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        // Turn it off from the chip's popover; the chip goes away.
        chip.click()
        let turnOff = app.popovers.buttons["Turn Off"]
        XCTAssertTrue(turnOff.waitForExistence(timeout: 5), "Turn Off in the sleep timer popover")
        turnOff.click()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: chip)
        waitForExpectations(timeout: 5)
        assertAlive()
    }

    // MARK: Windows, sheets, playlists

    func testGetInfoSheetOnPlayingSong() {
        play("Paper Boats")
        for _ in 0..<3 {
            app.typeKey("i", modifierFlags: .command)
            XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5), "Get Info sheet")
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            let gone = NSPredicate(format: "exists == false")
            expectation(for: gone, evaluatedWith: app.sheets.firstMatch)
            waitForExpectations(timeout: 5)
            app.typeKey(.rightArrow, modifierFlags: .command)
        }
        assertAlive()
    }

    func testNewPlaylistAndRename() {
        waitForLibrary()
        app.typeKey("n", modifierFlags: .command)
        app.typeText("Road Trip\r")
        let row = item("Road Trip", in: sidebar)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "new playlist in the sidebar")
        row.rightClick()
        let rename = app.menuItems["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Night Drive\r")
        let renamed = item("Night Drive", in: sidebar)
        XCTAssertTrue(renamed.waitForExistence(timeout: 5), "renamed playlist")
        renamed.click()
        show(.songs)
        assertAlive()
    }

    func testEqualizerAndSettingsWindows() {
        waitForLibrary()
        app.typeKey("e", modifierFlags: [.command, .option])
        let enabled = element("equalizer.enabled")
        XCTAssertTrue(enabled.waitForExistence(timeout: 5), "Equalizer window")
        enabled.click()
        enabled.click()
        app.typeKey("w", modifierFlags: .command)

        app.typeKey(",", modifierFlags: .command)
        for tab in ["Library", "General", "Library", "General"] {
            let button = app.toolbars.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Settings tab \(tab)")
            button.click()
        }
        app.typeKey("w", modifierFlags: .command)
        assertAlive()
    }

    // MARK: Window resizing (layout loops)

    /// Minimum size, very wide, and back, in every section with the inspector shown.
    func testResizingWindowInEverySectionWithInspector() {
        play("Morning Light")
        showInspector(.queue)
        for section in Section.allCases {
            show(section)
            resizeCycle(label: "\(section) + inspector")
        }
        assertAlive()
    }

    /// The same without the inspector.
    func testResizingWindowInEverySectionWithoutInspector() {
        waitForLibrary()
        hideInspector()
        for section in Section.allCases {
            show(section)
            resizeCycle(label: "\(section)")
        }
        assertAlive()
    }

    /// Narrow window with each inspector tab, then toggling the inspector and sidebar while narrow.
    func testNarrowWindowWithEachInspectorTabAndSidebarToggle() {
        play("Morning Light")
        resizeToMinimum()
        for tab in [Tab.queue, .lyrics, .loops] {
            showInspector(tab)
            if tab == .loops, element("loops.add").waitForExistence(timeout: 3) { element("loops.add").click() }
            for section in [Section.albums, .artists, .genres, .songs] {
                show(section)
            }
            dragCorner(by: CGVector(dx: 300, dy: 0))
            resizeToMinimum()
        }
        for _ in 0..<3 {
            app.typeKey("s", modifierFlags: [.command, .control]) // toggle sidebar
            app.typeKey("u", modifierFlags: [.command, .option]) // toggle inspector
        }
        resizeToWide()
        resizeToMinimum()
        assertAlive()
    }

    /// Album detail and artist/genre details at the minimum width (wide headers, tables, album strips).
    func testDetailViewsAtMinimumWidth() {
        play("Mirage")
        showInspector(.queue)
        resizeToMinimum()
        show(.albums)
        let tile = albumTile("Desert Bloom")
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.click()
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 5))
        resizeToWide()
        resizeToMinimum()
        goBack()
        show(.artists)
        selectRow("Mira Solano", in: "artists.list")
        resizeToWide()
        resizeToMinimum()
        show(.genres)
        selectRow("Jazz", in: "genres.list")
        resizeToWide()
        resizeToMinimum()
        assertAlive()
    }

    // MARK: - Helpers

    private enum Section: String, CaseIterable, CustomStringConvertible {
        case songs, artists, albums, genres, folders
        var description: String { rawValue }

        var key: String {
            switch self {
            case .songs: "1"
            case .artists: "2"
            case .albums: "3"
            case .genres: "4"
            case .folders: "5"
            }
        }

        var identifier: String {
            switch self {
            case .songs: "songs.table"
            case .artists: "artists.list"
            case .albums: "albums.grid"
            case .genres: "genres.list"
            case .folders: "folders.roots"
            }
        }
    }

    private enum Tab: String { case queue, lyrics, loops }

    private func element(_ identifier: String) -> XCUIElement { app.element(identifier) }
    private func item(_ title: String, in identifier: String) -> XCUIElement { app.item(title, in: identifier) }
    private func item(_ title: String, in container: XCUIElement) -> XCUIElement { container.item(title) }
    private var sidebar: XCUIElement { app.sidebar }

    private var mainWindow: XCUIElement {
        // The main window hosts the player bar; Settings/Equalizer don't.
        app.windows.containing(.any, identifier: "player.bar").firstMatch
    }

    private func waitForLibrary() {
        // First song by title, so it's on screen at any window height.
        XCTAssertTrue(app.songRow("Afterglow", timeout: 20).waitForExistence(timeout: 15), "the fixture library loads")
    }

    private func show(_ section: Section) {
        app.typeKey(section.key, modifierFlags: .command)
        let shown = element(section.identifier).waitForExistence(timeout: 10)
        XCTAssertNotEqual(app.state, .notRunning, "the app crashed showing \(section)")
        XCTAssertTrue(shown, "\(section) view")
    }

    private func play(_ title: String) {
        waitForLibrary()
        show(.songs)
        let row = app.songRow(title)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "song “\(title)”")
        row.doubleClick()
        XCTAssertTrue(element("player.title").waitForExistence(timeout: 5), "now playing")
    }

    private func albumTile(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "album.tile")
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    /// Opens a list/table row (double-click, falling back to select + Return) and waits for `result`.
    private func open(_ row: XCUIElement, expecting result: XCUIElement, _ what: String) {
        XCTAssertTrue(row.waitForExistence(timeout: 5), "row to open for \(what)")
        row.doubleClick()
        if !result.waitForExistence(timeout: 5), row.exists {
            row.click()
            app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        }
        XCTAssertNotEqual(app.state, .notRunning, "the app crashed opening \(what)")
        XCTAssertTrue(result.waitForExistence(timeout: 5), what)
    }

    /// First row of a List/Table (SwiftUI exposes them as outline rows or table rows).
    private func firstRow(in container: XCUIElement) -> XCUIElement {
        for type in [XCUIElement.ElementType.outlineRow, .tableRow, .cell] {
            let row = container.descendants(matching: type).firstMatch
            if row.waitForExistence(timeout: 2) { return row }
        }
        return container.descendants(matching: .cell).firstMatch
    }

    private func selectRow(_ title: String, in identifier: String) {
        let row = item(title, in: identifier)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "“\(title)” in \(identifier)")
        row.click()
    }

    private func arrowThroughList(_ identifier: String) {
        // Clicked at the row's centre, as a user does: XCUITest reports these list rows themselves as not hittable
        // (their cells are), though a click at a row's centre selects it (checked with a probe).
        firstRow(in: element(identifier)).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        for _ in 0..<6 { app.typeKey(.downArrow, modifierFlags: []) }
        for _ in 0..<6 { app.typeKey(.upArrow, modifierFlags: []) }
    }

    private func goBack() {
        let back = app.toolbars.buttons["Back"].firstMatch
        if back.exists, back.isEnabled { back.click() } else { app.typeKey("[", modifierFlags: .command) }
    }

    private func showInspector(_ tab: Tab) {
        let identifier = "player.\(tab.rawValue)"
        let toggle = app.buttons[identifier]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), identifier)
        if !toggle.isSelected { toggle.click() }
        XCTAssertTrue(element("inspector.tabs").waitForExistence(timeout: 5), "inspector shown")
    }

    private func hideInspector() {
        let tabs = element("inspector.tabs")
        guard tabs.waitForExistence(timeout: 2) else { return }
        for tab in ["queue", "lyrics", "loops"] where app.buttons["player.\(tab)"].isSelected {
            app.buttons["player.\(tab)"].click()
        }
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: tabs)
        waitForExpectations(timeout: 5)
    }

    private func selectMenuItem(_ menu: String, submenu: String, item: String) {
        app.menuBars.menuBarItems[menu].click()
        let sub = app.menuBars.menuItems[submenu]
        XCTAssertTrue(sub.waitForExistence(timeout: 5), "menu item \(submenu)")
        sub.hover()
        let target = sub.menuItems[item]
        XCTAssertTrue(target.waitForExistence(timeout: 5), "menu item \(item)")
        target.click()
    }

    private func openAndDismissContextMenu(on element: XCUIElement, expectMenu: Bool = true) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "context-menu target")
        element.rightClick()
        if expectMenu {
            XCTAssertTrue(app.menus.firstMatch.waitForExistence(timeout: 5), "context menu")
        }
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        assertAlive("after context menu")
    }

    /// Drags the main window's bottom-right corner by `delta` points.
    /// Drags the window's bottom-right corner by `delta`, clamped to `safeScreenArea`.
    private func dragCorner(by delta: CGVector) {
        let window = mainWindow
        XCTAssertTrue(window.waitForExistence(timeout: 5), "main window")
        let frame = window.frame
        let start = CGPoint(x: frame.maxX - 2, y: frame.maxY - 2)
        let area = safeScreenArea
        let end = CGPoint(x: min(max(start.x + delta.dx, area.minX), area.maxX), y: min(max(start.y + delta.dy, area.minY), area.maxY))
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: end.x - start.x, dy: end.y - start.y)),
                     withVelocity: XCUIGestureVelocity(1500), thenHoldForDuration: 0.1)
    }

    /// The primary screen's usable area in XCUITest coordinates (origin top-left), inset so a drag never reaches a
    /// screen edge or corner. Corners can be hot corners: by default the bottom-right one opens Quick Note, which takes
    /// focus, and then later keystrokes and clicks miss the app (seen on a 1512 × 982 pt screen, where "wide" filled it).
    private var safeScreenArea: CGRect {
        guard let screen = NSScreen.screens.first else { return .infinite }
        let visible = screen.visibleFrame
        let top = screen.frame.height - visible.maxY
        return CGRect(x: visible.minX, y: top, width: visible.width, height: visible.height).insetBy(dx: 24, dy: 24)
    }

    private func resizeToMinimum() {
        // Overshoot the minimum size (900 × 560 content) a little; AppKit clamps.
        let frame = mainWindow.frame
        dragCorner(by: CGVector(dx: 850 - frame.width, dy: 550 - frame.height))
    }

    private func resizeToWide() {
        // Move the window to the top-left corner of the screen first so it can grow, then drag far out (clamped to
        // the safe area).
        let window = mainWindow
        let frame = window.frame
        let titleBar = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 6))
        titleBar.press(forDuration: 0.1, thenDragTo: titleBar.withOffset(CGVector(dx: -frame.minX, dy: 40 - frame.minY)),
                       withVelocity: XCUIGestureVelocity(3000), thenHoldForDuration: 0.1)
        dragCorner(by: CGVector(dx: 2000, dy: 1200))
    }

    /// Minimum → wide → narrow-ish → minimum, checking the app survives each step.
    private func resizeCycle(label: String) {
        resizeToMinimum()
        assertAlive(label + " at minimum")
        resizeToWide()
        assertAlive(label + " wide")
        resizeToMinimum()
        dragCorner(by: CGVector(dx: 120, dy: 40))
        dragCorner(by: CGVector(dx: -60, dy: 0))
        dragCorner(by: CGVector(dx: 200, dy: 0))
        assertAlive(label + " narrow")
    }

    private func assertAlive(_ context: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotEqual(app.state, .notRunning, "the app crashed \(context)", file: file, line: line)
        XCTAssertEqual(app.state, .runningForeground, "the app lost focus \(context)", file: file, line: line)
        XCTAssertTrue(mainWindow.exists, "main window gone \(context)", file: file, line: line)
    }
}
