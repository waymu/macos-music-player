import Foundation
import Testing
@testable import PlayerCore

/// Playing a file from outside the library (Open With) leaves every queue as it was (parity M-9,
/// docs/design/open-with.md).
@MainActor
@Suite("Transient playback")
struct TransientPlaybackTests {
    static let outside = Track(
        id: -1, url: URL(fileURLWithPath: "/elsewhere/memo.m4a"), metadata: TrackMetadata(title: "Memo", duration: 60),
        stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .now, dateModified: .now
    )

    @Test func playsWithoutTouchingTheQueueAndComesBackPausedAtTheEnd() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 2)
        h.fake.currentTime = 33
        let items = h.player.queue.items
        h.player.playTransient(Self.outside)
        #expect(h.player.currentTrack == Self.outside)
        #expect(h.player.isPlaying)
        #expect(h.fake.loadedURL == Self.outside.url)
        #expect(h.fake.nextURL == nil, "nothing follows it gaplessly")
        #expect(h.player.queue.items == items)

        h.fake.finishItem()
        #expect(h.player.transientTrack == nil)
        #expect(h.player.currentTrack?.id == h.ids[2], "the queue's song is back")
        #expect(h.fake.currentTime == 33, "where it was")
        #expect(!h.player.isPlaying, "paused")
        await h.player.flushQueueSave()
        #expect(try await h.db.loadQueue(id: h.player.activeQueueID).items == items)
    }

    @Test func nextOrPlayingSomethingElseEndsIt() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.player.playTransient(Self.outside)
        h.player.next()
        #expect(h.player.transientTrack == nil)
        #expect(h.player.currentTrack?.id == h.ids[0], "Next returns to the queue's song, not the one after it")
        #expect(h.player.isPlaying)

        h.player.playTransient(Self.outside)
        h.player.play([h.ids[3]])
        #expect(h.player.transientTrack == nil)
        #expect(h.player.currentTrack?.id == h.ids[3])
    }

    @Test func seekingAndRemovingQueueItemsLeaveItPlaying() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.player.playTransient(Self.outside)
        h.player.seek(to: 20)
        #expect(h.fake.currentTime == 20)
        h.player.removeFromQueue([h.player.queue.items[0].id])
        #expect(h.player.transientTrack == Self.outside, "editing the queue doesn't interrupt it")
        #expect(h.fake.loadedURL == Self.outside.url)
    }

    @Test func worksWithAnEmptyQueue() async throws {
        let h = try await PlayerHarness.make()
        h.player.playTransient(Self.outside)
        #expect(h.player.hasCurrentItem)
        h.fake.finishItem()
        #expect(h.player.currentTrack == nil)
        #expect(!h.player.hasCurrentItem)
    }
}
