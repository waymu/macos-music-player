import XCTest

/// Shared XCUITest helpers for the fixture library (`scripts/make-fixtures.sh`).
///
/// SwiftUI exposes `List`/`Table` as outlines whose cells are combined elements, and only on-screen rows
/// exist in the accessibility tree. Find rows by label or value ("Title" or "Title, subtitle") and scroll
/// tables until the row shows up.
@MainActor
enum UITest {
    /// The fixture library (`scripts/make-fixtures.sh`).
    static let fixtureFolder = "/private/tmp/SimpleMusicPlayerFixtures"

    /// A throwaway, fixture-backed app: in-memory database, fresh settings, no restored windows.
    static func makeApp(libraryFolder: String = fixtureFolder) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-SMPInMemoryDatabase", "YES",
            "-SMPEphemeralDefaults", "YES",
            "-SMPLibraryFolder", libraryFolder,
            "-ApplePersistenceIgnoreState", "YES",
            // Uncaught exceptions crash (with a report) instead of being swallowed, which can leave the app wedged.
            "-NSApplicationCrashOnExceptions", "YES",
        ]
        // Extra launch arguments for diagnostic runs, e.g. `TEST_RUNNER_SMP_UITEST_EXTRA_ARGS="-Flag YES" xcodebuild test…`.
        if let extra = ProcessInfo.processInfo.environment["SMP_UITEST_EXTRA_ARGS"] {
            app.launchArguments += extra.split(separator: " ").map(String.init)
        }
        return app
    }
}

@MainActor
extension XCTestCase {
    /// Windows of other processes that overlap the app count as UI interruptions. A system alert (for example a
    /// "quit unexpectedly" report from another process, or a permission prompt) is dismissed with a button that
    /// grants nothing; transient HUDs (a display utility's brightness overlay) fade on their own, so they are waited
    /// out. Either way the element is logged, so a run's log says what got in the way.
    func waitOutTransientOverlays() {
        dismissCrashReportAlerts()
        addUIInterruptionMonitor(withDescription: "Other processes' alerts and overlays") { element in
            // Only alerts are inspected. Anything else (a transient HUD, or one of the app's own windows that XCTest
            // flags as covering a menu or popover) is waited out without queries: querying a window while it changes
            // fails the test ("No matches found for Element at index …").
            guard [.dialog, .alert, .sheet].contains(element.elementType) else {
                print("UI interruption: waiting out a covering element (type \(element.elementType.rawValue))")
                Thread.sleep(forTimeInterval: 2)
                return true
            }
            let buttons = element.buttons.allElementsBoundByIndex
            let texts = element.staticTexts.allElementsBoundByIndex.map { $0.value as? String ?? $0.label }
            // Alert buttons carry their text as the title, not the label (a crash report's Reopen/Report…/Ignore).
            @MainActor func name(_ button: XCUIElement) -> String { button.label.isEmpty ? button.title : button.label }
            print("UI interruption: '\(element.label)' \(texts) buttons \(buttons.map(name))")
            let safe = ["Ignore", "Cancel", "Done", "Deny", "Don't Allow", "Don’t Allow", "Don't Open", "Don’t Open", "Not Now", "Close", "Later", "Dismiss"]
            let names = buttons.map(name).filter { !$0.isEmpty && !["Help", "info"].contains($0) }
            if let button = buttons.first(where: { safe.contains(name($0)) }) ?? (names == ["OK"] ? buttons.first { name($0) == "OK" } : nil) {
                button.click()
                return true
            }
            Thread.sleep(forTimeInterval: 2)
            return true
        }
    }
}

@MainActor
extension XCTestCase {
    /// A "… quit unexpectedly" alert left by an earlier crash (of any build, from any run) floats over every window:
    /// screenshots show it and hit tests can land on it, and the interruption monitor only acts once a test touches
    /// something under it. Dismiss it with Ignore before a test starts; the crash itself stays in the crash reports.
    func dismissCrashReportAlerts() {
        let center = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
        // Not running at all on a fresh machine (CI); querying it then fails the test.
        guard center.state == .runningBackground || center.state == .runningForeground else { return }
        for alert in center.dialogs.allElementsBoundByIndex {
            let texts = alert.staticTexts.allElementsBoundByIndex.map { ($0.value as? String) ?? $0.label }
            guard texts.contains(where: { $0.hasSuffix("quit unexpectedly.") }) else { continue }
            print("Dismissing a crash report alert: \(texts.first ?? "")")
            alert.buttons.allElementsBoundByIndex.first { $0.title == "Ignore" || $0.label == "Ignore" }?.click()
        }
    }
}

@MainActor
extension XCUIApplication {
    /// The first element with this accessibility identifier, whatever its type.
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any)[identifier].firstMatch
    }

    /// The text of a row labelled `title` inside the element with `identifier`.
    func item(_ title: String, in identifier: String) -> XCUIElement {
        element(identifier).item(title)
    }

    /// A text labelled `title` anywhere in the app.
    func anyItem(_ title: String) -> XCUIElement {
        descendants(matching: .any).matching(XCUIElement.labelPredicate(title)).firstMatch
    }

    /// The sidebar outline (library sections and playlists).
    var sidebar: XCUIElement {
        outlines.matching(NSPredicate(format: "label == %@", "Sidebar")).firstMatch
    }

    /// The Songs table row for `title`, scrolled into view if needed.
    func songRow(_ title: String, timeout: TimeInterval = 15) -> XCUIElement {
        let table = element("songs.table")
        let row = table.item(title)
        if table.waitForExistence(timeout: timeout), !row.waitForExistence(timeout: 2) {
            table.scrollUntilExists(row)
        }
        return row
    }
}

@MainActor
extension XCUIElement {
    /// Matches "Title" exactly, or a combined row "Title, …", in the label or value.
    nonisolated static func labelPredicate(_ title: String) -> NSPredicate {
        let prefix = title + ","
        // The value prefix match is limited to static text: XCUITest evaluates the predicate inside the app, and
        // BEGINSWITH on a numeric value (a slider's or splitter's) throws there. AppKit swallows the exception and
        // the app's main run loop stops serving queries, so every later query times out.
        return NSPredicate(
            format: "label == %@ OR value == %@ OR label BEGINSWITH %@ OR (elementType == %d AND value BEGINSWITH %@)",
            title, title, prefix, XCUIElement.ElementType.staticText.rawValue, prefix
        )
    }

    /// The descendant labelled `title` (see ``labelPredicate(_:)``).
    func item(_ title: String) -> XCUIElement {
        descendants(matching: .any).matching(Self.labelPredicate(title)).firstMatch
    }

    /// Scrolls this scrollable element down, then up, until `target` exists.
    func scrollUntilExists(_ target: XCUIElement, steps: Int = 12) {
        for deltaY: CGFloat in Array(repeating: -120, count: steps) + Array(repeating: 120, count: steps * 2) where !target.exists {
            scroll(byDeltaX: 0, deltaY: deltaY)
        }
    }
}

extension XCUIApplication {
    /// The item `title` of the open context (or pop-up) menu. The menu bar's items are always in the accessibility
    /// tree too, and the Song menu repeats the song context menu's titles (Play Next, Add to Queue, Add to Playlist,
    /// …), so `menuItems[title]` can match two. The open menu's item is the hittable one (a closed menu's aren't),
    /// so this waits up to `timeout` for it.
    func contextMenuItem(_ title: String, timeout: TimeInterval = 5) -> XCUIElement {
        let matches = menuItems.matching(NSPredicate(format: "title == %@ OR label == %@", title, title))
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let open = matches.allElementsBoundByIndex.first(where: { $0.isHittable }) { return open }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return matches.firstMatch
    }
}
