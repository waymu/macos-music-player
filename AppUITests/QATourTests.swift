import XCTest

/// Visual QA tour: walks the main screens and windows against the fixture library and saves a screenshot
/// of each, as test attachments (kept) and as PNGs in the runner's temporary directory (`smp-shots/`; the runner may be
/// sandboxed, so not /tmp). `scripts/ci-test.sh ui-tour` exports the attachments to `/tmp/smp-shots/tour-NN-name.png`.
///
/// Not a behavior test: missing elements are recorded as failures but the tour keeps going, so one run
/// yields as many screenshots as possible. Run it on demand, e.g.
/// `xcodebuild test -project SimpleMusicPlayer.xcodeproj -scheme SimpleMusicPlayer -only-testing:SimpleMusicPlayerUITests/QATourTests`.
@MainActor
final class QATourTests: XCTestCase {
    private var app: XCUIApplication!
    private var shotNumber = 0
    private static let shotDirectory = FileManager.default.temporaryDirectory.appending(path: "smp-shots", directoryHint: .isDirectory)

    override func setUp() async throws {
        continueAfterFailure = true
        waitOutTransientOverlays()
        try FileManager.default.createDirectory(at: Self.shotDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    // MARK: Tours

    func testLightModeTour() {
        launch(dark: false)
        libraryScreens()
        playlistWithSongs()
        inspectorWhilePlaying()
        playerPopovers()
        getInfoTabs()
        equalizerAndSettings()
    }

    func testDarkModeTour() {
        launch(dark: true)
        waitForLibrary()
        show("1", "songs.table")
        snap("dark-songs")
        play("Morning Light")
        snap("dark-player-playing")
        showInspector("lyrics")
        snap("dark-lyrics")
    }

    // MARK: Steps

    private func libraryScreens() {
        waitForLibrary()
        show("1", "songs.table")
        snap("songs")

        show("3", "albums.grid")
        snap("albums-grid")
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile")
            .matching(NSPredicate(format: "label CONTAINS %@", "Desert Bloom")).firstMatch
        if check(tile.waitForExistence(timeout: 10), "Desert Bloom tile") {
            tile.click()
            check(app.buttons["detail.play"].waitForExistence(timeout: 5), "album detail")
            snap("album-detail")
        }

        show("2", "artists.list")
        select("Glass Harbor", in: "artists.list")
        snap("artists")

        show("4", "genres.list")
        select("Jazz", in: "genres.list")
        snap("genres")

        show("5", "folders.roots")
        snap("folders-roots")
        let table = app.element("folders.table")
        open(app.element("folders.roots").staticTexts.firstMatch, expecting: table.item("Mira Solano"))
        open(table.item("Mira Solano"), expecting: table.item("Desert Bloom"))
        open(table.item("Desert Bloom"), expecting: table.item("Disc 2"))
        open(table.item("Disc 2"), expecting: table.item("Cactus Flower"))
        snap("folders-nested")
    }

    /// Plays from Songs (the queue becomes the library), then Queue › Save as Playlist…, which opens the
    /// new playlist with its songs.
    private func playlistWithSongs() {
        play("Morning Light")
        showInspector("queue")
        let actions = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Queue Actions")).firstMatch
        guard check(actions.waitForExistence(timeout: 5), "queue actions menu") else { return }
        actions.click()
        let save = app.menuItems["Save as Playlist…"]
        guard check(save.waitForExistence(timeout: 5), "Save as Playlist…") else { return }
        save.click()
        app.typeText("Tour Playlist\r") // the new playlist starts inline renaming
        check(app.element("playlist.table").waitForExistence(timeout: 10), "playlist with songs")
        snap("playlist")
    }

    private func inspectorWhilePlaying() {
        play("Morning Light") // has synced (LRC) lyrics
        showInspector("queue")
        check(app.element("queue.list").waitForExistence(timeout: 5), "queue list")
        snap("queue")

        showInspector("lyrics")
        check(app.element("lyrics.view").waitForExistence(timeout: 5), "lyrics view")
        app.typeKey(.rightArrow, modifierFlags: [.command, .option]) // +10 s, so a line is highlighted
        sleep(1)
        snap("lyrics-synced")

        showInspector("loops")
        let add = app.element("loops.add")
        guard check(add.waitForExistence(timeout: 5), "Add Loop") else { return }
        add.click()
        check(app.element("loops.row.0").waitForExistence(timeout: 5), "first loop")
        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        add.click()
        check(app.element("loops.row.1").waitForExistence(timeout: 5), "second loop")
        let editor = app.element("loops.editor.delete")
        if !editor.waitForExistence(timeout: 3) { app.element("loops.row.1").click() }
        check(editor.waitForExistence(timeout: 5), "loop editor")
        snap("loops-two-with-editor")
    }

    private func playerPopovers() {
        let speed = app.buttons["player.speed"]
        if check(speed.waitForExistence(timeout: 5), "speed button") {
            speed.click()
            let popover = app.popovers.firstMatch
            if check(popover.waitForExistence(timeout: 5), "speed popover") {
                snap("speed-popover", popover)
                snap("speed-popover-window")
            }
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        }

        selectMenuItem("Controls", submenu: "Sleep Timer", item: "15 minutes")
        let chip = app.buttons["player.sleepTimer"]
        if check(chip.waitForExistence(timeout: 5), "sleep timer chip") {
            chip.click()
            let popover = app.popovers.firstMatch
            if check(popover.waitForExistence(timeout: 5), "sleep timer popover") {
                snap("sleep-timer-popover", popover)
                snap("sleep-timer-window")
            }
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        }
        selectMenuItem("Controls", submenu: "Sleep Timer", item: "Off")
    }

    private func getInfoTabs() {
        app.typeKey("i", modifierFlags: .command) // the playing song
        let sheet = app.sheets.firstMatch
        guard check(sheet.waitForExistence(timeout: 5), "Get Info sheet") else { return }
        for tab in ["Details", "Artwork", "Lyrics", "File"] {
            let button = sheet.radioButtons[tab].exists ? sheet.radioButtons[tab] : sheet.buttons[tab]
            if check(button.waitForExistence(timeout: 3), "Get Info tab \(tab)") { button.click() }
            snap("get-info-\(tab.lowercased())", sheet)
        }
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    private func equalizerAndSettings() {
        app.typeKey("e", modifierFlags: [.command, .option])
        let enabled = app.element("equalizer.enabled")
        if check(enabled.waitForExistence(timeout: 5), "Equalizer window") {
            snap("equalizer", app.windows.containing(.any, identifier: "equalizer.enabled").firstMatch)
            app.typeKey("w", modifierFlags: .command)
        }

        app.typeKey(",", modifierFlags: .command)
        for tab in ["General", "Library"] {
            let button = app.toolbars.buttons[tab]
            guard check(button.waitForExistence(timeout: 5), "Settings tab \(tab)") else { continue }
            button.click()
            snap("settings-\(tab.lowercased())") // Settings is the frontmost window
        }
        app.typeKey("w", modifierFlags: .command)
    }

    // MARK: Helpers

    private func launch(dark: Bool) {
        app = UITest.makeApp()
        if dark { app.launchArguments += ["-AppleInterfaceStyle", "Dark"] }
        app.launch()
    }

    /// Saves a screenshot of `element` (the frontmost window by default) as a kept attachment and a PNG.
    private func snap(_ name: String, _ element: XCUIElement? = nil) {
        shotNumber += 1
        let target = (element?.exists == true ? element : nil) ?? app.windows.firstMatch
        let screenshot = target.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = String(format: "tour-%02d-%@", shotNumber, name)
        attachment.lifetime = .keepAlways
        add(attachment)
        let file = Self.shotDirectory.appending(path: "\(attachment.name ?? name).png")
        do {
            try screenshot.pngRepresentation.write(to: file)
        } catch {
            XCTFail("Couldn't save \(file.path): \(error.localizedDescription)")
        }
    }

    @discardableResult
    private func check(_ condition: Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        if !condition { XCTFail("Missing: \(what)", file: file, line: line) }
        XCTAssertNotEqual(app.state, .notRunning, "the app crashed at: \(what)", file: file, line: line)
        return condition
    }

    private func waitForLibrary() {
        check(app.songRow("Afterglow", timeout: 20).waitForExistence(timeout: 15), "the fixture library loads")
    }

    private func show(_ key: String, _ identifier: String) {
        app.typeKey(key, modifierFlags: .command)
        check(app.element(identifier).waitForExistence(timeout: 10), identifier)
    }

    private func play(_ title: String) {
        show("1", "songs.table")
        let row = app.songRow(title)
        guard check(row.waitForExistence(timeout: 5), "song “\(title)”") else { return }
        row.doubleClick()
        check(app.element("player.title").waitForExistence(timeout: 5), "now playing")
    }

    private func select(_ title: String, in identifier: String) {
        let row = app.item(title, in: identifier)
        if check(row.waitForExistence(timeout: 5), "“\(title)” in \(identifier)") { row.click() }
        check(app.buttons["detail.play"].waitForExistence(timeout: 5), "detail for “\(title)”")
    }

    /// Opens a list/table row (double-click, falling back to select + Return) and waits for `result`.
    private func open(_ row: XCUIElement, expecting result: XCUIElement) {
        guard check(row.waitForExistence(timeout: 5), "row to open") else { return }
        row.doubleClick()
        if !result.waitForExistence(timeout: 5), row.exists {
            row.click()
            app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        }
        check(result.waitForExistence(timeout: 5), "opened folder")
    }

    private func showInspector(_ tab: String) {
        let toggle = app.buttons["player.\(tab)"]
        guard check(toggle.waitForExistence(timeout: 5), "player.\(tab)") else { return }
        if !toggle.isSelected { toggle.click() }
        check(app.element("inspector.tabs").waitForExistence(timeout: 5), "inspector")
    }

    private func selectMenuItem(_ menu: String, submenu: String, item: String) {
        app.menuBars.menuBarItems[menu].click()
        let sub = app.menuBars.menuItems[submenu]
        guard check(sub.waitForExistence(timeout: 5), "menu \(submenu)") else {
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            return
        }
        sub.hover()
        let target = sub.menuItems[item]
        if check(target.waitForExistence(timeout: 5), "menu item \(item)") {
            target.click()
        } else {
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        }
    }
}
