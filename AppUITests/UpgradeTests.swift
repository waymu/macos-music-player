import XCTest

/// The v1.0.0 → v1.1.0 upgrade check (gate step 3; docs/RELEASING.md "Upgrade check"). It drives the **installed**
/// app (`/Applications`, the user's real library and settings) by bundle id, with no test launch arguments, so it
/// runs only when asked: `TEST_RUNNER_SMP_UPGRADE_PHASE=seed` on the old version creates a user's data, then
/// `=verify` on the new version, installed over it, checks that the data came through. Anywhere else it's skipped.
///
/// The library is the fixture library copied into `~/Music/Fixtures` (a first launch adds `~/Music` by itself).
@MainActor
final class UpgradeTests: XCTestCase {
    private var app: XCUIApplication!
    private var phase: String? { ProcessInfo.processInfo.environment["SMP_UPGRADE_PHASE"] }

    override func setUp() async throws {
        try XCTSkipUnless(phase != nil, "Opt-in: set TEST_RUNNER_SMP_UPGRADE_PHASE=seed or verify")
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: "dev.simplemusicplayer.mac")
        app.launch()
        XCTAssertTrue(app.songRow("Afterglow", timeout: 90).waitForExistence(timeout: 30), "the library (scanned from ~/Music/Fixtures)")
    }

    /// The old version: two playlists, loops on two songs, and the album "Desert Bloom" in the queue at its third
    /// song, a few seconds in. ⌘Q saves everything.
    func testSeed() throws {
        try XCTSkipUnless(phase == "seed")
        makePlaylist("Upgrade A", songs: ["Afterglow", "Boardwalk", "Cactus Flower"])
        makePlaylist("Upgrade B", songs: ["Glacier Song", "Lighthouse"])
        addLoop(to: "Morning Light")
        addLoop(to: "Polar Drift")

        app.typeKey("3", modifierFlags: .command) // Albums
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile")
            .matching(NSPredicate(format: "label CONTAINS %@", "Desert Bloom")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "the Desert Bloom tile")
        tile.click()
        let play = app.buttons["detail.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "the album page")
        play.click()
        waitForTitle("Mirage")
        app.buttons["player.next"].click()
        app.buttons["player.next"].click()
        waitForTitle("Oasis")
        sleep(6) // a resume position past the first seconds
        app.buttons["player.playPause"].click()
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15), "quit")
    }

    /// The new version, over the old one's data: the playlists, the loops, and the old queue as the first (and only)
    /// queue, at the same song; Play still works.
    func testVerify() throws {
        try XCTSkipUnless(phase == "verify")
        for (name, songs) in [("Upgrade A", ["Afterglow", "Boardwalk", "Cactus Flower"]), ("Upgrade B", ["Glacier Song", "Lighthouse"])] {
            let row = app.sidebar.item(name)
            XCTAssertTrue(row.waitForExistence(timeout: 10), "the playlist “\(name)”")
            row.click()
            for song in songs {
                XCTAssertTrue(app.element("playlist.table").item(song).waitForExistence(timeout: 10), "“\(song)” in “\(name)”")
            }
        }

        XCTAssertEqual(app.element("player.title").label, "Oasis", "the old queue's current song")
        let queueName = app.element("queue.name")
        if !queueName.waitForExistence(timeout: 3) { app.typeKey("u", modifierFlags: [.command, .option]) } // the Queue inspector (⌥⌘U toggles)
        XCTAssertTrue(queueName.waitForExistence(timeout: 10), "the queue's header")
        XCTAssertEqual(queueName.label.isEmpty ? (queueName.value as? String) : queueName.label, "Play Queue", "the first queue's name")
        let queue = app.element("queue.list")
        for song in ["Mirage", "Sandglass", "Oasis", "Dune Sea", "Cactus Flower"] {
            XCTAssertTrue(queue.item(song).waitForExistence(timeout: 10), "“\(song)” in the queue")
        }
        app.element("queue.showAll").click()
        XCTAssertTrue(app.element("queue.allQueues").waitForExistence(timeout: 10), "the list of queues")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH %@", "1 queue")).firstMatch.waitForExistence(timeout: 5), "one queue")
        app.element("queue.showAll").click()

        let playPause = app.buttons["player.playPause"]
        playPause.click()
        XCTAssertTrue(waitUntil { playPause.label == "Pause" }, "Play still works")
        playPause.click()

        if !app.element("loops.add").exists { app.typeKey("o", modifierFlags: [.command, .option]) } // the Loops inspector
        for song in ["Morning Light", "Polar Drift"] {
            play(song)
            XCTAssertTrue(app.element("loops.row.0").waitForExistence(timeout: 10), "the loop on “\(song)”")
        }
        app.buttons["player.playPause"].click()
        app.typeKey("q", modifierFlags: .command)
    }

    // MARK: Helpers

    /// ⌘N names a new playlist inline; then each song's menu › Add to Playlist adds it.
    private func makePlaylist(_ name: String, songs: [String]) {
        guard !app.sidebar.item(name).waitForExistence(timeout: 2) else { return } // a rerun of the seed
        app.typeKey("n", modifierFlags: .command)
        app.typeText("\(name)\r")
        XCTAssertTrue(app.sidebar.item(name).waitForExistence(timeout: 10), "the playlist “\(name)”")
        for song in songs {
            app.typeKey("1", modifierFlags: .command)
            let row = app.songRow(song)
            XCTAssertTrue(row.waitForExistence(timeout: 10), "“\(song)”")
            row.rightClick()
            let submenu = app.menuItems["Add to Playlist"] // the seed runs on v1.0.0: no Song menu repeating it yet
            XCTAssertTrue(submenu.waitForExistence(timeout: 5), "Add to Playlist")
            submenu.hover()
            let item = submenu.menuItems[name]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "“\(name)” in Add to Playlist")
            item.click()
        }
    }

    /// Plays `song` and marks a loop from about 3 s to 6 s (⌥⌘[ / ⌥⌘]).
    private func addLoop(to song: String) {
        play(song)
        sleep(3)
        app.typeKey("[", modifierFlags: [.command, .option])
        sleep(3)
        app.typeKey("]", modifierFlags: [.command, .option])
        sleep(1)
    }

    /// Plays `song` from Songs with a click and Return: v1.0.0's rows can still be laid out at the wrong height
    /// when Songs reappears, so a double-click's second click can land on the next row (fixed since).
    private func play(_ song: String) {
        app.typeKey("1", modifierFlags: .command)
        let row = app.songRow(song)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "“\(song)”")
        row.click()
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        waitForTitle(song)
    }

    private func waitForTitle(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.element("player.title")
        XCTAssertTrue(waitUntil(timeout: 10) { element.label == title }, "“\(title)” playing (is “\(element.label)”)", file: file, line: line)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return true
    }
}
