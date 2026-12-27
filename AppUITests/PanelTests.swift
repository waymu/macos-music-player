import XCTest

/// Collapsing and resizing the panels (docs/TEAM.md stability rule 2): the sidebar and the inspector collapse from
/// the toolbar, the shortcut and the View menu; the library's list panes resize by their divider; and all of it is
/// remembered across relaunches. Runs on scratch settings that survive a relaunch (not the user's), started over by
/// each test's first launch.
final class PanelTests: CoverageTestCase {
    private static let scratchState = "PanelTests"

    override func makeApp() -> XCUIApplication {
        let app = UITest.makeApp()
        app.launchArguments += ["-SMPScratchState", Self.scratchState, "-SMPResetScratchState", "YES"]
        return app
    }

    func testInspectorCollapsesFromToolbarShortcutAndMenu() {
        let tabs = element("inspector.tabs")
        waitFor(tabs, "the inspector at first launch")
        let button = app.toolbars.buttons["toolbar.inspector"].firstMatch // listed twice (item and its view)
        waitFor(button, "the toolbar's inspector button")
        button.click()
        waitForDisappearance(tabs, "the inspector (toolbar)")
        button.click()
        waitFor(tabs, "the inspector (toolbar)")
        app.typeKey("i", modifierFlags: [.command, .option])
        waitForDisappearance(tabs, "the inspector (⌥⌘I)")
        menu("View", "Show Inspector")
        waitFor(tabs, "the inspector (View › Show Inspector)")
        menu("View", "Hide Inspector")
        waitForDisappearance(tabs, "the inspector (View › Hide Inspector)")
    }

    func testSidebarCollapsesFromToolbarShortcutAndMenu() {
        waitUntil("the sidebar at first launch") { self.isSidebarShown }
        app.typeKey("s", modifierFlags: [.command, .control])
        waitUntil("the sidebar hidden (⌃⌘S)") { !self.isSidebarShown }
        menu("View", "Show Sidebar")
        waitUntil("the sidebar shown (View › Show Sidebar)") { self.isSidebarShown }
        // The system's own toggle; its label varies by release ("Sidebar", "Hide Sidebar"), so match loosely.
        let toggle = app.toolbars.buttons
            .matching(NSPredicate(format: "(label CONTAINS[c] 'sidebar' OR identifier CONTAINS[c] 'sidebar') AND identifier != 'toolbar.inspector'"))
            .firstMatch
        let labels = app.toolbars.buttons.allElementsBoundByIndex.map { "\($0.identifier)|\($0.label)" }
        waitFor(toggle, "the toolbar's sidebar button (toolbar buttons: \(labels))")
        toggle.click()
        waitUntil("the sidebar hidden (toolbar)") { !self.isSidebarShown }
        toggle.click()
        waitUntil("the sidebar shown (toolbar)") { self.isSidebarShown }
    }

    /// Dragged list and inspector widths, the collapsed sidebar and the hidden inspector all come back after a
    /// relaunch; a double-click on a divider restores the default width.
    func testPanelLayoutIsRememberedAcrossRelaunch() {
        show(.artists)
        let start = listWidth("artists")
        let divider = element("artists.divider")
        let grab = divider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grab.press(forDuration: 0.2, thenDragTo: grab.withOffset(CGVector(dx: 100, dy: 0)))
        waitUntil("the Artists list wider by 100 pt (\(start) → \(listWidth("artists")))") {
            abs(self.listWidth("artists") - (start + 100)) <= 3
        }
        let dragged = listWidth("artists")
        let inspectorStart = inspectorWidth
        let inspectorGrab = element("inspector.divider").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        inspectorGrab.press(forDuration: 0.2, thenDragTo: inspectorGrab.withOffset(CGVector(dx: -60, dy: 0)))
        waitUntil("the inspector wider by 60 pt (\(inspectorStart) → \(inspectorWidth))") {
            abs(self.inspectorWidth - (inspectorStart + 60)) <= 3
        }
        let inspectorDragged = inspectorWidth
        app.typeKey("i", modifierFlags: [.command, .option])
        waitForDisappearance(element("inspector.tabs"), "the inspector")
        app.typeKey("s", modifierFlags: [.command, .control])
        waitUntil("the sidebar hidden") { !self.isSidebarShown }

        app.terminate()
        app = UITest.makeApp()
        app.launchArguments += ["-SMPScratchState", Self.scratchState]
        app.launch()
        waitForLibrary()
        XCTAssertFalse(element("inspector.tabs").exists, "the inspector stays hidden")
        XCTAssertFalse(isSidebarShown, "the sidebar stays hidden")
        show(.artists)
        XCTAssertEqual(listWidth("artists"), dragged, accuracy: 2, "the Artists list keeps its width")
        // Each pane has its own width.
        show(.genres)
        XCTAssertEqual(listWidth("genres"), start, accuracy: 2, "the Genres list keeps the default width")
        show(.artists)

        element("artists.divider").doubleClick()
        waitUntil("the default width again (\(listWidth("artists")))") { abs(self.listWidth("artists") - start) <= 2 }

        app.typeKey("i", modifierFlags: [.command, .option])
        waitFor(element("inspector.tabs"), "the inspector")
        XCTAssertEqual(inspectorWidth, inspectorDragged, accuracy: 2, "the inspector keeps its width")
        element("inspector.divider").doubleClick()
        waitUntil("the inspector's default width again (\(inspectorWidth))") { abs(self.inspectorWidth - inspectorStart) <= 2 }
    }

    // MARK: Helpers

    /// One snapshot, so the sidebar can't vanish between the existence check and the frame read (VM runs).
    private var isSidebarShown: Bool {
        guard let sidebar = try? app.sidebar.snapshot() else { return false }
        return sidebar.frame.width > 50 && app.sidebar.isHittable
    }

    /// From the inspector's divider to the window's trailing edge.
    private var inspectorWidth: Double {
        mainWindow.frame.maxX - element("inspector.divider").frame.maxX
    }

    /// The list pane's width in a master–detail section: from the list's leading edge to the divider.
    private func listWidth(_ section: String) -> Double {
        element("\(section).divider").frame.minX - element("\(section).list").frame.minX
    }
}
