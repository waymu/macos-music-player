import XCTest

/// Playback and the queue (release-hardening item 3, "Playback"). Playing from Songs makes the queue the whole
/// library in title order: Afterglow, Boardwalk, Cactus Flower, City at 3AM, Dune Sea, Été Indien, …
/// Fixture songs are 24–30 s long.
final class CoveragePlaybackTests: CoverageTestCase {
    // MARK: Transport

    func testPlayPauseNextAndPreviousFollowTheQueue() {
        play("Boardwalk")
        playPauseButton.click()
        waitUntil("paused") { !self.isPlaying }
        app.typeKey(" ", modifierFlags: [])
        waitUntil("playing again after Space") { self.isPlaying }
        app.buttons["player.next"].click()
        waitForLabel(element("player.title"), "Cactus Flower")
        app.typeKey(.rightArrow, modifierFlags: .command)
        waitForLabel(element("player.title"), "City at 3AM")
        // Previous within 15 s of the start goes to the previous song.
        app.buttons["player.previous"].click()
        waitForLabel(element("player.title"), "Cactus Flower")
        app.typeKey(.leftArrow, modifierFlags: .command)
        waitForLabel(element("player.title"), "Boardwalk")
        XCTAssertTrue(isPlaying, "skipping keeps playing")
    }

    /// Previous after 15 s restarts the current song instead.
    func testPreviousAfterFifteenSecondsRestartsTheSong() {
        play("Snowfield") // 30 s
        seek(to: 0.7)
        waitForPosition("past 15 s") { $0 > 15 }
        app.buttons["player.previous"].click()
        waitForPosition("back at the start") { $0 < 3 }
        XCTAssertEqual(playerTitle, "Snowfield", "the same song restarts")
    }

    func testSeekSliderSkipKeysAndRemainingTime() {
        play("Snowfield") // 30 s
        playPauseButton.click()
        waitUntil("paused") { !self.isPlaying }
        seek(to: 0.5)
        waitForPosition("about half way") { abs($0 - 15) <= 2 }
        let afterSeek = playbackPosition?.elapsed ?? 0
        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        waitForPosition("10 s later") { abs($0 - (afterSeek + 10)) <= 1 }
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        waitForPosition("10 s earlier") { abs($0 - afterSeek) <= 1 }
        XCTAssertFalse(isPlaying, "seeking while paused stays paused")

        let total = mainWindow.buttons["Total time"]
        waitFor(total, "the total-time button")
        total.click()
        let remaining = mainWindow.buttons["Remaining time"]
        waitFor(remaining, "the remaining-time button")
        XCTAssertTrue((remaining.value as? String)?.hasPrefix("-") == true, "remaining time reads “-m:ss”")
        remaining.click()
        waitFor(mainWindow.buttons["Total time"], "the total-time button again")
    }

    // MARK: Repeat and shuffle

    func testRepeatButtonCyclesAndContextMenuOffersStopAfterCurrent() {
        play("Afterglow")
        let repeatButton = app.buttons["player.repeat"]
        waitForValue(repeatButton, "Repeat Off")
        for expected in ["Repeat All", "Repeat One", "Repeat Off"] {
            repeatButton.click()
            waitForValue(repeatButton, expected)
        }
        repeatButton.rightClick()
        let stopAfter = app.menuItems["Stop After Current Song"]
        waitFor(stopAfter, "“Stop After Current Song” in the context menu")
        stopAfter.click()
        waitForValue(repeatButton, "Stop After Current Song")
        repeatButton.click()
        waitForValue(repeatButton, "Repeat Off")
    }

    /// Repeat One replays the song at its end; Stop After Current Song stops there.
    func testRepeatOneReplaysAndStopAfterCurrentStops() {
        play("Afterglow")
        menu("Controls", "Repeat", "One")
        waitForValue(app.buttons["player.repeat"], "Repeat One")
        seek(to: 0.95)
        waitForPosition("restarted by Repeat One", timeout: 8) { $0 < 3 }
        XCTAssertEqual(playerTitle, "Afterglow", "Repeat One stays on the song")
        XCTAssertTrue(isPlaying, "and keeps playing")

        menu("Controls", "Repeat", "Stop After Current Song")
        waitForValue(app.buttons["player.repeat"], "Stop After Current Song")
        seek(to: 0.95)
        waitUntil("stopped at the end of the song", timeout: 8) { !self.isPlaying }
    }

    func testShuffleTogglesFromButtonAndMenu() {
        play("Afterglow")
        let shuffle = app.buttons["player.shuffle"]
        waitForValue(shuffle, "Off")
        shuffle.click()
        waitForValue(shuffle, "On")
        XCTAssertEqual(playerTitle, "Afterglow", "turning shuffle on keeps the current song")
        menu("Controls", "Shuffle")
        waitForValue(shuffle, "Off")
    }

    // MARK: Gapless

    /// At the end of a song the next one starts on its own, without stopping (gapless scheduling).
    func testNextSongStartsAtTheEndWithoutStopping() {
        play("Mirage")
        seek(to: 0.92)
        waitForLabel(element("player.title"), "Morning Light", timeout: 8)
        XCTAssertTrue(isPlaying, "still playing after the transition")
        waitForPosition("the new song from its start") { $0 < 4 }
    }

    // MARK: Volume and speed

    func testMuteButtonTogglesAndVolumeKeysWork() {
        play("Afterglow")
        let mute = mainWindow.buttons["Mute"]
        waitFor(mute, "the Mute button")
        mute.click()
        let unmute = mainWindow.buttons["Unmute"]
        waitFor(unmute, "the Unmute button after muting")
        unmute.click()
        waitFor(mainWindow.buttons["Mute"], "the Mute button after unmuting")
        // ⌘↓ ten times reaches 0 (muted), ⌘↑ brings it back.
        for _ in 0..<11 { app.typeKey(.downArrow, modifierFlags: .command) }
        waitFor(mainWindow.buttons["Unmute"], "muted at volume 0")
        app.typeKey(.upArrow, modifierFlags: .command)
        waitFor(mainWindow.buttons["Mute"], "audible again after ⌘↑")
    }

    func testSpeedPopoverStepsAndResets() {
        play("Afterglow")
        let speed = app.buttons["player.speed"]
        waitFor(speed, "the speed button")
        speed.click()
        let faster = app.popovers.buttons["Faster"]
        waitFor(faster, "the Faster button")
        for _ in 0..<5 { faster.click() } // 0.05 each
        waitForValue(speed, "1.25×")
        app.popovers.buttons["Reset"].click()
        waitForValue(speed, "1.00×")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        menu("Controls", "Playback Speed", "1.5×")
        waitForValue(speed, "1.50×")
        XCTAssertTrue(isPlaying, "changing the speed keeps playing")
    }

    // MARK: Queue

    func testQueueRemoveUndoAndRedo() {
        play("Afterglow")
        showInspector(.queue)
        let queue = element("queue.list")
        let boardwalk = queue.item("Boardwalk")
        waitFor(boardwalk, "“Boardwalk” in the queue")
        waitFor(mainWindow.texts(startingWith: "25 songs").firstMatch, "the queue summary")
        boardwalk.click()
        app.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        waitForDisappearance(boardwalk, "“Boardwalk” after ⌫")
        waitFor(mainWindow.texts(startingWith: "24 songs").firstMatch, "the summary after removing a song")
        app.typeKey("z", modifierFlags: .command)
        waitFor(boardwalk, "“Boardwalk” after undo")
        app.typeKey("z", modifierFlags: [.command, .shift])
        waitForDisappearance(boardwalk, "“Boardwalk” after redo")
        XCTAssertEqual(playerTitle, "Afterglow", "editing the queue doesn't change the current song")
    }

    func testPlayNextAndAddToQueueFromSongMenu() {
        play("Afterglow")
        showInspector(.queue)
        let queue = element("queue.list")
        songMenuItem("Snowfield", "Play Next").click()
        let snowfield = queue.item("Snowfield")
        waitUntil("“Snowfield” right after the current song") {
            snowfield.exists && queue.item("Boardwalk").exists && snowfield.midY < queue.item("Boardwalk").midY
                && snowfield.midY > queue.item("Afterglow").midY
        }
        songMenuItem("Glacier Song", "Add to Queue").click()
        app.buttons["player.next"].click()
        waitForLabel(element("player.title"), "Snowfield") // Play Next took effect
    }

    func testQueueReorderByDragging() {
        play("Afterglow")
        showInspector(.queue)
        let queue = element("queue.list")
        let cactus = queue.item("Cactus Flower")
        let boardwalk = queue.item("Boardwalk")
        waitFor(cactus, "“Cactus Flower” in the queue")
        // Drop on the top edge of "Boardwalk" (inserts above it).
        cactus.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: boardwalk.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
        waitUntil("“Cactus Flower” moved above “Boardwalk”") { cactus.midY < boardwalk.midY }
        app.buttons["player.next"].click()
        waitForLabel(element("player.title"), "Cactus Flower")
    }

    /// Clear Queue empties it; undo brings it back.
    func testClearQueueAndUndo() {
        play("Afterglow")
        showInspector(.queue)
        let actions = mainWindow.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Queue Actions")).firstMatch
        waitFor(actions, "the queue actions menu")
        actions.click()
        let clear = app.menuItems["Clear Queue"]
        waitFor(clear, "Clear Queue")
        clear.click()
        waitFor(mainWindow.staticTexts["Queue Is Empty"], "the empty queue")
        app.typeKey("z", modifierFlags: .command)
        waitFor(element("queue.list").item("Boardwalk"), "the queue after undo")
    }

    // MARK: Helpers

    /// A song's context-menu item in Songs (the menu is left open for the caller to click).
    private func songMenuItem(_ title: String, _ item: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        show(.songs, file: file, line: line)
        let row = app.songRow(title)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "song “\(title)”", file: file, line: line)
        row.rightClick()
        let menuItem = app.menuItems[item]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "“\(item)” in the song menu", file: file, line: line)
        return menuItem
    }
}
