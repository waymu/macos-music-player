import XCTest

/// The first launch, before any folder is open (v2-simple.md §3).
final class PracticeFirstLaunchTests: PracticeTestCase {
    override var opensCourse: Bool { false }

    func testTheFirstLaunchShowsTheEmptyState() {
        let open = element("empty.addFolder")
        waitFor(open, "the big Add a Folder button")
        XCTAssertEqual(open.label, "Add a Folder with Your Audio Files")
        XCTAssertTrue(app.staticTexts["or drag a folder here"].exists, "the drag hint")
        XCTAssertFalse(element("bar.playPause").exists, "no practice bar before a folder is added")
    }
}

/// End-to-end flows through the window (v2-simple.md §1–§5; docs/v2-tests.md maps each test to its behaviors). The
/// details underneath (sorting, the queue's end, loop schedules, persistence) are core tests, not repeated here.
final class PracticeTests: PracticeTestCase {
    /// The sidebar holds the course as a tree. A folder's list is every file below it, in Finder's order walked
    /// depth-first (loose files and folders sorted together), by name only; a subfolder shows its own part.
    /// Playing goes on across subfolders to the list's end, and selecting another folder doesn't change it (§1.2, §1.3).
    func testTheSidebarTreeAndTheRecursiveListPlayAcrossSubfolders() {
        XCTAssertEqual(app.windows.firstMatch.title, "Course", "the window is named after the selected folder")
        waitFor(sidebarFolder("Course"), "the course in the sidebar")
        // One sidebar toggle, the toolbar's own, in the same place whether the sidebar shows or not; the toolbar holds
        // nothing else, so it can't overflow (§1).
        let toolbar = app.windows.firstMatch.toolbars.firstMatch, toggle = toolbar.buttons.firstMatch
        let toggles = app.windows.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'sidebar'"))
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the toolbar's sidebar toggle")
        let place = toggle.frame.minX
        print("SIDEBAR-TOGGLE label=\(toggle.label) identifier=\(toggle.identifier) x=\(place)")
        toggle.click()
        waitForDisappearance(element("sidebar.list"), "the sidebar, hidden")
        XCTAssertEqual(toggles.count, 1, "one toggle while the sidebar is hidden")
        XCTAssertEqual(toolbar.buttons.count, 1, "nothing else in the toolbar")
        XCTAssertEqual(toggle.frame.minX, place, "in the same place")
        print("SIDEBAR-TOGGLE hidden x=\(toggle.frame.minX)")
        app.typeKey("s", modifierFlags: [.control, .command]) // View › Show Sidebar
        waitFor(sidebarFolder("Course"), "the sidebar again")
        XCTAssertEqual(toggles.count, 1, "one toggle while it shows")
        XCTAssertGreaterThan(element("sidebar.list").frame.width, 170, "the sidebar opens at 220 pt (§1)")
        let everything = ["1 Greetings", "2 Numbers", "10 Shopping", "broken", "1 Dialogue", "2 Review", "1 Bonus", "さくら"]
        waitUntil("the course's list: every file below it, in order (is \(trackNames))") { self.trackNames == everything }

        sidebarFolder("Lesson 1").click()
        waitUntil("Lesson 1's own list (is \(trackNames))") { self.trackNames == ["1 Dialogue", "2 Review", "1 Bonus"] }
        XCTAssertEqual(app.windows.firstMatch.title, "Lesson 1")
        XCTAssertEqual(row("1 Bonus").label, "1 Bonus", "a row is its name only")

        play("2 Review")
        element("bar.next").click()
        waitForTitle("1 Bonus")
        waitUntil("Next dimmed on the list's last track") { !self.element("bar.next").isEnabled }

        sidebarFolder("Course").click()
        XCTAssertTrue(isPlaying, "browsing doesn't stop playback")
        waitUntil("the course's list again") { self.trackNames == everything }
        XCTAssertEqual(barTitle, "1 Bonus", "browsing doesn't change what plays")

        // ⌫ in the sidebar is File › Remove from Sidebar: the sidebar forgets the course, the files stay (§1.2).
        app.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        waitFor(element("empty.addFolder"), "the course out of the sidebar")
    }

    /// Next goes through the list in its order ("2" before "10", on into a subfolder) and skips a file that can't be
    /// played; it's dimmed on the last file. Previous goes back a file (after restarting the current one, if it's past
    /// its first 3 s). The bar's playback slider moves the place in the file (§1.4).
    func testNextAndPreviousGoThroughTheFolder() {
        play("2 Numbers")
        pause()
        waitForWaveform()
        element("bar.position").coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).click()
        let total = position?.total ?? 24
        waitUntil("the slider moved the place to about 60% (is \(value("bar.elapsed")))") {
            abs((self.position?.elapsed ?? 0) - 0.6 * total) < 2.5
        }
        XCTAssertFalse(element("loops.row.0").exists, "the slider never makes a loop")
        element("bar.next").click()
        waitForTitle("10 Shopping")
        element("bar.next").click()
        waitForTitle("1 Dialogue") // "broken" can't be played: skipped; then on into Lesson 1 (the list is recursive)
        play("さくら") // the list's last file
        waitUntil("Next dimmed on the last file") { !self.element("bar.next").isEnabled }
        element("bar.previous").click()
        if barTitle == "さくら" { element("bar.previous").click() } // the first press restarted it
        waitForTitle("1 Bonus")
    }

    /// A drag across the waveform makes a loop as soon as it ends (no Add button), on the waveform and as a line in
    /// the list, with Loops on; ⌘Z removes it. Its line edits it in place: plays, forever, the pause between plays,
    /// on/off, delete (and ⌘Z brings it back). The band on the waveform follows each change.
    func testALoopIsMadeByDraggingAndEditedOnItsLine() {
        play("1 Greetings")
        pause()
        waitForWaveform()
        waitFor(element("loops.hint"), "the no-loops hint")
        dragLoop(from: 0.2, to: 0.4)
        waitFor(element("loops.row.0"), "the new loop's line")
        app.typeKey("z", modifierFlags: .command)
        waitForDisappearance(element("loops.row.0"), "the loop after ⌘Z")
        waitFor(element("loops.hint"), "the no-loops hint again")

        dragLoop(from: 0.2, to: 0.4)
        let band = element("bar.waveform.loop.0")
        waitFor(band, "the loop on the waveform")
        waitFor(element("loops.row.0"), "its line")
        XCTAssertEqual(value("loops.toggle"), "1", "a new loop turns Loops on")
        let total = position?.total ?? 27
        if let part = Self.part(value("loops.row.0.part")) {
            XCTAssertEqual(part.start, 0.2 * total, accuracy: 1.5, "the loop starts where the drag started")
            XCTAssertEqual(part.end, 0.4 * total, accuracy: 1.5, "and ends where it ended")
        } else {
            XCTFail("the loop's part should read “m:ss.s – m:ss.s” (is “\(value("loops.row.0.part"))”)")
        }

        setStepper("loops.row.0.times", to: 2)
        waitUntil("the band says 2 plays (is “\(band.label)”)") { band.label.contains("plays 2 times") }
        element("loops.row.0.forever").click()
        waitUntil("the band says forever") { band.label.contains("forever") }
        element("loops.row.0.forever").click()
        setStepper("loops.row.0.pause", to: 2)
        element("loops.row.0.enabled").click()
        waitUntil("the band says off") { band.label.hasSuffix("off") }

        element("loops.row.0.delete").click()
        waitForDisappearance(element("loops.row.0"), "the deleted loop")
        app.typeKey("z", modifierFlags: .command)
        waitFor(element("loops.row.0"), "the loop back after ⌘Z")
        XCTAssertEqual(Self.number(in: value("loops.row.0.pause")), 2, "with its settings")
    }

    /// The user's example (simplify-brief.md): loops X, Y, Z, each played 3 times with 1 s between plays and 2 s
    /// between loops. They're the defaults, set again from the bar; the status line counts down both kinds of pause.
    func testTheUsersExampleCountsDownThePauses() {
        play("10 Shopping")
        pause()
        waitForWaveform()
        for (index, range) in [(0.2, 0.28), (0.45, 0.53), (0.7, 0.78)].enumerated() {
            dragLoop(from: range.0, to: range.1)
            waitFor(element("loops.row.\(index)"), "loop \(index + 1)")
        }
        XCTAssertEqual(Self.number(in: value("loops.row.0.times")), 3, "new loops play 3 times")
        XCTAssertEqual(Self.number(in: value("loops.row.0.pause")), 1, "with 1 s between plays")
        XCTAssertEqual(Self.number(in: value("loops.pauseBetween")), 2, "and 2 s between loops")
        for index in 0..<3 {
            setStepper("loops.row.\(index).times", to: 3)
            setStepper("loops.row.\(index).pause", to: 1)
        }
        setStepper("loops.pauseBetween", to: 2)

        seek(to: 0.05)
        var seen: [String] = []
        element("bar.playPause").click()
        watchStatus(until: "loop 1, play 1 of 3", timeout: 8, seen: &seen) { $0.hasPrefix("Loop 1 · 1 of 3") }
        watchStatus(until: "the pause after play 1", timeout: 5, seen: &seen) { $0.hasPrefix("Loop 1 · 1 of 3 · next in") }
        // The playing loop stands out on the waveform, also in its pauses (§1.4); VoiceOver says so (§5).
        XCTAssertEqual(element("bar.waveform.loop.0").value as? String, "playing", "loop 1's band, in its pause")
        XCTAssertNotEqual(element("bar.waveform.loop.1").value as? String, "playing", "loop 2's band, waiting")
        watchStatus(until: "loop 1, play 3 of 3", timeout: 10, seen: &seen) { $0.hasPrefix("Loop 1 · 3 of 3") }
        watchStatus(until: "the pause before loop 2", timeout: 6, seen: &seen) { $0.hasPrefix("Loop 2 next in") }
        watchStatus(until: "loop 2, play 1 of 3", timeout: 6, seen: &seen) { $0.hasPrefix("Loop 2 · 1 of 3") }
        waitUntil("loop 2's band playing now") { self.element("bar.waveform.loop.1").value as? String == "playing" }
        XCTAssertTrue(seen.contains { $0.hasPrefix("Loop 1 · 2 of 3") }, "loop 1's second play in between: \(seen)")
    }

    /// The speed steps from the bar, ⌘− and ⌘0; Faster stops at 1.5×.
    func testSpeedStepsAndShortcuts() {
        play("1 Greetings")
        XCTAssertEqual(speed, 1, "normal speed to start with")
        element("bar.slower").click()
        waitUntil("0.9×") { self.speed == 0.9 }
        app.typeKey("-", modifierFlags: .command)
        waitUntil("0.8×") { self.speed == 0.8 }
        app.typeKey("0", modifierFlags: .command)
        waitUntil("1× again") { self.speed == 1 }
        setStepper("bar.speed", to: 1.5, less: "bar.slower", more: "bar.faster")
        XCTAssertFalse(element("bar.faster").isEnabled, "no faster than 1.5×")
    }

    private var speed: Double? { Self.number(in: value("bar.speed")) }

    /// Every control in the window, with a file playing and a loop in the bar, has a description for VoiceOver.
    func testEveryControlIsLabelled() throws {
        play("1 Greetings")
        pause()
        waitForWaveform()
        dragLoop(from: 0.2, to: 0.4)
        waitFor(element("loops.row.0"), "a loop's line")
        // Collected rather than thrown, so the failure names every element (and the run isn't cut short).
        var issues: [String] = []
        try app.performAccessibilityAudit(for: [.sufficientElementDescription]) { issue in
            // A Mac with a Touch Bar (mbp2) lists the system's Touch Bar container, which has no description.
            if issue.element?.elementType == .touchBar { return true }
            issues.append("\(issue.compactDescription): \(issue.element.map { "\($0.elementType.rawValue) “\($0.identifier)” \($0.frame)" } ?? "?")")
            return true
        }
        XCTAssertTrue(issues.isEmpty, "every control has a description; missing: \(issues)")
    }
}

/// What's remembered across a relaunch (v2-simple.md §6), on scratch state that each run starts over.
final class PracticeRelaunchTests: PracticeTestCase {
    private static let scratch = "PracticeRelaunchTests"

    /// The first launch starts the scratch state over; the relaunch below keeps it.
    override func makeApp() -> XCUIApplication {
        UITest.makeApp(folder: Self.course, scratch: Self.scratch, resetScratch: true)
    }

    /// The sidebar folder and which folders are open in it, the selected folder, the queue (the list playback started
    /// from, not the selection), the track and its place (paused, never playing by itself), its loops and Loops switch,
    /// and the speed come back. Loops are switched off first: with them on, a track reopens at its loop (spec §6).
    func testARelaunchRestoresTheSidebarTheQueueTheTrackItsLoopsAndTheSpeed() {
        waitFor(sidebarFolder("Lesson 1"), "Lesson 1 in the sidebar")
        sidebarFolder("Lesson 1").click()
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: []) // opens it, as in Finder
        waitFor(sidebarFolder("Extra"), "Lesson 1 open")
        play("1 Dialogue") // the queue is Lesson 1's list: 1 Dialogue, 2 Review, 1 Bonus
        pause()
        waitForWaveform()
        dragLoop(from: 0.2, to: 0.3)
        waitFor(element("loops.row.0"), "the loop")
        let part = value("loops.row.0.part")
        element("loops.toggle").click()
        waitUntil("Loops off") { self.value("loops.toggle") == "0" }
        element("bar.slower").click()
        waitUntil("0.9×") { Self.number(in: self.value("bar.speed")) == 0.9 }
        seek(to: 0.6) // after the loop
        waitUntil("the playhead after the loop") { (self.position?.elapsed ?? 0) > 0.5 * (self.position?.total ?? 30) }
        let place = position?.elapsed ?? 0
        sidebarFolder("Course").click() // browsing elsewhere leaves the queue alone
        waitFor(row("1 Greetings"), "the whole course's list")

        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15), "quit")
        app = UITest.makeApp(folder: nil, scratch: Self.scratch)
        app.launch()
        waitFor(sidebarFolder("Extra"), "the sidebar folder, with Lesson 1 open as it was", timeout: 15)
        waitFor(row("1 Greetings"), "the course selected, as it was")
        XCTAssertEqual(app.windows.firstMatch.title, "Course")
        waitForTitle("1 Dialogue")
        XCTAssertFalse(isPlaying, "it reopens paused")
        waitUntil("the same place (\(place) s)") { abs((self.position?.elapsed ?? -9) - place) <= 1.5 }
        waitFor(element("loops.row.0"), "the loop after the relaunch")
        XCTAssertEqual(value("loops.row.0.part"), part, "the same loop")
        XCTAssertEqual(value("loops.toggle"), "0", "Loops still off for this track")
        XCTAssertEqual(Self.number(in: value("bar.speed")), 0.9, "the same speed")
        // The queue is Lesson 1's list, not the selected course's (which goes on to さくら).
        element("bar.next").click()
        waitForTitle("2 Review")
        element("bar.next").click()
        waitForTitle("1 Bonus")
        waitUntil("Next dimmed on the last of Lesson 1's list") { !self.element("bar.next").isEnabled }
    }
}
