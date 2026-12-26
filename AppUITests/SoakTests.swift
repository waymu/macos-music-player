import XCTest

/// Unattended soak (docs/QA.md, release hardening): browsing, searching and playback controls on a loop for
/// `SMP_SOAK_MINUTES`, then a quiet stretch of plain playback (`SMP_SOAK_IDLE_MINUTES`, default 3) for the idle CPU
/// reading. Skipped unless SMP_SOAK_MINUTES is set; `scripts/soak.sh` runs it on the performance library with the
/// hang watchdog and samples memory and CPU from outside.
@MainActor
final class SoakTests: XCTestCase {
    private var app: XCUIApplication!

    private let sections: [(key: String, identifier: String)] = [
        ("1", "songs.table"), ("2", "artists.list"), ("3", "albums.grid"), ("4", "genres.list"), ("5", "folders.roots"),
    ]

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let minutes = environment["SMP_SOAK_MINUTES"].flatMap(Double.init), minutes > 0 else {
            throw XCTSkip("Set SMP_SOAK_MINUTES (scripts/soak.sh) to run the soak")
        }
        continueAfterFailure = false
        waitOutTransientOverlays()
        app = UITest.makeApp(libraryFolder: environment["SMP_SOAK_LIBRARY"] ?? UITest.fixtureFolder)
        app.launchArguments += ["-SMPHangWatchdog", environment["SMP_SOAK_HANG_MS"] ?? "1000"]
        app.launch()
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    func testSoak() throws {
        let environment = ProcessInfo.processInfo.environment
        let minutes = environment["SMP_SOAK_MINUTES"].flatMap(Double.init) ?? 0
        let idleMinutes = environment["SMP_SOAK_IDLE_MINUTES"].flatMap(Double.init) ?? 3
        let activeUntil = Date.now.addingTimeInterval(max(0, minutes - idleMinutes) * 60)

        XCTAssertTrue(app.element("songs.table").waitForExistence(timeout: 120), "the library loads")
        // Start with Shuffle All rather than a row: with 10k songs, row queries make the table build accessibility
        // elements for every row it can (~1000), which costs the app hundreds of MB and seconds of CPU per query.
        let shuffleAll = app.buttons["Shuffle All"].firstMatch
        XCTAssertTrue(shuffleAll.waitForExistence(timeout: 60), "Shuffle All")
        shuffleAll.click()
        XCTAssertTrue(app.element("player.title").waitForExistence(timeout: 30), "playback starts")
        addLoops()

        var round = 0
        while Date.now < activeUntil {
            round += 1
            let started = Date.now
            for section in sections {
                app.typeKey(section.key, modifierFlags: .command)
                XCTAssertTrue(app.element(section.identifier).waitForExistence(timeout: 10), "round \(round): \(section.identifier)")
            }
            app.typeKey("1", modifierFlags: .command)
            app.typeKey("f", modifierFlags: .command)
            app.typeText("perf \(round % 10)")
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            for tab in ["u", "l", "o"] { app.typeKey(tab, modifierFlags: [.command, .option]) } // Queue, Lyrics, Loops
            app.typeKey(" ", modifierFlags: [])
            app.typeKey(" ", modifierFlags: [])
            app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [.command, .option]) // skip 10 s
            if round.isMultiple(of: 3) { app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: .command) } // next
            XCTAssertEqual(app.state, .runningForeground, "round \(round): the app is still running")
            // Pace the rounds (~20 s each) so the soak mixes actions with ordinary playback.
            let rest = 20 - Date.now.timeIntervalSince(started)
            if rest > 0 { Thread.sleep(forTimeInterval: rest) }
        }

        // Quiet playback for the idle CPU reading (each round toggles play/pause twice, so it is still playing).
        Thread.sleep(forTimeInterval: idleMinutes * 60)
        XCTAssertEqual(app.state, .runningForeground, "the app is still running after the idle stretch")
    }

    /// A loop on the playing song (Loops panel, "Add Loop").
    private func addLoops() {
        app.typeKey("o", modifierFlags: [.command, .option])
        let add = app.element("loops.add")
        XCTAssertTrue(add.waitForExistence(timeout: 10), "Add Loop")
        add.click()
        XCTAssertTrue(app.element("loops.row.0").waitForExistence(timeout: 5), "first loop")
    }
}
