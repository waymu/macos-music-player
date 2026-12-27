import XCTest

/// Main-window layout invariants (the inspector-into-header bug; docs/TEAM.md stability rule 2).
@MainActor
final class LayoutTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
        app = UITest.makeApp()
        app.launch()
        XCTAssertTrue(app.element("songs.table").waitForExistence(timeout: 30), "library loaded")
    }

    override func tearDown() async throws {
        app.terminate()
    }

    /// The inspector starts under the toolbar instead of splitting it: its divider's top edge is at or below the
    /// toolbar's bottom edge. (The inspector's tab picker sits below the toolbar even with the bug, so the divider is
    /// what's checked; as a system `.inspector` column there was no such divider, and the column's splitter started at
    /// the window's top.) Holds with a pushed page, with the sidebar collapsed, and after hiding and showing the
    /// inspector again.
    func testInspectorStartsBelowTheToolbar() {
        showInspector()
        assertInspectorBelowToolbar("Songs")

        app.typeKey("3", modifierFlags: .command) // View › Albums
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile").firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "an album tile")
        tile.click()
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 5), "album detail pushed")
        assertInspectorBelowToolbar("pushed album page")

        app.typeKey("s", modifierFlags: [.command, .control]) // collapse the sidebar
        assertInspectorBelowToolbar("sidebar collapsed")
        app.typeKey("s", modifierFlags: [.command, .control]) // and back

        app.typeKey("u", modifierFlags: [.command, .option]) // hide the inspector…
        XCTAssertTrue(app.element("inspector.tabs").waitForNonExistence(timeout: 5), "inspector hidden")
        showInspector() // …and show it again
        assertInspectorBelowToolbar("inspector shown again")
        XCTAssertNotEqual(app.state, .notRunning)
    }

    /// The layout states the user asked to check: default, sidebar collapsed, inspector hidden, a pushed page, the
    /// minimum size and full screen. Each also checks the inspector against the toolbar, and each is kept as a
    /// screenshot attachment ("layout-<appearance>-<state>") for the layout review. One test per appearance, so full
    /// screen (last) ends with the test's app instead of before a relaunch.
    func testLayoutStatesInLight() { checkLayoutStates(appearance: "light") }

    func testLayoutStatesInDark() { checkLayoutStates(appearance: "dark") }

    private func checkLayoutStates(appearance: String) {
        continueAfterFailure = true // one failed state shouldn't cost the other screenshots
        // Forced, whatever the Mac's own setting: -SMPAppearance is the app's DEBUG hook (the UI polish branch's
        // AppDelegate); -AppleInterfaceStyle can force dark but not light.
        app.terminate()
        app = UITest.makeApp()
        app.launchArguments += ["-SMPAppearance", appearance] + (appearance == "dark" ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launch()
        XCTAssertTrue(app.element("songs.table").waitForExistence(timeout: 30), "library loaded (\(appearance))")
        func shot(_ state: String) {
            let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            attachment.name = "layout-\(appearance)-\(state)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        showInspector()
        assertInspectorBelowToolbar("\(appearance) default")
        shot("1-default")

        app.typeKey("s", modifierFlags: [.command, .control])
        assertInspectorBelowToolbar("\(appearance) sidebar collapsed")
        shot("2-sidebar-collapsed")
        app.typeKey("s", modifierFlags: [.command, .control])

        app.typeKey("u", modifierFlags: [.command, .option])
        XCTAssertTrue(app.element("inspector.tabs").waitForNonExistence(timeout: 5), "inspector hidden (\(appearance))")
        shot("3-inspector-hidden")
        showInspector()

        app.typeKey("3", modifierFlags: .command)
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile").firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "an album tile (\(appearance))")
        tile.click()
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 5), "album detail (\(appearance))")
        assertInspectorBelowToolbar("\(appearance) pushed page")
        shot("4-pushed-page")

        let window = app.windows.firstMatch
        let before = window.frame
        // Drag the bottom-right corner up and left past the minimum (AppKit clamps); the drag ends inside the
        // original frame, away from any screen corner (hot corners).
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: -(before.width - 600), dy: -(before.height - 400))))
        XCTAssertTrue(waitForFrame(of: window) { $0.width < before.width }, "window shrank to its minimum (\(appearance))")
        assertInspectorBelowToolbar("\(appearance) minimum size")
        shot("5-minimum-size")

        // Into full screen and out again (quitting in full screen left the next test's keystrokes going nowhere
        // while the space closed).
        let small = window.frame
        toggleFullScreen()
        XCTAssertTrue(waitForFrame(of: window) { $0.width > small.width + 100 }, "full screen (\(appearance))")
        assertInspectorBelowToolbar("\(appearance) full screen")
        shot("6-full-screen")
        toggleFullScreen()
        XCTAssertTrue(waitForFrame(of: window) { $0.width < small.width + 100 }, "left full screen (\(appearance))")
        XCTAssertNotEqual(app.state, .notRunning)
    }

    // MARK: Helpers

    /// Polls the window's frame (no fixed sleeps) until `condition` holds, up to `timeout`.
    private func waitForFrame(of window: XCUIElement, timeout: TimeInterval = 10, _ condition: (CGRect) -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if condition(window.frame) { return true }
            RunLoop.current.run(until: Date.now.addingTimeInterval(0.2))
        }
        return condition(window.frame)
    }

    /// View › Enter/Exit Full Screen (`toggleFullScreen:`): ⌃⌘F does nothing on macOS 26, and the green button
    /// isn't reachable in full screen.
    private func toggleFullScreen() {
        let menu = app.menuBars.menuBarItems["View"]
        menu.click()
        let toggle = menu.menuItems.matching(identifier: "toggleFullScreen:").firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 3), "View › Enter/Exit Full Screen")
        toggle.click()
    }

    private func showInspector() {
        if !app.element("inspector.tabs").exists { app.typeKey("u", modifierFlags: [.command, .option]) }
        XCTAssertTrue(app.element("inspector.tabs").waitForExistence(timeout: 5), "inspector shown")
    }

    private func assertInspectorBelowToolbar(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let divider = app.element("inspector.divider")
        XCTAssertTrue(divider.waitForExistence(timeout: 5), "the inspector's divider (\(context))", file: file, line: line)
        let toolbarBottom = app.toolbars.firstMatch.frame.maxY
        XCTAssertGreaterThanOrEqual(
            divider.frame.minY, toolbarBottom - 1,
            "\(context): the inspector starts at y=\(divider.frame.minY), above the toolbar's bottom (y=\(toolbarBottom))",
            file: file, line: line
        )
    }
}
