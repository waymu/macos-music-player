import Foundation
import Testing
@testable import PlayerCore

/// The per-queue song limit (deep pass OUR-QM-11; docs/design/queues.md, decision 7 "Limits"). Playing a longer
/// list queues the songs around the chosen one, so it never stops playback or leaves an empty queue; adding over
/// the limit changes nothing. Both say so in ``PlayerController/queueNotice`` (an alert), since no song row can.
@MainActor
@Suite("Queue limit")
struct QueueLimitTests {
    static let songs = QueueSource(key: "songs", name: "Songs")
    static let album = QueueSource(key: "album:a", name: "Album A")

    /// One more library track than a queue holds, in memory only (no database rows or files; the fake output
    /// plays any URL). Built once for the suite.
    static let syntheticTracks: [Track] = (0...PlayQueue.maxItems).map { n in
        Track(
            id: 1_000_000 + Int64(n), url: URL(fileURLWithPath: "/synthetic/\(n).mp3", isDirectory: false),
            metadata: TrackMetadata(title: "Song \(n)", duration: 180), stamp: FileStamp(size: 1, modifiedAt: .distantPast),
            dateAdded: .distantPast, dateModified: .distantPast
        )
    }

    /// A player whose library has three real tracks (`h.ids`) plus the synthetic ones (returned in list order).
    func harness() async throws -> (h: PlayerHarness, synthetic: [Track.ID]) {
        let h = try await PlayerHarness.make(trackCount: 3)
        var library = h.library
        for track in Self.syntheticTracks { library[track.id] = track }
        h.player.setLibrary(library)
        return (h, Self.syntheticTracks.map(\.id))
    }

    // MARK: Playing a list over the limit

    /// The deep-pass scenario: something plays, then a double-click in a Songs list longer than the limit.
    @Test func playingAListOverTheLimitQueuesTheSongsFromTheChosenOneAndKeepsTheOtherQueue() async throws {
        let (h, synthetic) = try await harness()
        await h.player.play(h.ids, startingAt: 1, in: Self.album)
        let albumQueue = h.player.activeQueueID
        let albumItems = h.player.queue.items
        let list = h.ids + synthetic // the limit + 4 songs
        let chosen = 2

        await h.player.play(list, startingAt: chosen, chosen: true, in: Self.songs)
        let window = chosen..<(chosen + PlayQueue.maxItems)
        #expect(h.player.activeQueue?.source == "songs")
        #expect(h.player.activeQueueID != albumQueue)
        #expect(h.player.queue.items.map(\.trackID) == Array(list[window]))
        #expect(h.player.currentTrack?.id == list[chosen])
        #expect(h.player.isPlaying)
        #expect(h.player.queueNotice == .listShortened(queued: window, total: list.count))
        #expect(h.player.queueNotice?.message.contains("songs 3 to") == true)

        #expect(h.player.queues.count == 2)
        #expect(h.player.queues.first { $0.id == albumQueue }?.songCount == albumItems.count, "nothing empty left behind")
        await h.player.flushQueueSave()
        #expect(try await h.db.fetchQueues().count == 2)
        #expect(try await h.db.loadQueue(id: albumQueue).items == albumItems, "the other queue is untouched")
    }

    @Test func choosingASongNearTheEndOfALongListKeepsTheQueueFull() async throws {
        let (h, synthetic) = try await harness()
        let list = h.ids + synthetic
        await h.player.play(list, startingAt: list.count - 1, chosen: true, in: Self.songs)
        let window = (list.count - PlayQueue.maxItems)..<list.count
        #expect(h.player.queue.items.map(\.trackID) == Array(list[window]))
        #expect(h.player.currentTrack?.id == list.last)
        #expect(h.player.queueNotice == .listShortened(queued: window, total: list.count))

        // Replaying the list from a song the queue doesn't have refreshes it around that song.
        h.player.dismissQueueNotice()
        await h.player.play(list, startingAt: 0, chosen: true, in: Self.songs)
        #expect(h.player.queues.count == 1, "the same queue")
        #expect(h.player.queue.items.first?.trackID == list[0])
        #expect(h.player.currentTrack?.id == list[0])
        #expect(h.player.queueNotice == .listShortened(queued: 0..<PlayQueue.maxItems, total: list.count))
    }

    @Test func playAndShuffleAllOnALongListQueueItsFirstSongs() async throws {
        let (h, synthetic) = try await harness()
        let list = h.ids + synthetic
        let first = 0..<PlayQueue.maxItems
        await h.player.play(list, startingAt: 0, in: Self.songs) // the list's Play button
        #expect(h.player.queue.items.map(\.trackID) == Array(list[first]))
        #expect(h.player.currentTrack?.id == list[0])
        #expect(h.player.queueNotice == .listShortened(queued: first, total: list.count))
        #expect(h.player.queueNotice?.message.contains("the first \(PlayQueue.maxItems.formatted())") == true)

        h.player.dismissQueueNotice()
        await h.player.play(list, in: Self.songs, shuffled: true)
        #expect(h.player.isShuffled)
        #expect(h.player.isPlaying)
        #expect(Set(h.player.queue.shuffledItems.map(\.trackID)) == Set(list[first]))
        #expect(h.player.queueNotice == .listShortened(queued: first, total: list.count))
    }

    @Test func aListThatFitsSaysNothing() async throws {
        let (h, synthetic) = try await harness()
        await h.player.play(Array(synthetic.prefix(PlayQueue.maxItems)), startingAt: 7, chosen: true, in: Self.songs)
        #expect(h.player.queue.count == PlayQueue.maxItems)
        #expect(h.player.currentTrack?.id == synthetic[7])
        #expect(h.player.queueNotice == nil)
    }

    @Test func aListWithNoSongsLeftChangesNoQueue() async throws {
        let (h, _) = try await harness()
        h.player.play(h.ids, startingAt: 1)
        let queue = h.player.queue
        await h.player.play([-1, -2], startingAt: 0, chosen: true, in: Self.songs) // removed by a rescan meanwhile
        #expect(h.player.queues.map(\.id) == [1])
        #expect(h.player.queue == queue)
        #expect(h.player.isPlaying)
    }

    // MARK: Adding over the limit

    @Test func addingToAFullQueueChangesNothingAndSaysWhy() async throws {
        let (h, synthetic) = try await harness()
        h.player.play(Array(synthetic.prefix(PlayQueue.maxItems)), startingAt: 5)
        let full = h.player.queue
        #expect(full.count == PlayQueue.maxItems)
        let failure = QueueNotice.failed(message: QueueError.tooManyItems.localizedDescription)

        h.player.addToQueue([h.ids[0]])
        #expect(h.player.queue == full)
        #expect(h.player.queueNotice == failure)
        #expect(h.player.currentTrack?.id == synthetic[5], "playback goes on")
        #expect(h.player.isPlaying)
        h.player.dismissQueueNotice()
        #expect(h.player.queueNotice == nil)

        h.player.playNext([h.ids[0]])
        #expect(h.player.queue == full)
        #expect(h.player.queueNotice == failure)
        h.player.dismissQueueNotice()

        h.player.insertAndPlay([h.ids[0]]) // Open With
        #expect(h.player.queue == full)
        #expect(h.player.queueNotice == failure)
        #expect(h.player.currentTrack?.id == synthetic[5])
    }

    @Test func mergingOverTheLimitChangesNothingAndSaysWhy() async throws {
        let (h, synthetic) = try await harness()
        h.player.addToQueue([h.ids[0]]) // queue 1: one real song
        let full = try #require(await h.player.newQueue(named: "Full"))
        h.player.play(Array(synthetic.prefix(PlayQueue.maxItems)))
        let queue = h.player.queue

        #expect(await h.player.mergeQueues([1], into: full) == nil)
        #expect(h.player.queueNotice == .failed(message: QueueError.tooManyItems.localizedDescription))
        #expect(h.player.queues.count == 2, "nothing merged away")
        #expect(h.player.activeQueueID == full)
        #expect(h.player.queue == queue)
    }

    @Test func theLimitMessageFormatsTheNumber() {
        #expect(QueueError.tooManyItems.localizedDescription.contains(PlayQueue.maxItems.formatted()))
    }
}
