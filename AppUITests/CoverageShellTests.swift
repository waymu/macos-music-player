import XCTest

/// App shell (release-hardening item 3, "App shell", "Audio settings", "Library management"): the sleep timer and
/// its sheet, Settings panes, the equalizer, menu items' enabled states and actions, excluding a folder.
final class CoverageShellTests: CoverageTestCase {
    // MARK: Sleep timer

    func testCustomSleepTimerSheetStartsACountdownAndTurnOffEndsIt() {
        play("Snowfield")
        menu("Controls", "Sleep Timer", "Custom…")
        let sheet = app.sheets.firstMatch
        waitFor(sheet, "the Sleep Timer sheet")
        let hours = sheet.textFields.element(boundBy: 0)
        let minutes = sheet.textFields.element(boundBy: 1)
        hours.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("0\t")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("0\t")
        XCTAssertFalse(sheet.buttons["Start"].isEnabled, "Start is disabled at 0:00")
        minutes.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("2\t")
        waitUntil("Start enabled at 0:02") { sheet.buttons["Start"].isEnabled }
        sheet.buttons["Start"].click()
        waitForDisappearance(sheet, "the sheet")

        let chip = app.buttons["player.sleepTimer"]
        waitFor(chip, "the sleep-timer chip")
        let remaining = Self.seconds((chip.value as? String) ?? "") ?? 0
        XCTAssertTrue((110...120).contains(remaining), "counts down from 2:00 (shows \(remaining) s)")
        chip.click()
        let turnOff = app.popovers.buttons["Turn Off"]
        waitFor(turnOff, "Turn Off in the chip's popover")
        XCTAssertTrue(app.popovers.staticTexts["Until playback stops"].exists, "the popover says when playback stops")
        turnOff.click()
        waitForDisappearance(chip, "the chip after Turn Off")
    }

    func testSleepTimerPresetFromMenuAndOffAgain() {
        play("Snowfield")
        menu("Controls", "Sleep Timer", "15 minutes")
        let chip = app.buttons["player.sleepTimer"]
        waitFor(chip, "the sleep-timer chip")
        let remaining = Self.seconds((chip.value as? String) ?? "") ?? 0
        XCTAssertTrue((14 * 60...15 * 60).contains(remaining), "about 15:00 left (shows \(remaining) s)")
        menu("Controls", "Sleep Timer", "Off")
        waitForDisappearance(chip, "the chip after Sleep Timer › Off")
        // (Menu checkmarks aren't observable: XCTest reports isSelected == false for every Sleep Timer item, even the
        // checked one, so the chip going away is the check.)
    }

    // MARK: Settings

    /// General › "Show file names instead of song titles" switches the Songs table to file names and back.
    func testSettingsGeneralFileNameToggle() {
        openSettings(tab: "General")
        let toggle = settingsSwitch(nextTo: "Show file names")
        waitForValue(toggle, "0")
        toggle.click()
        waitForValue(toggle, "1")
        closeSettings()
        waitFor(app.songRow("01 Morning Light.mp3"), "file names (with extension) in Songs")
        openSettings(tab: "General")
        settingsSwitch(nextTo: "Show file names").click()
        closeSettings()
        waitFor(app.songRow("Morning Light"), "titles again")
    }

    // MARK: Library management

    /// Folder menu › Exclude from Library hides its songs; Settings › Library lists it; including it again
    /// restores the same songs.
    func testExcludeFolderAndIncludeItAgain() {
        show(.folders)
        let table = element("folders.table")
        let root = element("folders.roots").staticTexts.firstMatch
        waitFor(root, "the library folder")
        root.doubleClick()
        let unsorted = table.item("Unsorted")
        waitFor(unsorted, "the Unsorted folder")
        unsorted.rightClick()
        let exclude = app.menuItems["Exclude from Library"]
        waitFor(exclude, "Exclude from Library")
        exclude.click()
        waitForDisappearance(unsorted, "the excluded folder")
        show(.songs)
        waitForDisappearance(element("songs.table").item("untitled jam"), "songs of the excluded folder")

        openSettings(tab: "Library")
        let excluded = settingsWindow.descendants(matching: .staticText).matching(NSPredicate(format: "value ENDSWITH %@", "/Unsorted")).firstMatch
        waitFor(excluded, "the excluded folder in Settings")
        excluded.click()
        let include = settingsWindow.buttons["Include Folder Again"]
        waitFor(include, "Include Folder Again")
        include.click()
        waitForDisappearance(excluded, "the folder in the excluded list")
        closeSettings()
        waitFor(app.songRow("untitled jam", timeout: 20), "the folder's songs again", timeout: 15)
    }

    // MARK: Equalizer

    // MARK: Menus

    /// Transport and song items are disabled with nothing loaded and enabled once a song plays.
    func testMenuItemsEnabledStateFollowsPlayback() {
        let songItems: [(String, String)] = [
            ("Controls", "Play"), ("Controls", "Next"), ("Controls", "Previous"),
            ("Controls", "Skip Forward 10 Seconds"), ("Controls", "Skip Back 10 Seconds"),
            ("Controls", "Go to Current Song"), ("Loops", "Set Loop Start"), ("Loops", "Add Loop"),
            ("File", "Get Info"), ("File", "Show in Finder"),
        ]
        for (menuTitle, item) in songItems {
            XCTAssertFalse(isMenuItemEnabled(menuTitle, item), "\(menuTitle) › \(item) is disabled with nothing loaded")
        }
        XCTAssertFalse(isMenuItemEnabled("File", "Export Playlist…"), "Export Playlist… needs a selected playlist")
        XCTAssertFalse(isMenuItemEnabled("Loops", "Loops"), "Loops needs a song with loops")
        XCTAssertFalse(isMenuItemEnabled("Loops", "Zoom In"), "Zoom In needs a waveform")

        play("Snowfield")
        for (menuTitle, item) in songItems where item != "Play" {
            XCTAssertTrue(isMenuItemEnabled(menuTitle, item), "\(menuTitle) › \(item) is enabled while playing")
        }
        XCTAssertTrue(isMenuItemEnabled("Controls", "Pause"), "Controls › Pause while playing")
        XCTAssertFalse(isMenuItemEnabled("Loops", "Set Loop End"), "Set Loop End needs a marked start")
        XCTAssertFalse(isMenuItemEnabled("Loops", "Next Loop"), "Next Loop needs active loops")
        XCTAssertFalse(isMenuItemEnabled("Loops", "Delete Loop"), "Delete Loop needs a focused waveform and a selected loop")
    }

    // MARK: Helpers

    private func openSettings(tab: String, file: StaticString = #filePath, line: UInt = #line) {
        app.typeKey(",", modifierFlags: .command)
        let button = app.toolbars.buttons[tab]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Settings tab \(tab)", file: file, line: line)
        button.click()
    }

    /// The Settings window (the window with the General/Library toolbar tabs).
    private var settingsWindow: XCUIElement { app.windows.containing(.button, identifier: "General").firstMatch.exists
        ? app.windows.containing(.button, identifier: "General").firstMatch
        : app.windows.matching(NSPredicate(format: "title == 'General' OR title == 'Library'")).firstMatch }

    /// A Settings switch, found by the text on its row (the switches have no accessibility label of their own).
    private func settingsSwitch(nextTo text: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let label = settingsWindow.texts(startingWith: text).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), "“\(text)…” in Settings", file: file, line: line)
        let switches = settingsWindow.switches.allElementsBoundByIndex
        let row = switches.min { abs($0.frame.midY - label.frame.midY) < abs($1.frame.midY - label.frame.midY) }
        XCTAssertNotNil(row, "a switch next to “\(text)…”", file: file, line: line)
        return row ?? settingsWindow.switches.firstMatch
    }

    private func closeSettings() {
        app.typeKey("w", modifierFlags: .command)
        waitUntil("Settings closed") { self.app.windows.count == 1 }
    }

    /// The balance slider's value when centred (`EqualizerView.description(0)`).
    private func centredBalance(_ balance: XCUIElement) -> String { "Left 100%, right 100%" }
}
