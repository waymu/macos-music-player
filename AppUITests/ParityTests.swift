import XCTest

/// Parity review features (docs/review/android-parity.md): Stop After Current Song, the sleep timer's
/// Finish Current Song, multiple queues, and ⌘I acting on the selected song.
@MainActor
final class ParityTests: XCTestCase {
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

    // MARK: Helpers

    private func play(_ title: String) {
        let row = app.songRow(title)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "“\(title)” in Songs")
        row.doubleClick()
        let playerTitle = app.element("player.title")
        expectation(for: NSPredicate(format: "label == %@", title), evaluatedWith: playerTitle)
        waitForExpectations(timeout: 5)
    }

    private func clickMenu(_ menu: String, _ path: String...) {
        var container = app.menuBars.menuBarItems[menu]
        container.click()
        for (index, title) in path.enumerated() {
            let item = container.menuItems[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "menu item \(title)")
            if index == path.count - 1 { item.click() } else { item.hover(); container = item }
        }
    }

    // MARK: Stop After Current Song / sleep timer

    func testStopAfterCurrentSongShowsTheChipAndTurnOffClearsIt() {
        play("Morning Light")
        clickMenu("Controls", "Stop After Current Song")
        let chip = app.buttons["player.sleepTimer"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the stop chip appears")
        XCTAssertEqual(chip.label, "Stop After Current Song")
        chip.click()
        XCTAssertTrue(app.popovers.staticTexts["Playback stops after this song"].waitForExistence(timeout: 5))
        app.popovers.buttons["Turn Off"].click()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: chip)
        waitForExpectations(timeout: 5)
    }

    /// "Stop" means paused at 0:00 of the same song (deep pass T1; Android PM-5, SLP-5): the song that ended stays in
    /// the player bar, and Play plays it again.
    func testStopAfterCurrentSongEndsOnTheSameSongAtTheStart() {
        play("Morning Light") // 25 s
        clickMenu("Controls", "Stop After Current Song")
        let chip = app.buttons["player.sleepTimer"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the stop chip appears")
        let seek = app.sliders["player.seek"]
        XCTAssertTrue(seek.waitForExistence(timeout: 5), "seek slider")
        seek.adjust(toNormalizedSliderPosition: 0.9)

        let playPause = app.buttons["player.playPause"]
        expectation(for: NSPredicate(format: "label == %@", "Play"), evaluatedWith: playPause)
        waitForExpectations(timeout: 10) // the last ~2.5 s play out, then playback stops
        XCTAssertEqual(app.element("player.title").label, "Morning Light", "the same song stays current")
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: chip)
        waitForExpectations(timeout: 5) // the one-shot cleared itself
        let deadline = Date().addingTimeInterval(5)
        while (Self.elapsedSeconds(seek.value) ?? .infinity) >= 1, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertLessThan(Self.elapsedSeconds(seek.value) ?? .infinity, 1, "paused at 0:00 (position reads \(String(describing: seek.value)))")

        playPause.click()
        expectation(for: NSPredicate(format: "label == %@", "Pause"), evaluatedWith: playPause)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(app.element("player.title").label, "Morning Light", "Play plays the same song again")
    }

    /// The seek slider's position in seconds: its numeric value, or "m:ss of m:ss" text.
    nonisolated static func elapsedSeconds(_ value: Any?) -> TimeInterval? {
        if let number = value as? NSNumber { return number.doubleValue }
        guard let text = value as? String else { return nil }
        if let seconds = Double(text) { return seconds }
        let fields = text.split(separator: " ").first?.split(separator: ":").compactMap { Double($0) } ?? []
        return fields.count == 2 ? fields[0] * 60 + fields[1] : nil
    }

    func testFinishCurrentSongIsOfferedInTheMenuAndTheSheet() {
        clickMenu("Controls", "Sleep Timer", "Finish Current Song")
        clickMenu("Controls", "Sleep Timer", "Custom…")
        let checkbox = app.sheets.checkBoxes["Finish the current song"]
        XCTAssertTrue(checkbox.waitForExistence(timeout: 5), "sleep timer sheet")
        XCTAssertEqual(checkbox.value as? Int, 1, "the menu toggle and the sheet share one setting")
        checkbox.click()
        XCTAssertEqual(checkbox.value as? Int, 0)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    // MARK: Multiple queues (docs/design/queues.md)

    /// Plays "Morning Light" from Songs (the Songs queue), then the album "Desert Bloom" from its detail page
    /// (its own queue), and opens the list of all queues.
    private func makeTwoQueues() -> XCUIElement {
        play("Morning Light")
        app.typeKey("3", modifierFlags: .command)
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile")
            .matching(NSPredicate(format: "label CONTAINS %@", "Desert Bloom")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "album tile")
        tile.click()
        let playAlbum = app.buttons["detail.play"]
        XCTAssertTrue(playAlbum.waitForExistence(timeout: 5), "album detail")
        playAlbum.click()
        expectation(for: NSPredicate(format: "label != %@", "Morning Light"), evaluatedWith: app.element("player.title"))
        waitForExpectations(timeout: 5)
        return showAllQueues()
    }

    /// A text element showing `text` (SwiftUI exposes a Text's string as its value).
    nonisolated static func shows(_ text: String) -> NSPredicate {
        NSPredicate(format: "value == %@ OR label == %@", text, text)
    }

    private func showAllQueues() -> XCUIElement {
        let list = app.element("queue.allQueues")
        if !list.exists {
            let toggle = app.element("queue.showAll")
            if !toggle.waitForExistence(timeout: 2) { app.typeKey("u", modifierFlags: [.command, .option]) }
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), "queue inspector")
            toggle.click()
        }
        XCTAssertTrue(list.waitForExistence(timeout: 5), "list of queues")
        return list
    }

    func testPlayingAnAlbumGetsItsOwnQueueAndTheSongsQueueStays() {
        let list = makeTwoQueues()
        XCTAssertTrue(list.item("Desert Bloom").waitForExistence(timeout: 5), "the album's queue")
        let songs = list.item("Songs")
        XCTAssertTrue(songs.waitForExistence(timeout: 5), "the Songs queue is kept")
        songs.doubleClick()
        expectation(for: NSPredicate(format: "label == %@", "Morning Light"), evaluatedWith: app.element("player.title"))
        waitForExpectations(timeout: 5)
        expectation(for: Self.shows("Songs"), evaluatedWith: app.element("queue.name")) // back on the Songs queue's songs
        waitForExpectations(timeout: 5)
    }

    func testDeleteQueueAndUndo() {
        let list = makeTwoQueues()
        let album = list.item("Desert Bloom")
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        album.click()
        app.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: album)
        waitForExpectations(timeout: 5)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(list.item("Desert Bloom").waitForExistence(timeout: 5), "undo brings the queue back")
    }

    func testMergeQueues() {
        let list = makeTwoQueues()
        let album = list.item("Desert Bloom")
        let songs = list.item("Songs")
        XCTAssertTrue(album.waitForExistence(timeout: 5) && songs.exists)
        songs.click()
        XCUIElement.perform(withKeyModifiers: .command) { album.click() }
        album.rightClick()
        let merge = app.menuItems["Merge Queues"]
        XCTAssertTrue(merge.waitForExistence(timeout: 5), "Merge Queues for a multiple selection")
        merge.click()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: album)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(songs.exists, "the first-selected queue is the target and keeps its name")
    }

    func testRenameQueue() {
        play("Morning Light")
        clickMenu("Controls", "Queues", "Rename Queue…")
        let field = app.sheets.textFields["queue.renameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "rename sheet")
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Workout\r")
        expectation(for: Self.shows("Workout"), evaluatedWith: app.element("queue.name"))
        waitForExpectations(timeout: 5)
    }

    // MARK: ⌘I on the selection (P0)

    func testGetInfoShortcutOpensTheSelectedSongNotThePlayingOne() {
        play("Morning Light")
        let other = app.songRow("Polar Drift")
        other.click()
        app.typeKey("i", modifierFlags: .command)
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "Get Info sheet")
        let title = sheet.textFields.firstMatch // Details › Title
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Title field")
        XCTAssertEqual(title.value as? String, "Polar Drift")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }
}
