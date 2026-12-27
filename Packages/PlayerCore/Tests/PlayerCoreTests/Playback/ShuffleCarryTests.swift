import Foundation
import Testing
@testable import PlayerCore

/// A new queue starts with the playing queue's shuffle mode, and a list played into it starts at the chosen song
/// (user decision 14; deep pass QM-17, PM-7, NAV-5). A queue that already exists keeps its own mode.
@MainActor
@Suite("Shuffle carries into new queues")
struct ShuffleCarryTests {
    static let album = QueueSource(key: "album:a", name: "Album A")
    static let other = QueueSource(key: "other", name: "Other")

    @Test func aNewListQueueTakesTheShuffleModeOfTheQueueThatWasPlaying() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        h.player.play(Array(h.ids[0..<2])) // the migrated queue, not tied to a list
        h.player.setShuffled(true)
        await h.player.play(Array(h.ids[2..<6]), startingAt: 1, in: Self.album)
        #expect(h.player.activeQueue?.source == "album:a", "a new queue for the album")
        #expect(h.player.isShuffled, "inherited (QM-17)")
        #expect(h.player.currentTrack?.id == h.ids[3], "the chosen song plays")
        #expect(h.player.queue.shuffledItems.first?.id == h.player.currentItem?.id, "first, so every other song follows once")
        #expect(h.player.queue.count == 4)
    }

    /// The inherited mode belongs to the new queue: it's saved with it, independent of the queue it came from.
    @Test func theInheritedModeIsTheNewQueuesOwn() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        h.player.play(Array(h.ids[0..<2]))
        h.player.setShuffled(true)
        await h.player.play(Array(h.ids[2..<6]), startingAt: 0, in: Self.album)
        let album = h.player.activeQueueID
        await h.player.switchQueue(to: 1)
        h.player.setShuffled(false) // changing the first queue's mode afterwards…
        await h.player.switchQueue(to: album)
        #expect(h.player.isShuffled, "…leaves the album queue's alone")
    }

    /// NAV-5: Play without a chosen song (the detail's Play button) honors the shuffle mode, as Music.app's Play does.
    @Test func playWithoutAChosenSongShufflesWhenShuffleIsOn() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        h.player.play(Array(h.ids[0..<2]))
        h.player.setShuffled(true)
        await h.player.play(Array(h.ids[2..<6]), in: Self.album)
        #expect(h.player.isShuffled)
        #expect(h.player.currentItem?.id == h.player.queue.shuffledItems.first?.id, "from the top of a fresh shuffled order")
    }

    /// New Queue (⌥⌘N) follows the same rule; a plain play into it keeps the mode.
    @Test func aNewEmptyQueueTakesTheShuffleModeToo() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.player.setShuffled(true)
        _ = try #require(await h.player.newQueue())
        #expect(h.player.isShuffled)
        h.player.play([h.ids[3], h.ids[4]])
        #expect(h.player.isShuffled, "playing into it keeps the inherited mode")
    }

    /// An unshuffled queue gives an unshuffled new queue, starting at the chosen song.
    @Test func anUnshuffledQueueGivesAnUnshuffledNewQueue() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        h.player.play(Array(h.ids[0..<2]))
        await h.player.play(Array(h.ids[2..<6]), startingAt: 2, in: Self.album)
        #expect(!h.player.isShuffled)
        #expect(h.player.currentTrack?.id == h.ids[4])
    }

    /// Replaying a list whose queue exists uses that queue's own mode, not the
    /// mode of the queue that was playing.
    @Test func replayingAnExistingQueueKeepsItsOwnMode() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        await h.player.play(Array(h.ids[0..<3]), startingAt: 0, in: Self.album) // takes over the empty first queue
        await h.player.play([h.ids[5]], in: Self.other)
        h.player.setShuffled(true) // the other queue
        await h.player.play(Array(h.ids[0..<4]), startingAt: 3, in: Self.album) // the album changed
        #expect(!h.player.isShuffled, "the album queue's own mode")
    }
}
