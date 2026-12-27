import XCTest

/// Stop After Current Song and the sleep timer's Finish Current Song (v1.1.0 parity asks), played through: the
/// existing ParityTests check the menu, chip and sheet; these check what playback actually does. The timer tests use a
/// 1-minute custom timer, so each takes about a minute and a half.
final class CoverageSleepTimerTests: CoverageTestCase {
    /// Controls › Stop After Current Song: playback stops when the song ends, on that same song at 0:00 (deep pass
    /// T1, Android PM-5), and the chip goes away.
    func testStopAfterCurrentSongStopsAtTheEndOfTheSong() {
        play("Afterglow")
        menu("Controls", "Stop After Current Song")
        let chip = app.buttons["player.sleepTimer"]
        waitFor(chip, "the stop chip")
        seek(to: 0.92)
        waitUntil("playback stopped at the end of the song", timeout: 10) { !self.isPlaying }
        waitForDisappearance(chip, "the chip after stopping")
        waitForLabel(element("player.title"), "Afterglow") // the same song stays current
        XCTAssertFalse(isPlaying, "still stopped")
        waitForPosition("back at the start of the song") { $0 < 1 }
    }

    /// With Finish Current Song, the song that's playing when the timer runs out plays to its end, then playback
    /// pauses on that song at 0:00 (Android SLP-5).
    func testFinishCurrentSongLetsTheSongEndAfterTheTimer() {
        play("Afterglow")
        startCustomTimer(minutes: 1, finishCurrentSong: true)
        let chip = app.buttons["player.sleepTimer"]
        // When it runs out, the timer hands over to Stop After Current Song (the chip says so).
        waitUntil("the timer ran out into Stop After Current Song", timeout: 75) {
            chip.exists && chip.label == "Stop After Current Song"
        }
        XCTAssertTrue(isPlaying, "the current song keeps playing after the timer runs out")
        let finishing = playerTitle
        waitUntil("paused once the song ended", timeout: 35) { !self.isPlaying }
        waitForDisappearance(chip, "the chip once playback stopped")
        XCTAssertEqual(playerTitle, finishing, "stopped on the song that was finishing")
        waitForPosition("back at the start of the song") { $0 < 1 }
    }

    /// Without Finish Current Song, playback pauses as soon as the timer runs out.
    func testTimerWithoutFinishCurrentSongPausesRightAway() {
        play("Afterglow")
        startCustomTimer(minutes: 1, finishCurrentSong: false)
        let chip = app.buttons["player.sleepTimer"]
        waitUntil("the timer ran out", timeout: 75) { !chip.exists }
        waitUntil("paused right away", timeout: 2) { !self.isPlaying }
    }

    // MARK: Helpers

    /// Controls › Sleep Timer › Custom…, `minutes` with the Finish checkbox as given, Start.
    private func startCustomTimer(minutes: Int, finishCurrentSong: Bool, file: StaticString = #filePath, line: UInt = #line) {
        menu("Controls", "Sleep Timer", "Custom…", file: file, line: line)
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the Sleep Timer sheet", file: file, line: line)
        let fields = sheet.textFields
        fields.element(boundBy: 0).click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("0\t")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("\(minutes)\t")
        let finish = sheet.checkBoxes["Finish the current song"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5), "the Finish checkbox", file: file, line: line)
        if (Self.text(of: finish.value) == "1") != finishCurrentSong { finish.click() }
        waitForValue(finish, finishCurrentSong ? "1" : "0", file: file, line: line)
        sheet.buttons["Start"].click()
        waitForDisappearance(sheet, "the sheet", file: file, line: line)
        waitFor(app.buttons["player.sleepTimer"], "the timer chip", file: file, line: line)
    }
}
