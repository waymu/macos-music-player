import Foundation
import Testing
@testable import PlayerCore

/// Playing a list again (docs/design/queues.md, Decisions 1a–1c; deep pass QM-5, QM-6, QM-7): its unedited queue is
/// reused and brought up to date; a queue the user edited is kept, and the list gets a new queue. No cap on the
/// number of queues (user decision 13).
@MainActor
@Suite("Queue replay rules")
struct QueueReplayTests {
    static let album = QueueSource(key: "album:a", name: "Album A")
    static let folder = QueueSource(key: "folder:/m", name: "m")
    static let songs = QueueSource(key: "songs", name: "Songs")
    static let other = QueueSource(key: "other", name: "Other")

    /// Plays `trackIDs` in `source`, applies `edit`, then plays another list so that `source`'s queue is no longer
    /// active. Returns `source`'s queue id. The harness needs at least 6 tracks (the other list plays the last one).
    private func playThenLeave(
        _ h: PlayerHarness, _ trackIDs: [Track.ID], startingAt index: Int? = 0, in source: QueueSource,
        edit: (PlayerHarness) -> Void = { _ in }
    ) async -> QueueSummary.ID {
        await h.player.play(trackIDs, startingAt: index, in: source)
        let id = h.player.activeQueueID
        edit(h)
        await h.player.play([h.ids[h.ids.count - 1]], in: Self.other)
        return id
    }

    // MARK: An unedited queue is brought up to date (QM-5)

    @Test func replayingAnUneditedQueueWhoseListGainedASongRefreshesIt() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let queueID = await playThenLeave(h, [h.ids[0], h.ids[1], h.ids[2]], in: Self.folder)
        let count = h.player.queues.count
        await h.player.play([h.ids[0], h.ids[1], h.ids[2], h.ids[3]], startingAt: 1, in: Self.folder)
        #expect(h.player.activeQueueID == queueID, "the same queue")
        #expect(h.player.queues.count == count, "no new queue")
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1], h.ids[2], h.ids[3]], "3 → 4 songs")
        #expect(h.player.currentTrack?.id == h.ids[1], "from the chosen song")
        #expect(h.player.isPlaying)
    }

    @Test func replayingAnUneditedQueueWhoseListWasReorderedPlaysTheNewOrder() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let queueID = await playThenLeave(h, Array(h.ids[0..<4]), in: Self.songs)
        let resorted = [h.ids[3], h.ids[2], h.ids[1], h.ids[0]] // Songs re-sorted, or a playlist reordered
        await h.player.play(resorted, startingAt: 1, in: Self.songs)
        #expect(h.player.activeQueueID == queueID)
        #expect(h.player.queue.items.map(\.trackID) == resorted)
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.fake.nextURL == h.url(1), "and plays on in the new order")
    }

    @Test func aRefreshKeepsTheQueuesShuffleModeWithTheChosenSongFirst() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let queueID = await playThenLeave(h, [h.ids[0], h.ids[1], h.ids[2]], in: Self.folder) { h in
            h.player.setShuffled(true) // not an edit
        }
        await h.player.play([h.ids[0], h.ids[1], h.ids[2], h.ids[3]], startingAt: 1, in: Self.folder)
        #expect(h.player.activeQueueID == queueID)
        #expect(h.player.queue.count == 4, "refreshed")
        #expect(h.player.isShuffled, "keeping the queue's own shuffle mode")
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.queue.shuffledItems.first?.id == h.player.currentItem?.id)
    }

    @Test func replayingAnUnchangedShuffledQueueKeepsItsOrderAndJumps() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let songs = Array(h.ids[0..<5])
        var order: [QueueItem] = []
        let queueID = await playThenLeave(h, songs, in: Self.album) { h in
            h.player.setShuffled(true)
            order = h.player.queue.shuffledItems
        }
        await h.player.play(songs, startingAt: 3, in: Self.album)
        #expect(h.player.activeQueueID == queueID)
        #expect(h.player.isShuffled)
        #expect(h.player.queue.shuffledItems == order, "the shuffled order is kept")
        #expect(h.player.currentTrack?.id == h.ids[3])
        #expect(h.player.isPlaying)
    }

    @Test func aListWithASongTwiceJumpsToTheChosenRow() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let list = [h.ids[0], h.ids[1], h.ids[0], h.ids[2]] // a playlist with a song twice
        let queueID = await playThenLeave(h, list, in: Self.folder)
        let items = try await h.db.loadQueue(id: queueID).items
        await h.player.play(list, startingAt: 2, in: Self.folder)
        #expect(h.player.activeQueueID == queueID)
        #expect(h.player.currentItem?.id == items[2].id, "the third row, not the first copy")
    }

    // MARK: An edited queue is kept, and the list gets a new queue (QM-6; user decision 12)

    @Test func replayingAnEditedQueueKeepsItAndMakesANewQueueForTheList() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let songs = Array(h.ids[0..<4])
        var edited: [QueueItem] = []
        let albumQueue = await playThenLeave(h, songs, in: Self.album) { h in
            h.player.moveQueueItems(fromOffsets: [3], toOffset: 0) // the user reorders it
            edited = h.player.queue.items
        }
        let before = h.player.queues.count
        await h.player.play(songs, startingAt: 2, in: Self.album)
        let fresh = try #require(h.player.activeQueue)
        #expect(fresh.id != albumQueue, "a new queue for the list")
        #expect(h.player.queues.count == before + 1)
        #expect(fresh.name == "Album A")
        #expect(fresh.source == "album:a")
        #expect(!fresh.isEdited)
        #expect(h.player.queue.items.map(\.trackID) == songs, "in the list's order")
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.player.isPlaying)
        await h.player.flushQueueSave()
        #expect(try await h.db.loadQueue(id: albumQueue).items == edited, "the edited queue is untouched")
        let old = try #require(h.player.queues.first { $0.id == albumQueue })
        #expect(old.source == "album:a", "it keeps its source (Show in Library)")
        #expect(old.isEdited)
    }

    @Test func replayingAnEditedQueueNoLongerOverwritesItsEdits() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let albumQueue = await playThenLeave(h, [h.ids[0], h.ids[1], h.ids[2]], in: Self.album) { h in
            h.player.addToQueue([h.ids[4]])
        }
        await h.player.play([h.ids[0], h.ids[1], h.ids[2], h.ids[3]], startingAt: 3, in: Self.album) // the album grew
        #expect(h.player.activeQueueID != albumQueue)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1], h.ids[2], h.ids[3]])
        #expect(h.player.currentTrack?.id == h.ids[3])
        await h.player.flushQueueSave()
        #expect(try await h.db.loadQueue(id: albumQueue).items.map(\.trackID) == [h.ids[0], h.ids[1], h.ids[2], h.ids[4]],
                "the user's edit survives")
    }

    @Test func replayingThePlayingEditedQueueAlsoMakesANewQueue() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let songs = Array(h.ids[0..<4])
        await h.player.play(songs, startingAt: 0, in: Self.album)
        let albumQueue = h.player.activeQueueID
        h.player.playNext([h.ids[5]])
        await h.player.play(songs, startingAt: 1, in: Self.album) // double-click in the album while it plays
        #expect(h.player.activeQueueID != albumQueue)
        #expect(h.player.queue.items.map(\.trackID) == songs)
        #expect(h.player.currentTrack?.id == h.ids[1])
    }

    @Test func theNewQueueForTheListIsReusedNextTime() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let songs = Array(h.ids[0..<4])
        let edited = await playThenLeave(h, songs, in: Self.album) { h in h.player.playNext([h.ids[4]]) }
        await h.player.play(songs, startingAt: 0, in: Self.album)
        let fresh = h.player.activeQueueID
        #expect(fresh != edited)
        let count = h.player.queues.count
        await h.player.play([h.ids[5]], in: Self.other)
        await h.player.play(songs, startingAt: 1, in: Self.album)
        #expect(h.player.activeQueueID == fresh, "the unedited queue, not the edited one")
        #expect(h.player.queues.count == count)
    }

    @Test(arguments: QueueEditedStateTests.Edit.allCases.filter { $0 != .clear })
    func eachEditMakesTheNextReplayUseANewQueue(_ edit: QueueEditedStateTests.Edit) async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let songs = Array(h.ids[0..<4])
        let edited = await playThenLeave(h, songs, in: Self.album) { edit.apply(to: $0) }
        await h.player.play(songs, startingAt: 1, in: Self.album)
        #expect(h.player.activeQueueID != edited, "\(edit) marks the queue Edited")
    }

    @Test func aMergedQueueIsLeftAloneByAReplay() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        await h.player.play([h.ids[1]], in: Self.folder)
        let folder = h.player.activeQueueID
        await h.player.play([h.ids[0]], startingAt: 0, in: Self.album)
        let album = h.player.activeQueueID
        await h.player.mergeQueues([folder], into: album)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1]])
        await h.player.play([h.ids[5]], in: Self.other)
        await h.player.play([h.ids[0]], startingAt: 0, in: Self.album)
        #expect(h.player.activeQueueID != album)
    }

    @Test func shuffleRenameAndLibraryRemovalsKeepTheQueueReusable() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let queueID = await playThenLeave(h, Array(h.ids[0..<4]), in: Self.album) { h in
            h.player.setShuffled(true)
            h.player.setShuffled(false)
        }
        await h.player.renameQueue(queueID, to: "Road Trip")
        try await h.db.deleteTracks([h.ids[3]])
        var library = h.library
        library[h.ids[3]] = nil
        h.player.setLibrary(library)
        await h.player.play(Array(h.ids[0..<3]), startingAt: 1, in: Self.album) // the album without the deleted song
        #expect(h.player.activeQueueID == queueID)
    }

    // MARK: No cap (user decision 13)

    @Test func queuesAreNeverDroppedAutomatically() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        for n in 0..<12 { // the first list takes over the empty migrated queue, the other eleven make queues
            await h.player.play([h.ids[n % 3]], in: QueueSource(key: "album:\(n)", name: "Album \(n)"))
        }
        #expect(h.player.queues.count == 12, "Android keeps 10; we keep them all")
        #expect(try await h.db.fetchQueues().count == 12)
    }
}
