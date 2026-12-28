import XCTest

/// Base for the v2 UI suite (docs/v2-tests.md). Each test opens a copy of the fixture course on a throwaway store.
///
/// Fixture (scripts/make-fixtures.sh, "Course"), in list order: "1 Greetings" 27 s, "2 Numbers" 24 s, "10 Shopping"
/// 25 s, "broken" (not audio), then Lesson 1's "1 Dialogue" 30 s, "2 Review" 28 s and Lesson 1/Extra's "1 Bonus" 30 s,
/// then "さくら" 24 s. "notes.txt" isn't listed.
@MainActor
class PracticeTestCase: XCTestCase {
    var app: XCUIApplication!

    static let course = UITest.fixtureFolder + "/Course"

    /// Whether `setUp` opens the course (the first-launch test doesn't).
    var opensCourse: Bool { true }

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
        app = makeApp()
        app.launch()
        if opensCourse { waitFor(row("1 Greetings"), "the fixture course", timeout: 15) }
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    func makeApp() -> XCUIApplication {
        UITest.makeApp(folder: opensCourse ? Self.course : nil)
    }

    // MARK: Elements

    func element(_ identifier: String) -> XCUIElement { app.element(identifier) }

    /// A sidebar folder by name: its row's text. Not `item(_:)`: the outline's groups carry names too.
    func sidebarFolder(_ name: String) -> XCUIElement { element("sidebar.list").staticTexts[name] }

    /// A row of the track list by name (its label is the name, or "name, Lesson 1, 2 minutes 10 seconds, 3 loops").
    func row(_ name: String) -> XCUIElement { element("tracks.list").item(name) }

    /// The names of the track list's rows on screen, in order.
    var trackNames: [String] {
        element("tracks.list").descendants(matching: .any).matching(identifier: "tracks.row").allElementsBoundByIndex
            .map { String($0.label.split(separator: ",", maxSplits: 1).first ?? "") }
    }

    /// An element's value as text ("0.9 times", "2 s", "1" for a ticked checkbox).
    func value(_ identifier: String) -> String {
        let value = element(identifier).value
        return (value as? String) ?? (value as? NSNumber)?.stringValue ?? ""
    }

    /// A text element's text: its label, else its value.
    func text(_ identifier: String) -> String {
        let element = element(identifier)
        guard element.exists else { return "" }
        return element.label.isEmpty ? value(identifier) : element.label
    }

    // MARK: Waiting

    @discardableResult
    func waitFor(
        _ element: XCUIElement, _ description: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line
    ) -> Bool {
        let exists = element.waitForExistence(timeout: timeout)
        XCTAssertTrue(exists, "\(description) should appear", file: file, line: line)
        return exists
    }

    func waitForDisappearance(_ element: XCUIElement, _ description: String, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil("\(description) to go away", file: file, line: line) { !element.exists }
    }

    /// Polls `condition`; fails with `description` after `timeout`.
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

    // MARK: The track list

    /// Opens a subfolder or plays a file: select the row, then Return. A click and Return rather than a double-click:
    /// a row can still move right after it appears, and the second click of a double-click lands on its neighbour.
    func open(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = row(name)
        waitFor(row, "“\(name)” in the list", file: file, line: line)
        waitUntil("“\(name)” clickable", file: file, line: line) { row.isHittable }
        row.click()
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
    }

    /// Plays `name` from the list and waits until it's playing.
    func play(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        open(name, file: file, line: line)
        waitForTitle(name, file: file, line: line)
        waitUntil("“\(name)” playing", file: file, line: line) { self.isPlaying }
    }

    // MARK: The practice bar

    /// Play/Pause is labelled with what a press does: "Pause" while playing.
    var isPlaying: Bool { element("bar.playPause").label == "Pause" }

    /// The playing file's name; "" before the first (the bar is one line then).
    var barTitle: String { text("bar.title") }

    func waitForTitle(_ title: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil("“\(title)” in the bar (is “\(barTitle)”)", timeout: timeout, file: file, line: line) { self.barTitle == title }
    }

    func pause(file: StaticString = #filePath, line: UInt = #line) {
        if isPlaying { element("bar.playPause").click() }
        waitUntil("paused", file: file, line: line) { !self.isPlaying }
    }

    /// The playing file's place and length, from the bar's elapsed and remaining times.
    var position: (elapsed: TimeInterval, total: TimeInterval)? {
        guard let elapsed = Self.seconds(value("bar.elapsed")), let remaining = Self.seconds(value("bar.remaining")) else { return nil }
        return (elapsed, elapsed + remaining)
    }

    /// Waits until the waveform is there and the file's length is known.
    func waitForWaveform(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(element("bar.waveform"), "the waveform", file: file, line: line)
        waitUntil("the file's length", timeout: 10, file: file, line: line) { (self.position?.total ?? 0) > 0 }
    }

    /// The point at `fraction` of the waveform's width, halfway down.
    func waveformPoint(_ fraction: Double) -> XCUICoordinate {
        element("bar.waveform").coordinate(withNormalizedOffset: CGVector(dx: fraction, dy: 0.5))
    }

    /// Moves the playhead with a click on the waveform (where there's no loop).
    func seek(to fraction: Double) { waveformPoint(fraction).click() }

    /// A drag across the waveform, which makes a loop right away.
    func dragLoop(from start: Double, to end: Double) {
        waveformPoint(start).press(forDuration: 0.1, thenDragTo: waveformPoint(end))
    }

    /// Presses a stepper's − or + until the number in its value is `target`. The buttons are "<identifier>.less" and
    /// ".more" unless given (speed: bar.slower and bar.faster).
    func setStepper(
        _ identifier: String, to target: Double, less: String? = nil, more: String? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for _ in 0..<40 {
            guard let current = Self.number(in: value(identifier)), abs(current - target) > 0.001 else { break }
            element(current < target ? more ?? "\(identifier).more" : less ?? "\(identifier).less").click()
            waitUntil("\(identifier) to change from \(current)", file: file, line: line) { Self.number(in: self.value(identifier)) != current }
        }
        XCTAssertEqual(Self.number(in: value(identifier)), target, identifier, file: file, line: line)
    }

    /// Polls the loops status line until `condition` holds, recording each text it shows on the way.
    func watchStatus(
        until description: String, timeout: TimeInterval, seen: inout [String], file: StaticString = #filePath, line: UInt = #line,
        _ condition: (String) -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let status = text("loops.status")
            if seen.last != status { seen.append(status) }
            if condition(status) { return }
            guard Date() < deadline else {
                XCTFail("Timed out after \(timeout) s waiting for \(description); the status showed \(seen)", file: file, line: line)
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    // MARK: Parsing

    /// Seconds in "m:ss", "m:ss.s" or "h:mm:ss" (a leading "−" or "-" is ignored).
    nonisolated static func seconds(_ text: String) -> TimeInterval? {
        let fields = text.trimmingCharacters(in: CharacterSet(charactersIn: "−- ")).split(separator: ":").map { Double($0) }
        guard !fields.isEmpty, fields.allSatisfy({ $0 != nil }) else { return nil }
        return fields.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// The first number in `text` ("1.25 times" → 1.25, "2 s" → 2).
    nonisolated static func number(in text: String) -> Double? {
        let scanner = Scanner(string: text)
        scanner.charactersToBeSkipped = CharacterSet.decimalDigits.union(CharacterSet(charactersIn: ".")).inverted
        return scanner.scanDouble()
    }

    /// The start and end of a loop's part ("0:31.2 – 0:35.8").
    nonisolated static func part(_ text: String) -> (start: TimeInterval, end: TimeInterval)? {
        let times = text.components(separatedBy: "–").map { $0.trimmingCharacters(in: .whitespaces) }
        guard times.count == 2, let start = seconds(times[0]), let end = seconds(times[1]) else { return nil }
        return (start, end)
    }
}
