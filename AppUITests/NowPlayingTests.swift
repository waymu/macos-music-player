import XCTest

/// The Now Playing tab (theme T-P1, deep pass MP-9): big artwork (click: play or pause), the title, and an action row
/// with favorite, Sleep Timer, Equalizer and the song menu. View › Show Now Playing is ⌥⌘P.
final class NowPlayingTests: CoverageTestCase {
    func testNothingPlayingSaysSo() {
        showNowPlaying()
        waitFor(element("nowPlaying.empty"), "the tab's “Not Playing” state")
        XCTAssertFalse(element("nowPlaying.artwork").exists, "no artwork without a song")
    }

    func testArtworkClickPausesAndPlays() {
        play("Afterglow")
        showNowPlaying()
        let artwork = element("nowPlaying.artwork")
        waitFor(artwork, "the artwork")
        let shot = XCTAttachment(screenshot: mainWindow.screenshot()) // for the UI polish review
        shot.name = "now-playing-tab"
        shot.lifetime = .keepAlways
        add(shot)
        artwork.click()
        waitUntil("paused by the artwork") { !self.isPlaying }
        artwork.click()
        waitUntil("playing again") { self.isPlaying }
    }

    func testFavoriteButtonToggles() {
        play("Afterglow")
        showNowPlaying()
        let favorite = element("nowPlaying.favorite")
        waitFor(favorite, "the favorite button")
        XCTAssertEqual(favorite.label, "Add to Favorites")
        favorite.click()
        waitUntil("now a favorite") { favorite.label == "Remove from Favorites" }
        favorite.click()
        waitUntil("not a favorite again") { favorite.label == "Add to Favorites" }
    }

    func testSleepTimerMenuStartsATimer() {
        play("Afterglow")
        showNowPlaying()
        let button = element("nowPlaying.sleepTimer")
        waitFor(button, "the Sleep Timer button")
        button.click()
        for item in ["Custom…", "Finish Current Song"] {
            waitFor(button.menuItems[item], "“\(item)” in its menu, as in Controls › Sleep Timer")
        }
        button.menuItems["15 minutes"].click()
        waitFor(app.buttons["player.sleepTimer"], "the timer's chip in the player bar")
        menu("Controls", "Sleep Timer", "Off")
        waitForDisappearance(app.buttons["player.sleepTimer"], "the chip after Off")
    }

    func testEqualizerButtonOpensTheEqualizer() {
        play("Afterglow")
        showNowPlaying()
        let button = element("nowPlaying.equalizer")
        waitFor(button, "the Equalizer button")
        button.click()
        waitFor(element("equalizer.enabled"), "the Equalizer window")
        app.typeKey("w", modifierFlags: .command)
    }

    func testMoreMenuIsTheSongMenu() {
        play("Afterglow")
        showNowPlaying()
        let more = element("nowPlaying.more")
        waitFor(more, "the “…” menu")
        more.click()
        let getInfo = more.menuItems["Get Info"]
        waitFor(getInfo, "Get Info in the current song's menu")
        getInfo.click()
        waitFor(app.sheets.firstMatch, "Get Info for the current song")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    private func showNowPlaying(file: StaticString = #filePath, line: UInt = #line) {
        if !element("nowPlaying").exists { app.typeKey("p", modifierFlags: [.command, .option]) }
        waitFor(element("nowPlaying"), "the Now Playing tab", file: file, line: line)
    }
}
