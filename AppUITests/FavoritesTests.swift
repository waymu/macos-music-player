import XCTest

/// Favorites show in every list (deep pass FAV-4): a liked song's row reads "Favorite" in the Songs table and the
/// queue, and stops when it's unliked.
final class FavoritesTests: CoverageTestCase {
    func testALikedSongReadsFavoriteInTheSongsTableAndTheQueue() {
        play(readySong)
        let heart = app.buttons["player.favorite"]
        waitFor(heart, "the player bar's heart")
        heart.click()

        let favoriteCell = element("songs.table").descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "\(readySong), Favorite")).firstMatch
        waitFor(favoriteCell, "the Songs row reading “\(readySong), Favorite”")
        // For review (UI polish #22): the playing row, selected by the double-click, with its heart.
        let shot = XCTAttachment(screenshot: element("songs.table").screenshot())
        shot.name = "favorites-playing-row-selected"
        shot.lifetime = .keepAlways
        add(shot)
        showInspector(.queue)
        let queueRow = element("queue.list").descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "\(readySong), Favorite")).firstMatch
        waitFor(queueRow, "the queue row reading “\(readySong), Favorite…”")

        heart.click()
        waitForDisappearance(favoriteCell, "the Songs row's “Favorite”")
        waitForDisappearance(queueRow, "the queue row's “Favorite”")
    }
}
