import XCTest

/// The loop editor's waveform (docs/design/loop-waveform-editor.md §9.2). Fixture: "Polar Drift", 30 s (near the top of the list: `play` needs the row on screen).
final class LoopWaveformTests: CoverageTestCase {
    /// The waveform loads (its value drops "Loading") and shows the whole song; loops appear on it. The first loop adds
    /// the header's switch without moving anything below it (ui-polish #35).
    func testWaveformAppears() {
        let lane = openLoadedWaveform()
        saveScreenshot(of: lane, named: "empty")
        XCTAssertTrue(app.staticTexts["No Loops"].exists, "the one-line empty state (ui-polish #38)")
        let top = lane.frame.minY

        let add = element("loops.add")
        waitFor(add, "Add Loop")
        add.click()
        waitFor(element("loops.row.0"), "the new loop's row")
        waitUntil("the waveform to count the loop") { (lane.value as? String)?.contains("1 loop") == true }
        waitFor(element("loops.enabledSwitch"), "the Loops switch")
        XCTAssertEqual(lane.frame.minY, top, accuracy: 0.5, "the header keeps its height when the switch appears")
        saveScreenshot(of: lane, named: "one-loop")
    }

    /// Dragging across the waveform leaves a draft; Add Loop makes it a loop with those times (commit 6).
    func testCreateLoopByDragging() {
        let lane = openLoadedWaveform()
        drag(on: lane, from: 6, to: 18)
        let add = element("loops.waveform.addSelection")
        waitFor(add, "the inline Add Loop button")
        saveScreenshot(of: lane, named: "draft")
        add.click()
        waitFor(element("loops.row.0"), "the new loop's row")
        assertField("loops.editor.start", near: 6)
        assertField("loops.editor.end", near: 18)
        saveScreenshot(of: lane, named: "dragged-loop")
    }

    /// Dragging the selected loop's end edge changes its end, as one undo step (commit 6).
    func testAdjustAnEdge() {
        let lane = openLoadedWaveform()
        drag(on: lane, from: 6, to: 16)
        element("loops.waveform.addSelection").click()
        waitFor(element("loops.row.0"), "the new loop's row")
        assertField("loops.editor.end", near: 16)
        drag(on: lane, from: 16, to: 21) // the selected loop's end edge
        assertField("loops.editor.end", near: 21)
        app.menuBars.menuBarItems["Edit"].click()
        let undo = app.menuBars.menuItems.matching(identifier: "undo:").firstMatch
        waitFor(undo, "Edit › Undo")
        print("EDIT MENU after the edge drag: \(undo.title)")
        app.typeKey(.escape, modifierFlags: [])
        // One undo step per drag: ⌘Z puts the end back.
        point(on: lane, at: 25).click() // keyboard focus in the waveform, away from the loop
        app.typeKey("z", modifierFlags: .command)
        assertField("loops.editor.end", near: 16)
    }

    /// Delete Loop from the waveform's context menu removes the loop; ⌘Z brings it back (commit 6).
    func testDeleteFromTheContextMenuAndUndo() {
        let lane = openLoadedWaveform()
        drag(on: lane, from: 6, to: 16)
        element("loops.waveform.addSelection").click()
        let row = element("loops.row.0")
        waitFor(row, "the new loop's row")
        point(on: lane, at: 11).rightClick()
        let delete = lane.menuItems["Delete Loop"] // the context menu's, not Loops › Delete Loop
        waitFor(delete, "Delete Loop in the waveform's menu")
        delete.click()
        waitForDisappearance(row, "the deleted loop's row")
        app.typeKey("z", modifierFlags: .command)
        waitFor(element("loops.row.0"), "the loop back after Undo")
    }

    /// Loops › Zoom In twice narrows the visible range; Zoom to Fit brings the whole song back (commit 8).
    func testZoomViaMenu() {
        let lane = openLoadedWaveform()
        XCTAssertFalse(isMenuItemEnabled("Loops", "Zoom Out"), "Zoom Out is disabled when fitted")
        menu("Loops", "Zoom In")
        menu("Loops", "Zoom In")
        waitUntil("the visible range to narrow to about 7.5 s") { (visibleSpan(lane) ?? 30) < 9 }
        saveScreenshot(of: lane, named: "zoomed")
        XCTAssertTrue(isMenuItemEnabled("Loops", "Zoom Out"), "Zoom Out is enabled when zoomed in")
        menu("Loops", "Zoom to Fit")
        waitUntil("the whole song again") { (lane.value as? String)?.hasPrefix("Showing 0:00 to 0:30") == true }
    }

    /// With the waveform focused, Set Start to Playhead … Set End to Playhead makes a loop (the marking path, commit 8).
    func testKeyboardViaMenu() {
        let lane = openLoadedWaveform()
        point(on: lane, at: 5).click() // focus (and seek)
        menu("Loops", "Set Start to Playhead")
        sleep(2)
        menu("Loops", "Set End to Playhead")
        waitFor(element("loops.row.0"), "the loop made by marking")
    }

    /// The waveform's unmodified keys don't leak into text fields once the focus moves on (reviewer, commit 8).
    func testKeysDontLeakIntoFields() {
        let lane = openLoadedWaveform()
        drag(on: lane, from: 6, to: 16)
        element("loops.waveform.addSelection").click()
        waitFor(element("loops.row.0"), "the new loop's row")
        point(on: lane, at: 11).rightClick()
        let rename = lane.menuItems["Rename"]
        waitFor(rename, "Rename in the waveform's menu")
        rename.click()
        let name = element("loops.editor.name")
        waitFor(name, "the name field")
        name.click() // focus moves from the waveform to the field
        name.typeKey("a", modifierFlags: .command) // select the default text
        name.typeText("ab f\r")
        waitUntil("the typed name") { (name.value as? String) == "ab f" || element("loops.row.0").label.contains("ab f") }
        XCTAssertFalse(element("loops.row.1").exists, "no loop was added by A/B")
    }

    /// A 4 s loop playing 3 times: its waveform element's value counts the plays (accessibility, commit 9). (After the
    /// last play the next song starts, so the loop must be long enough to watch two counts.)
    func testCountAdvances() {
        let lane = openLoadedWaveform()
        drag(on: lane, from: 4, to: 8)
        element("loops.waveform.addSelection").click()
        waitFor(element("loops.row.0"), "the new loop's row")
        let loop = element("loops.waveform.loop.0")
        waitFor(loop, "the loop's waveform element")
        var seen: [String] = []
        let counts = { () -> String in
            let value = loop.value as? String ?? "nil"
            if seen.last != value { seen.append(value) }
            return value
        }
        var first = 0
        waitUntil("a play count", timeout: 6) {
            let value = counts()
            first = (1...3).first { value.contains("Playing, \($0) of 3") } ?? 0
            return first > 0 && first < 3
        }
        let advanced = waitUntil("play \(first + 1) of 3", timeout: 8) { counts().contains("Playing, \(first + 1) of 3") }
        if !advanced { print("LOOP VALUES seen: \(seen)") }
        XCTAssertTrue(element("loops.waveform.loop.0.end").exists, "the loop's end edge is adjustable")
    }

    /// Loops › Edit Loops… opens the window; a loop made there shows in the panel; the window reopens with the same
    /// frame (commit 10).
    func testEditLoopsWindow() {
        _ = openLoadedWaveform()
        menu("Loops", "Edit Loops…")
        let window = app.windows["loopEditor"] // the scene id; its title is "Loops – <song>"
        waitFor(window, "the Edit Loops window")
        let lane = window.descendants(matching: .any).matching(identifier: "loops.waveform").firstMatch
        waitFor(lane, "the window's waveform")
        waitUntil("the window's waveform to load", timeout: 10) { (lane.value as? String)?.hasPrefix("Showing 0:00 to 0:30") == true }
        saveScreenshot(of: window, named: "editor-window")
        drag(on: lane, from: 6, to: 16)
        let add = window.descendants(matching: .any).matching(identifier: "loops.waveform.addSelection").firstMatch
        waitFor(add, "the window's Add Loop button")
        add.click()
        let panelRow = mainWindow.descendants(matching: .any).matching(identifier: "loops.row.0").firstMatch
        waitFor(panelRow, "the loop in the panel too")
        let frame = window.frame
        window.typeKey("w", modifierFlags: .command)
        waitForDisappearance(window, "the Edit Loops window")
        menu("Loops", "Edit Loops…")
        waitFor(window, "the Edit Loops window again")
        XCTAssertEqual(window.frame.width, frame.width, accuracy: 2, "same width")
        XCTAssertEqual(window.frame.height, frame.height, accuracy: 2, "same height")
        window.typeKey("w", modifierFlags: .command)
    }

    // MARK: Helpers

    /// The visible span in seconds from the waveform's value ("Showing 0:03 to 0:11, …").
    private func visibleSpan(_ lane: XCUIElement) -> Double? {
        guard let value = lane.value as? String, value.hasPrefix("Showing ") else { return nil }
        let parts = value.dropFirst("Showing ".count).split(separator: ",").first?.components(separatedBy: " to ")
        guard let parts, parts.count == 2, let from = Self.seconds(parts[0]), let to = Self.seconds(parts[1]) else { return nil }
        return to - from
    }

    /// Plays the 30 s fixture (Polar Drift), shows Loops and waits for the waveform to load.
    private func openLoadedWaveform() -> XCUIElement {
        play("Polar Drift")
        showInspector(.loops)
        let lane = element("loops.waveform")
        waitFor(lane, "the waveform")
        waitUntil("the waveform to load", timeout: 10) { (lane.value as? String)?.hasPrefix("Showing 0:00 to 0:30") == true }
        return lane
    }

    /// The point over `time` on the 30 s song at fit: x = lane.minX + 6 + t / 30 × (width − 12) (design §9.2).
    private func point(on lane: XCUIElement, at time: Double) -> XCUICoordinate {
        let width = lane.frame.width
        return lane.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.6))
            .withOffset(CGVector(dx: 6 + time / 30 * (width - 12), dy: 0))
    }

    private func drag(on lane: XCUIElement, from start: Double, to end: Double) {
        point(on: lane, at: start).press(forDuration: 0.1, thenDragTo: point(on: lane, at: end))
    }

    /// Checks that a loop editor time field shows about `seconds` (± 1 s).
    private func assertField(_ identifier: String, near seconds: Double, file: StaticString = #filePath, line: UInt = #line) {
        let field = element(identifier)
        waitFor(field, identifier, file: file, line: line)
        waitUntil("\(identifier) near \(seconds) s", file: file, line: line) {
            guard let value = field.value as? String, let shown = Self.seconds(value) else { return false }
            return abs(shown - seconds) <= 1
        }
    }

    /// Saves a PNG of `element` in the runner's temporary folder for a visual check, and logs its path.
    private func saveScreenshot(of element: XCUIElement, named name: String) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "loop-waveform-\(name).png")
        do {
            try element.screenshot().pngRepresentation.write(to: url)
            print("SCREENSHOT \(name): \(url.path)")
        } catch {
            print("SCREENSHOT \(name) not saved: \(error)")
        }
        let window = app.windows.firstMatch.screenshot()
        try? window.pngRepresentation.write(to: url.deletingLastPathComponent().appending(path: "loop-waveform-window-\(name).png"))
        let attachment = XCTAttachment(screenshot: window)
        attachment.name = "window-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
