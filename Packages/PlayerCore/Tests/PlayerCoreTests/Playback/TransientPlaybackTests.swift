import Foundation
import Testing
@testable import PlayerCore

/// Playing files from outside the library (Open With) leaves every queue as it was (parity M-9, OUR-SYS-5,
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

    // MARK: Several files (OUR-SYS-5)

    static func outside(_ count: Int) -> [Track] {
        (1...count).map { n in
            Track(
                id: -Int64(n), url: URL(fileURLWithPath: "/elsewhere/memo \(n).m4a"), metadata: TrackMetadata(title: "Memo \(n)", duration: 60),
                stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .now, dateModified: .now
            )
        }
    }

    @Test func severalFilesPlayInOrderGaplesslyThenTheQueueComesBackPaused() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 2)
        h.fake.currentTime = 33
        let items = h.player.queue.items
        let files = Self.outside(3)
        h.player.playTransient(files)
        #expect(h.player.transient?.index == 0)
        #expect(h.player.currentTrack == files[0])
        #expect(h.player.isPlaying)
        #expect(h.fake.nextURL == files[1].url, "the next file follows gaplessly")

        h.fake.finishItem()
        #expect(h.player.transient?.index == 1)
        #expect(h.player.currentTrack == files[1])
        #expect(h.fake.loadedURL == files[1].url)
        #expect(h.fake.nextURL == files[2].url)

        h.fake.finishItem()
        #expect(h.player.currentTrack == files[2])
        #expect(h.fake.nextURL == nil, "the last file: nothing follows it")
        #expect(h.player.queue.items == items, "the queue is untouched")

        h.fake.finishItem()
        #expect(h.player.transient == nil)
        #expect(h.player.currentTrack?.id == h.ids[2], "the queue's song is back")
        #expect(h.fake.currentTime == 33, "where it was")
        #expect(!h.player.isPlaying, "paused")
        await h.player.flushQueueSave()
        #expect(try await h.db.loadQueue(id: h.player.activeQueueID).items == items)
    }

    @Test func nextAndPreviousStepThroughTheFilesThenLeaveThem() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 1)
        let files = Self.outside(2)
        h.player.playTransient(files)
        h.player.next()
        #expect(h.player.currentTrack == files[1])
        #expect(h.player.isPlaying, "keeps the play state")

        h.fake.currentTime = 20
        h.player.previous()
        #expect(h.player.currentTrack == files[1], "more than 15 s in: Previous restarts the file")
        #expect(h.fake.currentTime == 0)
        h.player.previous()
        #expect(h.player.currentTrack == files[0])
        h.player.pause()
        h.player.previous()
        #expect(h.player.transient == nil, "Previous on the first file goes back to the queue")
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(!h.player.isPlaying, "keeps the play state")

        h.player.playTransient(files)
        h.player.next()
        h.player.next()
        #expect(h.player.transient == nil, "Next on the last file goes back to the queue")
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.isPlaying)
    }

    @Test func repeatOneLoopsTheFileAndRepeatAllStillEndsWithTheQueue() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        let files = Self.outside(2)
        h.player.setRepeatMode(.one)
        h.player.playTransient(files)
        #expect(h.fake.nextURL == files[0].url, "Repeat One: the same file follows gaplessly")
        h.fake.finishItem()
        #expect(h.player.transient?.index == 0)
        #expect(h.player.currentTrack == files[0])
        #expect(h.player.isPlaying)

        h.player.setRepeatMode(.all)
        #expect(h.fake.nextURL == files[1].url, "a mode change replans the next file")
        h.player.next()
        #expect(h.fake.nextURL == nil, "Repeat All repeats the queue, not the Finder files")
        h.fake.finishItem()
        #expect(h.player.transient == nil)
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(!h.player.isPlaying)
    }

    @Test func stopAfterGoesBackToTheQueueAfterTheCurrentFile() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        let files = Self.outside(2)
        h.player.playTransient(files)
        h.player.stopsAfterCurrentSong = true
        #expect(h.fake.nextURL == nil)
        h.fake.finishItem()
        #expect(h.player.transient == nil)
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(!h.player.isPlaying)
        #expect(!h.player.stopsAfterCurrentSong, "the one-shot is used up")

        h.player.setRepeatMode(.stopAfterCurrent)
        h.player.playTransient(files)
        h.fake.finishItem()
        #expect(h.player.transient == nil, "Stop After Each Song: the same")
        #expect(!h.player.isPlaying)
    }

    @Test func filesThatCantBePlayedAreSkipped() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        let files = Self.outside(3)
        h.fake.failingURLs = [files[0].url]
        h.player.playTransient(files)
        #expect(h.player.currentTrack == files[1])
        #expect(h.player.lastFailure?.trackID == files[0].id)

        h.player.audioOutputDidFail(FakeAudioError.unplayable)
        #expect(h.player.currentTrack == files[2], "a file that fails while playing: the next one")

        h.player.endTransient()
        h.player.resume()
        h.fake.failingURLs = Set(files.map(\.url))
        h.player.playTransient(files)
        #expect(h.player.transient == nil, "none can be played: nothing changes")
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(h.player.isPlaying)
    }

    // MARK: Opening from Finder

    /// Reads tags without touching the disk: the title is the file name.
    static let reader = LibraryScanner(readFile: { url in TrackMetadata(title: url.lastPathComponent, duration: 60) })

    @Test func severalOutsideFilesFromFinderPlayInFinderOrderWithoutTouchingTheQueue() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 1)
        let items = h.player.queue.items
        let urls = ["/elsewhere/b.mp3", "/elsewhere/a.mp3", "/elsewhere/c.mp3"].map { URL(fileURLWithPath: $0) }
        await h.player.playFromFinder(urls, reader: Self.reader)
        let transient = try #require(h.player.transient)
        #expect(transient.tracks.map(\.url) == urls, "Finder's order")
        #expect(transient.tracks.map(\.id) == [-1, -2, -3], "never a library id")
        #expect(transient.tracks.map(\.displayTitle) == ["b.mp3", "a.mp3", "c.mp3"])
        #expect(h.player.currentTrack?.url == urls[0])
        #expect(h.player.isPlaying)
        #expect(h.player.queue.items == items)
        #expect(h.player.queue.currentItem?.trackID == h.ids[1])
    }

    @Test func libraryAndOutsideFilesMixedAllPlayInFinderOrder() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 1)
        let items = h.player.queue.items
        let urls = [URL(fileURLWithPath: "/elsewhere/a.mp3"), h.url(3), URL(fileURLWithPath: "/elsewhere/b.mp3")]
        await h.player.playFromFinder(urls, reader: Self.reader)
        #expect(h.player.transient?.tracks.map(\.url) == urls, "nothing left out, library song included")
        #expect(h.player.queue.items == items, "the queue is untouched")
        h.player.next()
        #expect(h.player.currentTrack?.url == h.url(3))
        h.player.next()
        #expect(h.player.currentTrack?.url == urls[2])
        h.player.next()
        #expect(h.player.transient == nil)
        #expect(h.player.currentTrack?.id == h.ids[1])
    }

    @Test func libraryFilesFromFinderArePlayedNext() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 1)
        await h.player.playFromFinder([h.url(4), h.url(3)], reader: Self.reader)
        #expect(h.player.transient == nil)
        #expect(h.player.currentTrack?.id == h.ids[4])
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1], h.ids[4], h.ids[3], h.ids[2], h.ids[3], h.ids[4]],
                "inserted after the current song in Finder's order; the rest of the queue is kept")
    }

    @Test func aSingleOutsideFileFromFinderPlaysOnItsOwn() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 2)
        let url = URL(fileURLWithPath: "/elsewhere/memo.m4a")
        await h.player.playFromFinder([url], reader: Self.reader)
        #expect(h.player.transient?.tracks.map(\.url) == [url])
        #expect(h.fake.nextURL == nil)
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(!h.player.isPlaying)
    }

    @Test func aFileWhoseTagsCantBeReadKeepsItsFileName() async throws {
        let scanner = LibraryScanner(readFile: { _ in throw FakeAudioError.unplayable })
        let tracks = await scanner.tracksOutsideLibrary([URL(fileURLWithPath: "/elsewhere/voice memo.m4a")])
        #expect(tracks.map(\.displayTitle) == ["voice memo"])
        #expect(tracks.first?.duration == 0)
    }
}
