import XCTest

/// UI polish audit (docs/design/ui-polish.md): a screenshot of every screen and state, in light and dark mode, at
/// the typical launch size, the minimum size, a large size and in full screen. Screenshots are kept attachments named
/// `audit-<appearance>-<size>-NN-<state>`; export them with `xcresulttool export attachments`, then delete the result
/// bundle (it also holds a screen recording).
///
/// Not a behavior test: a missing element is recorded and the tour goes on, so one run yields as many screenshots as
/// possible. Only the app's own windows, sheets and popovers are captured, never the whole screen (menus have no
/// usable frame of their own, so they're left out).
class UIAuditTourTests: CoverageTestCase {
    var appearance: String { "light" }

    override func setUp() {
        continueAfterFailure = true
        super.setUp()
    }

    override func makeApp() -> XCUIApplication {
        let app = super.makeApp()
        // Forced either way (a DEBUG hook): the Mac's own appearance must not decide, and -AppleInterfaceStyle can't
        // turn a dark Mac light.
        app.launchArguments += ["-SMPAppearance", appearance]
        return app
    }

    func testTypicalSize() {
        size = "typical"
        mainScreens()
        searchStates()
        playlists()
    }

    /// The inspector, player-bar popovers and sheets, Get Info, and the other windows (a separate test, so a
    /// failure in one half doesn't cost the other half's shots).
    func testTypicalSizeDetails() {
        size = "typical"
        shotNumber = 20
        inspector()
        playerBar()
        getInfo()
        windows()
    }

    func testMinimumSize() {
        size = "minimum"
        resizeToMinimum()
        mainScreens()
    }

    func testLargeSize() {
        size = "large"
        resizeToLarge()
        mainScreens()
    }

    func testFullScreenAndCollapsedPanels() {
        size = "typical"
        play("Morning Light")
        // There's no View › Hide Sidebar (punch list #13): use the toolbar's sidebar button.
        let sidebarToggle = app.toolbars.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Sidebar")).firstMatch
        if found(sidebarToggle, "the toolbar's sidebar button") {
            sidebarToggle.click()
            sleep(1)
            snap("sidebar-collapsed")
            sidebarToggle.click()
        }
        app.buttons["player.queue"].click() // the inspector's toggle
        waitForDisappearance(element("inspector.tabs"), "the inspector") // not mid-animation
        sleep(1)
        snap("inspector-hidden")
        app.buttons["player.queue"].click()
        size = "fullscreen"
        menu("View", "Enter Full Screen")
        sleep(2) // the full-screen animation
        snap("songs")
        show(.albums)
        snap("albums")
        menu("View", "Exit Full Screen")
        sleep(2)
    }

    // MARK: Tours

    private var size = "typical"
    private var shotNumber = 0

    /// The library sections and detail pages, idle and playing.
    private func mainScreens() {
        show(.songs)
        snap("songs-idle")
        play("Morning Light")
        snap("songs-playing")
        show(.albums)
        snap("albums")
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile")
            .matching(NSPredicate(format: "label == %@", "Desert Bloom")).firstMatch
        if found(tile, "Desert Bloom tile") {
            tile.click()
            if found(app.buttons["detail.play"], "album page") { snap("album-detail") }
            goBack()
        }
        show(.artists)
        select("Glass Harbor", in: "artists.list")
        snap("artist-detail")
        show(.genres)
        select("Jazz", in: "genres.list")
        snap("genre-detail")
        show(.folders)
        snap("folders")
        let root = element("folders.roots").staticTexts.firstMatch
        if found(root, "the library folder") { root.doubleClick() }
        let table = element("folders.table")
        for name in ["Mira Solano", "Desert Bloom", "Disc 2"] {
            let row = table.item(name)
            guard found(row, "folder \(name)") else { break }
            row.doubleClick()
        }
        snap("folders-nested")
    }

    private func searchStates() {
        show(.songs)
        app.typeKey("f", modifierFlags: .command)
        app.typeText("ete")
        if found(element("songs.table").item("Été Indien"), "search result") { snap("search-results") }
        app.typeKey("a", modifierFlags: .command)
        app.typeText("zzzz")
        sleep(1)
        snap("search-no-results")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    private func playlists() {
        app.typeKey("n", modifierFlags: .command)
        sleep(1)
        snap("playlist-renaming")
        app.typeText("Audit\r")
        if found(app.sidebar.item("Audit"), "the new playlist") { snap("playlist-empty") }
        for title in ["Afterglow", "Boardwalk", "Cactus Flower"] {
            show(.songs)
            let row = app.songRow(title)
            guard found(row, title) else { continue }
            row.rightClick()
            let submenu = app.contextMenuItem("Add to Playlist")
            guard found(submenu, "Add to Playlist") else { continue }
            submenu.hover()
            let item = submenu.menuItems["Audit"]
            if found(item, "Audit in Add to Playlist") { item.click() }
        }
        app.sidebar.item("Audit").click()
        if found(element("playlist.table"), "playlist with songs") { snap("playlist-songs") }
        app.sidebar.item("Audit").rightClick()
        let delete = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Delete")).firstMatch
        if found(delete, "Delete Playlist") {
            delete.click()
            sleep(1)
            snap("playlist-delete-confirmation")
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        }
    }

    private func inspector() {
        play("Morning Light") // has synced lyrics
        showInspector(.queue)
        snap("queue")
        let showAll = element("queue.showAll")
        if found(showAll, "the queue list toggle") {
            showAll.click()
            snap("queues-list")
            showAll.click()
        }
        showInspector(.lyrics)
        app.typeKey(.rightArrow, modifierFlags: [.command, .option]) // +10 s, so a line is highlighted
        sleep(1)
        snap("lyrics-synced")
        play("Afterglow") // no lyrics
        showInspector(.lyrics)
        snap("lyrics-none")
        showInspector(.loops)
        snap("loops-empty")
        let add = element("loops.add")
        if found(add, "Add Loop") {
            add.click()
            sleep(1) // the empty-state hint fades out
            snap("loops-one")
        }
        showInspector(.queue)
        menu("Controls", "Queues", "New Queue")
        snap("queue-empty")
    }

    private func playerBar() {
        play("Morning Light")
        snap("player-bar", element("player.bar"))
        let speed = app.buttons["player.speed"]
        if found(speed, "speed button") {
            speed.click()
            if found(app.popovers.firstMatch, "speed popover") { snap("speed-popover") }
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        }
        menu("Controls", "Sleep Timer", "Custom…")
        if found(app.sheets.firstMatch, "sleep timer sheet") { snap("sleep-timer-sheet", app.sheets.firstMatch) }
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        menu("Controls", "Sleep Timer", "15 minutes")
        let chip = app.buttons["player.sleepTimer"]
        if found(chip, "sleep timer chip") {
            snap("player-bar-sleep-timer", element("player.bar"))
            chip.click()
            if found(app.popovers.firstMatch, "sleep timer popover") { snap("sleep-timer-popover") }
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        }
        menu("Controls", "Sleep Timer", "Off")
    }

    private func getInfo() {
        app.typeKey("i", modifierFlags: .command) // the playing song
        let sheet = app.sheets.firstMatch
        guard found(sheet, "Get Info") else { return }
        for tab in ["Details", "Artwork", "Lyrics", "File"] {
            let button = sheet.radioButtons[tab].exists ? sheet.radioButtons[tab] : sheet.buttons[tab]
            if found(button, "Get Info tab \(tab)") { button.click() }
            snap("get-info-\(tab.lowercased())", sheet)
        }
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    private func windows() {
        app.typeKey("e", modifierFlags: [.command, .option])
        if found(element("equalizer.enabled"), "Equalizer") {
            snap("equalizer", app.windows.containing(.any, identifier: "equalizer.enabled").firstMatch)
            app.typeKey("w", modifierFlags: .command)
        }
        app.typeKey(",", modifierFlags: .command)
        for tab in ["General", "Library", "Downloads"] {
            let button = app.toolbars.buttons[tab]
            guard button.waitForExistence(timeout: 3) else { continue } // Downloads: after the youtube merge
            button.click()
            sleep(1)
            snap("settings-\(tab.lowercased())", app.windows.firstMatch)
        }
        app.typeKey("w", modifierFlags: .command)
    }

    // MARK: Helpers

    /// Saves a screenshot of `target` (the main window by default) as a kept attachment.
    private func snap(_ name: String, _ target: XCUIElement? = nil) {
        shotNumber += 1
        let element = (target?.exists == true ? target : nil) ?? mainWindow
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = String(format: "audit-%@-%@-%02d-%@", appearance, size, shotNumber, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func found(_ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let exists = element.waitForExistence(timeout: 5)
        if !exists { XCTFail("Missing: \(what)", file: file, line: line) }
        assertAlive(what, file: file, line: line)
        return exists
    }

    private func select(_ name: String, in list: String) {
        let row = element(list).item(name)
        if found(row, name) { row.click() }
    }

    private func resizeToMinimum() {
        let frame = mainWindow.frame
        dragCorner(by: CGVector(dx: 850 - frame.width, dy: 550 - frame.height)) // AppKit clamps to the minimum
    }

    private func resizeToLarge() {
        let window = mainWindow
        let frame = window.frame
        let titleBar = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 6))
        titleBar.press(forDuration: 0.1, thenDragTo: titleBar.withOffset(CGVector(dx: -frame.minX, dy: 40 - frame.minY)),
                       withVelocity: XCUIGestureVelocity(3000), thenHoldForDuration: 0.1)
        dragCorner(by: CGVector(dx: 2000, dy: 1200))
    }

    /// Drags the window's bottom-right corner by `delta`, kept 24 pt inside the screen's usable area (corners can be
    /// hot corners; see StabilityTests).
    private func dragCorner(by delta: CGVector) {
        let frame = mainWindow.frame
        guard let screen = NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let area = CGRect(x: visible.minX, y: screen.frame.height - visible.maxY, width: visible.width, height: visible.height)
            .insetBy(dx: 24, dy: 24)
        let start = CGPoint(x: frame.maxX - 2, y: frame.maxY - 2)
        let end = CGPoint(x: min(max(start.x + delta.dx, area.minX), area.maxX), y: min(max(start.y + delta.dy, area.minY), area.maxY))
        let corner = mainWindow.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: end.x - start.x, dy: end.y - start.y)),
                     withVelocity: XCUIGestureVelocity(1500), thenHoldForDuration: 0.1)
    }
}

/// The same tour in dark mode.
final class UIAuditTourDarkTests: UIAuditTourTests {
    override var appearance: String { "dark" }
}
