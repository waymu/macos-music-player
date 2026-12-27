import XCTest

/// Base class for the coverage suites (`Coverage*Tests`): every test gets a fresh app on the fixture library
/// (in-memory database, throwaway settings) with the library loaded, so tests are independent of each other and of
/// their order.
///
/// Queries go by accessibility identifier or stay inside a container (a table, list or the player bar), and string
/// operators are never applied to `value` across the whole app: XCUITest evaluates query predicates inside the app,
/// and `BEGINSWITH`/`CONTAINS` on a numeric value (a slider's) throws there.
@MainActor
class CoverageTestCase: XCTestCase {
    var app: XCUIApplication!

    /// A song that's listed once the library has loaded.
    var readySong: String { "Afterglow" }

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
        app = makeApp()
        app.launch()
        waitForLibrary()
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    /// The app to launch; suites with a different setup add launch arguments.
    func makeApp() -> XCUIApplication {
        UITest.makeApp()
    }
}

/// The library sections in the sidebar, with their shortcut and the identifier of their root view.
enum LibrarySection: String, CaseIterable, CustomStringConvertible {
    case songs, artists, albums, genres, folders

    var description: String { rawValue }

    /// ⌘1…⌘5.
    var key: String {
        switch self {
        case .songs: "1"
        case .artists: "2"
        case .albums: "3"
        case .genres: "4"
        case .folders: "5"
        }
    }

    var identifier: String {
        switch self {
        case .songs: "songs.table"
        case .artists: "artists.list"
        case .albums: "albums.grid"
        case .genres: "genres.list"
        case .folders: "folders.roots"
        }
    }
}

/// Inspector tabs and the player-bar buttons that toggle them.
enum InspectorTab: String {
    case queue, lyrics, loops
}

extension CoverageTestCase {
    // MARK: Elements

    func element(_ identifier: String) -> XCUIElement { app.element(identifier) }

    /// The main window (the one with the player bar; Settings and the Equalizer don't have it).
    var mainWindow: XCUIElement { app.windows.containing(.any, identifier: "player.bar").firstMatch }

    var playPauseButton: XCUIElement { app.buttons["player.playPause"] }

    /// The current song's title in the player bar ("" when nothing is loaded).
    var playerTitle: String {
        let title = element("player.title")
        return title.exists ? title.label : ""
    }

    var isPlaying: Bool { playPauseButton.label == "Pause" }

    /// Elapsed seconds (the seek slider's numeric value) and the song's length (the total-time label), or `nil`.
    var playbackPosition: (elapsed: TimeInterval, total: TimeInterval)? {
        let value = app.sliders["player.seek"].value
        let elapsed = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
        let totalButton = mainWindow.buttons["Total time"]
        let total = totalButton.exists ? (totalButton.value as? String).flatMap(Self.seconds) : nil
        guard let elapsed else { return nil }
        return (elapsed, total ?? 0)
    }

    /// Seconds in "m:ss" or "h:mm:ss" (a leading "-" is ignored).
    nonisolated static func seconds(_ text: String) -> TimeInterval? {
        let fields = text.trimmingCharacters(in: CharacterSet(charactersIn: "- ")).split(separator: ":").map { Double($0) }
        guard !fields.isEmpty, fields.allSatisfy({ $0 != nil }) else { return nil }
        return fields.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    // MARK: Waiting

    /// Waits until `condition` holds, polling the UI; fails the test with `description` after `timeout`.
    @discardableResult
    func waitUntil(
        _ description: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
        _ condition: () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out after \(timeout) s waiting for \(description)", file: file, line: line)
                return false
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }

    /// Waits for `element` to exist; fails with `description` otherwise.
    @discardableResult
    func waitFor(
        _ element: XCUIElement, _ description: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line
    ) -> Bool {
        let exists = element.waitForExistence(timeout: timeout)
        XCTAssertTrue(exists, "\(description) should appear", file: file, line: line)
        return exists
    }

    /// Waits for `element` to go away.
    func waitForDisappearance(
        _ element: XCUIElement, _ description: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line
    ) {
        let gone = XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)], timeout: timeout)
        XCTAssertEqual(gone, .completed, "\(description) should disappear", file: file, line: line)
    }

    /// Waits until `element`'s label equals `label`.
    func waitForLabel(
        _ element: XCUIElement, _ label: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line
    ) {
        let predicate = NSPredicate(format: "label == %@", label)
        let result = XCTWaiter.wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
        XCTAssertEqual(result, .completed, "label should become “\(label)” (is “\(element.exists ? element.label : "missing")”)",
                       file: file, line: line)
    }

    /// Waits until `element`'s value reads `value` (numbers compare by their text: switches read "0"/"1").
    func waitForValue(
        _ element: XCUIElement, _ value: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line
    ) {
        waitUntil("value “\(value)” (is “\(Self.text(of: element.value))”)", timeout: timeout, file: file, line: line) {
            Self.text(of: element.value) == value
        }
    }

    /// An accessibility value as text.
    nonisolated static func text(of value: Any?) -> String {
        switch value {
        case let string as String: string
        case let number as NSNumber: number.stringValue
        case .some(let other): "\(other)"
        case nil: ""
        }
    }

    /// The hittable button titled `title`, for alerts whose buttons share a title with other buttons
    /// ("Cancel", "Delete").
    func alertButton(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // Only in windows, sheets and dialogs: the Touch Bar mirrors alert buttons, and its elements can't be clicked.
        let predicate = NSPredicate(format: "label == %@ OR title == %@", title, title)
        let queries = [app.sheets.buttons.matching(predicate), app.dialogs.buttons.matching(predicate), app.windows.buttons.matching(predicate)]
        var button: XCUIElement?
        waitUntil("a hittable “\(title)” button", file: file, line: line) {
            button = queries.lazy.flatMap { $0.allElementsBoundByIndex }.first { $0.exists && $0.isHittable }
            return button != nil
        }
        return button ?? queries[2].firstMatch
    }

    // MARK: Navigation

    func waitForLibrary() {
        XCTAssertTrue(app.songRow(readySong, timeout: 20).waitForExistence(timeout: 15), "the library loads (“\(readySong)”)")
    }

    func show(_ section: LibrarySection, file: StaticString = #filePath, line: UInt = #line) {
        app.typeKey(section.key, modifierFlags: .command)
        XCTAssertTrue(element(section.identifier).waitForExistence(timeout: 10), "\(section) view", file: file, line: line)
    }

    /// Back in the content's navigation stack (the toolbar button, or ⌘[).
    func goBack() {
        let back = app.toolbars.buttons["Back"].firstMatch
        if back.exists, back.isEnabled { back.click() } else { app.typeKey("[", modifierFlags: .command) }
    }

    func showInspector(_ tab: InspectorTab, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.buttons["player.\(tab.rawValue)"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "player.\(tab.rawValue)", file: file, line: line)
        if !toggle.isSelected { toggle.click() }
        XCTAssertTrue(element("inspector.tabs").waitForExistence(timeout: 5), "inspector", file: file, line: line)
    }

    /// Clicks a menu-bar item, e.g. `menu("Controls", "Next")` or `menu("Controls", "Sleep Timer", "15 Minutes")`.
    func menu(_ path: String..., file: StaticString = #filePath, line: UInt = #line) {
        precondition(path.count >= 2)
        app.menuBars.menuBarItems[path[0]].click()
        var container: XCUIElement = app.menuBars.menuBarItems[path[0]]
        for (offset, title) in path.dropFirst().enumerated() {
            let item = container.menuItems[title]
            guard item.waitForExistence(timeout: 5) else {
                XCTFail("menu item \(path.prefix(offset + 2).joined(separator: " › "))", file: file, line: line)
                app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
                return
            }
            if offset == path.count - 2 {
                // A submenu opens a moment after the hover; clicking an item before that misses it.
                if offset > 0 {
                    if !item.isHittable { container.hover() }
                    waitUntil("menu item \(title) hittable", file: file, line: line) { item.isHittable }
                }
                item.click()
            } else {
                item.hover()
            }
            container = item
        }
    }

    /// The enabled state of a menu item; closes the menu again.
    func isMenuItemEnabled(_ menuTitle: String, _ item: String) -> Bool {
        app.menuBars.menuBarItems[menuTitle].click()
        defer { app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) }
        let menuItem = app.menuBars.menuBarItems[menuTitle].menuItems[item]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "menu item \(menuTitle) › \(item)")
        return menuItem.isEnabled
    }

    // MARK: Playback

    /// Double-clicks `title` in Songs (the queue becomes the whole sorted library) and waits until it plays.
    func play(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        show(.songs, file: file, line: line)
        let row = app.songRow(title)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "song “\(title)”", file: file, line: line)
        // In a small window the row can exist below the visible rows; bring it into view first.
        if !row.isHittable { element("songs.table").scrollUntilHittable(row) }
        waitForSettledFrame(row, "song “\(title)”", file: file, line: line)
        row.doubleClick()
        waitForLabel(element("player.title"), title, file: file, line: line)
        waitUntil("“\(title)” playing", file: file, line: line) { self.isPlaying }
    }

    /// Waits until `element` is hittable and its frame has stayed put for half a second. Tables can still move rows
    /// right after they appear (the row height lands after the first layout), and a click computed from a stale
    /// frame hits a neighbouring row.
    func waitForSettledFrame(_ element: XCUIElement, _ description: String, file: StaticString = #filePath, line: UInt = #line) {
        var last = CGRect.null
        var stableSince = Date()
        waitUntil("\(description) settled", file: file, line: line) {
            guard element.exists, element.isHittable else { last = .null; return false }
            let frame = element.frame
            if frame != last { last = frame; stableSince = Date() }
            return Date().timeIntervalSince(stableSince) >= 0.5
        }
    }

    /// Moves the seek slider to `fraction` of the song (seeks on release).
    func seek(to fraction: Double) {
        app.sliders["player.seek"].adjust(toNormalizedSliderPosition: CGFloat(fraction))
    }

    /// Waits until the elapsed time satisfies `condition`.
    func waitForPosition(
        _ description: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
        _ condition: @escaping (TimeInterval) -> Bool
    ) {
        waitUntil("position \(description) (at \(playbackPosition.map { "\($0.elapsed)" } ?? "?") s)", timeout: timeout, file: file, line: line) {
            self.playbackPosition.map { condition($0.elapsed) } ?? false
        }
    }

    // MARK: Checks

    func assertAlive(_ context: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotEqual(app.state, .notRunning, "the app crashed \(context)", file: file, line: line)
        XCTAssertEqual(app.state, .runningForeground, "the app lost focus \(context)", file: file, line: line)
        XCTAssertTrue(mainWindow.exists, "main window gone \(context)", file: file, line: line)
    }
}

extension XCUIElement {
    /// Static texts inside this element whose text (their value) starts with `prefix`. Limited to static texts,
    /// whose values are strings: a string operator on a numeric value throws inside the app.
    func texts(startingWith prefix: String) -> XCUIElementQuery {
        descendants(matching: .staticText).matching(NSPredicate(format: "value BEGINSWITH %@", prefix))
    }

    /// The vertical centre, for comparing row order.
    var midY: CGFloat { frame.midY }

    /// Scrolls this table or list until `target` can be clicked (it may exist but sit outside the visible rows).
    func scrollUntilHittable(_ target: XCUIElement, steps: Int = 12) {
        for deltaY: CGFloat in Array(repeating: -120, count: steps) + Array(repeating: 120, count: steps * 2)
        where !(target.exists && target.isHittable) {
            scroll(byDeltaX: 0, deltaY: deltaY)
        }
    }
}
