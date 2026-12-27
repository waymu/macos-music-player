import Foundation
import Testing
@testable import PlayerCore

/// Multiple queues (docs/design/queues.md): playing from a list plays in that list's queue; switching keeps
/// each queue's songs, order, shuffle and position; delete and merge are undoable.
@MainActor
@Suite("Multiple queues")
struct MultipleQueuesTests {
    static let album = QueueSource(key: "album:a", name: "Album A")
    static let folder = QueueSource(key: "folder:/m", name: "m")

    @Test func startsWithTheMigratedQueue() async throws {
        let h = try await PlayerHarness.make()
        #expect(h.player.queues.map(\.id) == [1])
        #expect(h.player.activeQueue?.name == QueueSummary.firstQueueName)
    }

    // MARK: Playing from a list

    @Test func playingAListCreatesItsQueueAndKeepsTheOtherOne() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        h.player.play(Array(h.ids[0..<3]), startingAt: 1) // the migrated queue, not tied to a source
        let first = h.player.queue.items

        await h.player.play(Array(h.ids[3..<6]), startingAt: 1, in: Self.album)
        let album = try #require(h.player.activeQueue)
        #expect(album.id != 1)
        #expect(album.name == "Album A")
        #expect(album.source == "album:a")
        #expect(h.player.currentTrack?.id == h.ids[4])
        #expect(h.player.isPlaying)
        await h.player.flushQueueSave()
        #expect(try await h.db.loadQueue(id: 1).items == first, "the other queue is untouched")
    }

    @Test func replayingASourceSwitchesBackAndJumpsToTheChosenSong() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        let songs = Array(h.ids[0..<4])
        await h.player.play(songs, startingAt: 0, in: Self.album)
        let albumQueue = h.player.activeQueueID
        let items = h.player.queue.items
        await h.player.play([h.ids[5]], in: Self.folder)
        #expect(h.player.activeQueueID != albumQueue)

        await h.player.play(songs, startingAt: 2, in: Self.album)
        #expect(h.player.activeQueueID == albumQueue, "no duplicate queue")
        #expect(h.player.queues.count == 2)
        #expect(h.player.queue.items == items, "the same queue, not refilled")
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.player.isPlaying)
    }

    /// Parity PM-8 in a list's queue: a broken song is skipped to the next one whether the list is played the first
    /// time (new queue), its row is double-clicked (the queue exists: a jump), or its Play button is used again.
    @Test func playingAListSkipsABrokenSongInItsQueue() async throws {
        let h = try await PlayerHarness.make(trackCount: 4)
        h.player.play([h.ids[3]]) // something else in the migrated queue, so the album gets a queue of its own
        h.fake.failingURLs = [h.url(0)]
        let album = Array(h.ids[0..<3])
        await h.player.play(album, startingAt: 0, in: Self.album)
        #expect(h.player.activeQueue?.source == "album:a")
        #expect(h.player.currentTrack?.id == h.ids[1], "the first playable song starts")
        #expect(h.player.isPlaying)
        #expect(h.player.unplayableTrackIDs == [h.ids[0]])

        await h.player.play(album, startingAt: 2, in: Self.album)
        #expect(h.player.currentTrack?.id == h.ids[2])
        await h.player.play(album, startingAt: 0, in: Self.album) // double-click on the broken row
        #expect(h.player.currentTrack?.id == h.ids[1], "skipped to the song after it")
        #expect(h.player.isPlaying)

        await h.player.play(album, in: Self.album) // the album's Play button again
        #expect(h.player.currentTrack?.id == h.ids[1], "skipped again")
        #expect(h.player.isPlaying)
        #expect(h.player.queues.count == 2, "no duplicate queue")
    }

    @Test func replayingASourceWithANewSongRefreshesItsQueue() async throws {
        let h = try await PlayerHarness.make(trackCount: 4)
        await h.player.play([h.ids[0], h.ids[1]], startingAt: 0, in: Self.folder)
        let queueID = h.player.activeQueueID
        await h.player.play([h.ids[0], h.ids[1], h.ids[2]], startingAt: 2, in: Self.folder) // the folder gained a song
        #expect(h.player.activeQueueID == queueID)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1], h.ids[2]])
        #expect(h.player.currentTrack?.id == h.ids[2])
    }

    @Test func anEmptyActiveQueueIsFilledInsteadOfAddingAnother() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play(h.ids, in: Self.album)
        #expect(h.player.queues.map(\.id) == [1], "the empty migrated queue was reused")
        #expect(h.player.activeQueue?.name == "Album A")
        #expect(h.player.activeQueue?.source == "album:a")

        let workout = try #require(await h.player.newQueue(named: "Workout"))
        await h.player.play(h.ids, in: Self.folder)
        #expect(h.player.activeQueueID == workout)
        #expect(h.player.activeQueue?.name == "Workout", "a name the user chose is kept")
        #expect(h.player.activeQueue?.source == "folder:/m")
    }

    @Test func oneOffSourcesAlwaysGetANewQueue() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        let selection = QueueSource(key: nil, name: "Songs (2)")
        await h.player.play([h.ids[0], h.ids[1]], in: selection)
        await h.player.play([h.ids[0], h.ids[1]], in: selection)
        #expect(h.player.queues.count == 3)
    }

    @Test func shufflingASourceReshufflesItsQueue() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play(h.ids, in: Self.album, shuffled: true)
        #expect(h.player.isShuffled)
        #expect(h.player.queue.shuffledItems.first?.id == h.player.currentItem?.id)
    }

    // MARK: Switching

    @Test func switchingAwayAndBackRestoresEverything() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        h.player.play(Array(h.ids[0..<4]), startingAt: 2)
        h.player.setShuffled(true)
        let firstItems = h.player.queue.items
        let firstShuffled = h.player.queue.shuffledItems
        let firstCurrent = h.player.currentItem?.id
        h.fake.currentTime = 77

        let second = try #require(await h.player.newQueue(named: "Second"))
        #expect(h.player.activeQueueID == second)
        #expect(h.player.queue.isEmpty)
        #expect(h.player.currentTrack == nil)
        #expect(!h.player.isPlaying, "an empty queue has nothing to play")

        h.player.play([h.ids[4], h.ids[5]])
        #expect(h.player.isShuffled, "a new queue starts with the playing queue's mode (ShuffleCarryTests)")
        h.player.setShuffled(false) // and the mode is the new queue's own

        await h.player.switchQueue(to: 1)
        #expect(h.player.queue.items == firstItems)
        #expect(h.player.queue.shuffledItems == firstShuffled)
        #expect(h.player.isShuffled)
        #expect(h.player.currentItem?.id == firstCurrent)
        #expect(h.fake.currentTime == 77, "resumes where it was left")
        #expect(h.player.isPlaying, "music was playing, so the other queue plays on")
    }

    @Test func switchingStraightBackReadsTheQueueThatWasJustParked() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 2) // its debounced save hasn't run yet
        h.fake.currentTime = 50
        _ = try #require(await h.player.newQueue())
        await h.player.switchQueue(to: 1)
        #expect(h.player.queue.items.map(\.trackID) == h.ids)
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.fake.currentTime == 50)
    }

    @Test func relaunchRestoresTheActiveQueueAndKeepsTheOthers() async throws {
        let defaults = UserDefaults(suiteName: "queues-\(UUID().uuidString)")!
        let h = try await PlayerHarness.make(defaults: defaults)
        h.player.play(h.ids, startingAt: 1)
        await h.player.play([h.ids[3], h.ids[4]], startingAt: 1, in: Self.album)
        let album = h.player.activeQueueID
        h.fake.currentTime = 30
        h.player.pause()
        await h.player.saveState()

        let restored = try await PlayerHarness.make(defaults: defaults, db: h.db)
        #expect(restored.player.activeQueueID == album)
        #expect(Set(restored.player.queues.map(\.name)) == [QueueSummary.firstQueueName, "Album A"])
        #expect(restored.player.currentTrack?.id == h.ids[4])
        #expect(restored.fake.currentTime == 30)
        await restored.player.switchQueue(to: 1)
        #expect(restored.player.queue.items.map(\.trackID) == h.ids)
        #expect(restored.player.currentTrack?.id == h.ids[1])
    }

    // MARK: Delete

    @Test func deletingThePlayingQueueStopsAndSelectsTheMostRecentOne() async throws {
        let h = try await PlayerHarness.make()
        h.player.play([h.ids[0]])
        await h.player.play([h.ids[1]], in: Self.folder)
        let folder = h.player.activeQueueID
        await h.player.play([h.ids[2]], in: Self.album) // the folder queue was used last
        let album = h.player.activeQueueID
        #expect(h.player.isPlaying)

        let undo = try #require(await h.player.deleteQueues([album]))
        #expect(h.player.activeQueueID == folder)
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(!h.player.isPlaying, "no autoplay")
        #expect(!h.player.queues.contains { $0.id == album })
        #expect(try await h.db.loadQueueSnapshot(album) == nil)

        await h.player.undoQueueEdit(undo)
        #expect(h.player.activeQueueID == album, "undo brings the queue back and selects it")
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[2]])
        #expect(h.player.activeQueue?.source == "album:a", "same queue: replaying the album finds it")
    }

    @Test func deletingSeveralInactiveQueuesAndUndo() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play([h.ids[0]], in: Self.album)
        let album = h.player.activeQueueID
        await h.player.play([h.ids[1]], in: Self.folder)
        let folder = h.player.activeQueueID
        await h.player.play([h.ids[2]], in: QueueSource(key: "songs", name: "Songs"))
        h.fake.currentTime = 12

        let undo = try #require(await h.player.deleteQueues([album, folder]))
        #expect(h.player.queues.count == 1)
        #expect(h.player.isPlaying, "the playing queue wasn't deleted")
        await h.player.undoQueueEdit(undo)
        #expect(h.player.queues.count == 3)
        await h.player.switchQueue(to: folder)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[1]])
    }

    @Test func theLastQueueIsEmptiedNotDeleted() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        await h.player.play([h.ids[1]], in: Self.album)
        let undo = try #require(await h.player.deleteQueues(Set(h.player.queues.map(\.id))))
        #expect(h.player.queues.count == 1)
        #expect(h.player.queue.isEmpty)
        await h.player.undoQueueEdit(undo)
        #expect(h.player.queues.count == 2)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[1]], "the emptied queue gets its songs back")
    }

    // MARK: Merge

    @Test func mergingAppendsNewSongsAndRemovesTheMergedQueues() async throws {
        let h = try await PlayerHarness.make(trackCount: 6)
        await h.player.play([h.ids[0], h.ids[1]], startingAt: 1, in: Self.album)
        let target = h.player.activeQueueID
        h.fake.currentTime = 40
        await h.player.play([h.ids[1], h.ids[2], h.ids[3]], in: Self.folder)
        let folder = h.player.activeQueueID
        await h.player.play([h.ids[4], h.ids[0]], in: QueueSource(key: "songs", name: "Songs"))
        let songs = h.player.activeQueueID

        let undo = try #require(await h.player.mergeQueues([folder, songs], into: target))
        #expect(h.player.activeQueueID == target, "the playing queue was merged away, so the target is selected")
        #expect(!h.player.isPlaying, "and playback stops")
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1], h.ids[2], h.ids[3], h.ids[4]], "songs already there are skipped")
        #expect(h.player.currentTrack?.id == h.ids[1], "the target keeps its current song")
        #expect(h.fake.currentTime == 40, "and its position")
        #expect(h.player.activeQueue?.name == "Album A")
        #expect(h.player.queues.map(\.id) == [target])

        await h.player.undoQueueEdit(undo)
        #expect(h.player.queues.count == 3)
        #expect(h.player.activeQueueID == songs)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[4], h.ids[0]])
        await h.player.switchQueue(to: target)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1]], "the target is back to its own songs")
    }

    @Test func mergingIntoThePlayingQueueKeepsPlaying() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play([h.ids[0]], in: Self.folder)
        let folder = h.player.activeQueueID
        await h.player.play([h.ids[1], h.ids[2]], in: Self.album)
        let album = h.player.activeQueueID
        await h.player.mergeQueues([folder], into: album)
        #expect(h.player.isPlaying)
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[1], h.ids[2], h.ids[0]])
        #expect(h.player.queues.count == 1)
    }

    @Test func mergingIntoAnInactiveQueueWritesItsSongs() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play([h.ids[0]], in: Self.folder)
        let folder = h.player.activeQueueID
        await h.player.play([h.ids[1]], in: Self.album)
        let album = h.player.activeQueueID
        await h.player.play([h.ids[2]], in: QueueSource(key: "songs", name: "Songs"))
        await h.player.mergeQueues([album], into: folder)
        #expect(h.player.isPlaying, "the playing queue wasn't involved")
        await h.player.switchQueue(to: folder)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1]])
    }

    // MARK: Names

    @Test func renameAndDefaultNames() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        let second = try #require(await h.player.newQueue())
        #expect(h.player.activeQueue?.name == "Queue 2")
        await h.player.renameQueue(second, to: "  Workout  ")
        #expect(h.player.activeQueue?.name == "Workout")
        await h.player.renameQueue(second, to: "   ")
        #expect(h.player.activeQueue?.name == "Workout", "blank names are ignored")
        #expect(try await h.db.fetchQueues().first { $0.id == second }?.name == "Workout")
        #expect(PlayerController.defaultQueueName(existing: ["Play Queue", "Queue 2", "Queue 4"]) == "Queue 3")
        #expect(PlayerController.isDefaultQueueName("Queue 12"))
        #expect(!PlayerController.isDefaultQueueName("Queue for the gym"))
    }

    @Test func libraryDeletionsReachInactiveQueues() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        await h.player.play([h.ids[0]], in: Self.album)
        try await h.db.deleteTracks([h.ids[2]])
        var library = h.library
        library[h.ids[2]] = nil
        h.player.setLibrary(library)
        await h.player.switchQueue(to: 1)
        #expect(h.player.queue.items.map(\.trackID) == h.ids.filter { $0 != h.ids[2] })
    }
}
