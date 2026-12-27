import Foundation
import Testing
@testable import PlayerCore

/// The per-queue song limit (deep pass OUR-QM-11; docs/design/queues.md, decision 7 "Limits"): an action that
/// would go over it changes nothing and says why in ``PlayerController/queueNotice`` (an alert), since no song
/// row can show the error.
@MainActor
@Suite("Queue limit")
struct QueueLimitTests {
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
