import XCTest

/// Loops (A-B repeat; release-hardening item 3, "Loops"). Loops are set up with typed start/end times on the
/// 30 s "Snowfield" fixture, then played through while the player-bar status (VoiceOver wording, e.g.
/// "Loop 1, play 2 of 2") is followed. Spec: docs/design/ab-repeat.md.
final class CoverageLoopsTests: CoverageTestCase {
    // MARK: Play-through

    /// A loop with 2 plays and a 2 s pause: play 1, the pause, play 2; after the last loop the next song plays
    /// (spec §5.5 footer, repeat off), and keeps playing.
    func testCountedLoopPlaysEachRepeatWithItsPauseThenMovesOn() {
        startSnowfieldWithLoopsPanel()
        addLoop(start: "2", end: "4", plays: "2", pause: "2")
        closeEditor()
        let footer = element("loops.footer")
        let expected = "After the last loop, the next song plays."
        waitUntil("the footer “\(expected)”") { footer.label == expected || Self.text(of: footer.value) == expected }
        element("loops.row.0.play").click()
        let status = element("loops.status")
        waitForStatus(status, containing: "play 1 of 2")
        waitForStatus(status, containing: "again in", timeout: 4)
        waitForStatus(status, containing: "play 2 of 2", timeout: 4)
        waitForLabel(element("player.title"), "Undertow", timeout: 6) // the song after Snowfield
        waitUntil("still playing after the last loop") { self.isPlaying }
    }

    /// Several loops are listed in time order; ⇧⌘→ / ⇧⌘← move between them.
    func testSeveralLoopsInTimeOrderAndNextPreviousLoop() {
        startSnowfieldWithLoopsPanel()
        addLoop(start: "12", end: "16", plays: "3", pause: "0")
        addLoop(start: "2", end: "5", plays: "3", pause: "0") // added second, listed first
        closeEditor()
        let first = element("loops.row.0")
        let second = element("loops.row.1")
        waitUntil("rows sorted by start time") {
            first.exists && second.exists && first.label.contains("0:02") && second.label.contains("0:12")
        }
        element("loops.row.0.play").click()
        let status = element("loops.status")
        waitForStatus(status, containing: "Loop 1, play 1 of 3")
        app.typeKey(.rightArrow, modifierFlags: [.command, .shift])
        waitForStatus(status, containing: "Loop 2, play 1 of 3")
        waitForPosition("inside loop 2") { $0 >= 12 && $0 <= 16 }
        app.typeKey(.leftArrow, modifierFlags: [.command, .shift]) // < 2 s into the play: previous loop
        waitForStatus(status, containing: "Loop 1, play 1 of 3")
    }

    // MARK: Keyboard and editing

    /// ⌥⌘[ marks the start, ⌥⌘] the end: a loop is created and plays.
    func testMarkingALoopWithKeyboardShortcuts() {
        play("Snowfield")
        showInspector(.loops)
        waitForPosition("a moment into the song") { $0 >= 1 }
        app.typeKey("[", modifierFlags: [.command, .option])
        let start = playbackPosition?.elapsed ?? 0
        waitForPosition("2 s later", timeout: 6) { $0 >= start + 2 }
        app.typeKey("]", modifierFlags: [.command, .option])
        waitFor(element("loops.row.0"), "the new loop")
        waitForStatus(element("loops.status"), containing: "play 1 of")
    }

    /// Removing loops: Delete Loop, then ⌘Z restores it with the same values.
    func testDeleteLoopAndUndoKeepsItsValues() {
        startSnowfieldWithLoopsPanel()
        addLoop(start: "6", end: "9", plays: "4", pause: "1")
        closeEditor()
        let row = element("loops.row.0")
        waitFor(row, "the loop")
        let label = row.label
        row.click()
        let delete = element("loops.editor.delete")
        waitFor(delete, "Delete Loop")
        delete.click()
        waitForDisappearance(row, "the deleted loop")
        app.typeKey("z", modifierFlags: .command)
        waitFor(row, "the loop after undo")
        waitUntil("the restored loop’s values (“\(label)”)") { row.exists && row.label == label }
    }

    // MARK: Helpers

    /// Plays "Snowfield", pauses it at the start and opens the Loops panel.
    private func startSnowfieldWithLoopsPanel() {
        play("Snowfield")
        playPauseButton.click()
        waitUntil("paused") { !self.isPlaying }
        showInspector(.loops)
        waitFor(element("loops.add"), "Add Loop")
    }

    /// Adds a loop with "+" and types its values into the editor (nil = leave the default). The pause is set before
    /// the plays: with a single play the editor hides "Pause between plays".
    private func addLoop(start: String, end: String, plays: String?, pause: String?, file: StaticString = #filePath, line: UInt = #line) {
        let existing = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'loops.row.' AND NOT identifier ENDSWITH '.play'")).count
        if existing > 0 { closeEditor() } // leave the previous loop's fields first
        let add = element("loops.add")
        waitUntil("Add Loop enabled", file: file, line: line) { add.isEnabled && add.isHittable }
        add.click()
        waitUntil("a new loop row", file: file, line: line) {
            self.app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'loops.row.' AND NOT identifier ENDSWITH '.play'")).count == existing + 1
        }
        let startField = element("loops.editor.start")
        waitFor(startField, "the loop editor", file: file, line: line)
        // End first when moving the loop earlier, start first when moving it later (start must stay before end).
        let currentStart = Self.seconds((startField.value as? String) ?? "") ?? 0
        if (Double(start) ?? 0) < currentStart {
            replaceText(in: startField, with: start)
            replaceText(in: element("loops.editor.end"), with: end)
        } else {
            replaceText(in: element("loops.editor.end"), with: end)
            replaceText(in: startField, with: start)
        }
        if let pause { replaceText(in: element("loops.editor.pause"), with: pause) }
        if let plays { replaceText(in: element("loops.editor.plays"), with: plays) }
    }

    /// Clicks a text field, replaces its text and commits with Return. (The editor re-lays out after each commit, so
    /// wait until the field is hittable again.)
    private func replaceText(in field: XCUIElement, with text: String) {
        let identifier = field.identifier.isEmpty ? "" : field.identifier
        XCTAssertTrue(field.waitForExistence(timeout: 5), "field \(identifier)")
        // Query again right before clicking: the field is recreated when the editor re-lays out.
        let fresh = identifier.isEmpty ? field : element(identifier)
        waitUntil("field \(identifier) hittable") { fresh.exists && fresh.isHittable }
        fresh.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text + "\r")
    }

    /// Collapses the editor by clicking the selected row again, so row labels show the summaries.
    private func closeEditor() {
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    private func waitForStatus(
        _ status: XCUIElement, containing text: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line
    ) {
        waitUntil("loop status containing “\(text)” (is “\(status.exists ? status.label : "none")”)", timeout: timeout, file: file, line: line) {
            status.exists && status.label.contains(text)
        }
    }
}
