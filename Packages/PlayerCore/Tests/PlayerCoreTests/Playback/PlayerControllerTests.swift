import Foundation
import Testing
@testable import PlayerCore

/// Builds a controller over an in-memory database with `count` tracks (/m/1.mp3 … /m/N.mp3).
@MainActor
struct PlayerHarness {
    let db: AppDatabase
    let fake: FakeAudioOutput
    let state: PlayerStateStore
    let player: PlayerController
    let tracks: [Track]

    var ids: [Track.ID] { tracks.map(\.id) }
    var library: [Track.ID: Track] { Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) }) }
    func url(_ index: Int) -> URL { tracks[index].url }

    static func make(
        trackCount: Int = 5,
        defaults: UserDefaults? = nil,
        db existing: AppDatabase? = nil,
        route: @escaping @MainActor () -> OutputRoute = { .unknown }
    ) async throws -> PlayerHarness {
        let db = try existing ?? AppDatabase.inMemory()
        if existing == nil {
            let files = (1...trackCount).map { LibraryStoreTests.file("/m/\($0).mp3") }
            try await db.applyScan(added: files, updated: [], removed: [])
        }
        let tracks = try await db.fetchAllTracks().sorted { $0.id < $1.id }
        let state = PlayerStateStore(defaults: defaults ?? UserDefaults(suiteName: "PlayerHarness-\(UUID().uuidString)")!)
        let fake = FakeAudioOutput()
        let player = PlayerController(output: fake, database: db, state: state, outputRoute: route)
        await player.restore(library: Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) }))
        return PlayerHarness(db: db, fake: fake, state: state, player: player, tracks: tracks)
    }
}

@MainActor
@Suite("PlayerController")
struct PlayerControllerTests {

    // MARK: Starting playback

    @Test func playStartsAtTappedItemAndPreparesGaplessNext() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 1)
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.isPlaying)
        #expect(h.fake.loadedURL == h.url(1))
        #expect(h.fake.nextURL == h.url(2))
        #expect(h.player.queueGeneration == 1)
    }

    @Test func launchRestoresQueuePausedAtSavedPosition() async throws {
        let defaults = UserDefaults(suiteName: "restore-\(UUID().uuidString)")!
        let h = try await PlayerHarness.make(defaults: defaults)
        h.player.play(h.ids, startingAt: 2)
        h.fake.currentTime = 42
        h.player.pause()
        await h.player.saveState()

        let restored = try await PlayerHarness.make(defaults: defaults, db: h.db)
        #expect(restored.player.queue.items.map(\.trackID) == h.ids)
        #expect(restored.player.currentTrack?.id == h.ids[2])
        #expect(!restored.player.isPlaying, "never auto-plays on launch")
        #expect(restored.fake.currentTime == 42)
    }

    @Test func togglePlayPause() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.player.togglePlayPause()
        #expect(!h.player.isPlaying)
        #expect(!h.fake.isPlaying)
        h.player.togglePlayPause()
        #expect(h.player.isPlaying)
    }

    // MARK: Next / previous

    @Test func nextWrapsAndKeepsPausedState() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        h.player.play(h.ids, startingAt: 2)
        h.player.pause()
        h.player.next()
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(!h.player.isPlaying)
    }

    @Test func previousRestartsAfterFifteenSeconds() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 2)
        h.fake.currentTime = 20
        h.player.previous()
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.fake.currentTime == 0)
    }

    @Test func previousGoesBackSkippingUnplayable() async throws {
        let h = try await PlayerHarness.make()
        h.fake.failingURLs = [h.url(1)]
        h.player.play(h.ids, startingAt: 1) // fails → skips to index 2
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.player.unplayableTrackIDs == [h.ids[1]])
        h.fake.currentTime = 3
        h.player.previous()
        #expect(h.player.currentTrack?.id == h.ids[0])
    }

    /// PM-16: ⏮ onto a broken song that isn't marked yet tries it, and it's skipped forward again, back to the same
    /// song (as on Android). Once it's marked, ⏮ jumps over it (Android keeps bouncing back).
    @Test func previousOntoAnUnmarkedBrokenSongComesBackThenJumpsOverIt() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 2)
        h.fake.failingURLs = [h.url(1)]
        h.fake.currentTime = 3
        h.player.previous()
        #expect(h.player.currentTrack?.id == h.ids[2], "tried, failed, skipped forward again")
        #expect(h.player.isPlaying)
        #expect(h.player.unplayableTrackIDs == [h.ids[1]])
        h.fake.currentTime = 3
        h.player.previous()
        #expect(h.player.currentTrack?.id == h.ids[0], "marked now: ⏮ jumps over it")
    }

    @Test func previousAtFirstWrapsToLast() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        h.player.play(h.ids)
        h.player.previous()
        #expect(h.player.currentTrack?.id == h.ids[2])
    }

    // MARK: End of track & repeat modes

    @Test func gaplessAdvanceUpdatesCurrentAndSchedulesFollowing() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.fake.nextURL == h.url(2))
        #expect(h.fake.loadCount == 1, "gapless transition must not reload")
    }

    @Test func repeatOffStopsAtFirstItemAfterLast() async throws {
        let h = try await PlayerHarness.make(trackCount: 2)
        h.player.play(h.ids, startingAt: 1)
        #expect(h.fake.nextURL == nil, "no gapless wrap with repeat off")
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(!h.player.isPlaying)
        #expect(h.fake.currentTime == 0)
    }

    @Test func repeatAllWrapsAndKeepsPlaying() async throws {
        let h = try await PlayerHarness.make(trackCount: 2)
        h.player.setRepeatMode(.all)
        h.player.play(h.ids, startingAt: 1)
        #expect(h.fake.nextURL == h.url(0))
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(h.player.isPlaying)
    }

    @Test func repeatOneLoopsTheTrackGaplessly() async throws {
        let h = try await PlayerHarness.make()
        h.player.setRepeatMode(.one)
        h.player.play(h.ids, startingAt: 1)
        #expect(h.fake.nextURL == h.url(1))
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.isPlaying)
    }

    /// "Stop After Each Song" is Android's "Play once" (PM-5): every song ends paused at its own start, and the next
    /// Play plays it again. Stop After Current Song ends the same way (one rule, docs/design/sleep-timer.md).
    @Test func stopAfterEachSongStaysOnTheFinishedSongAtItsStart() async throws {
        let h = try await PlayerHarness.make()
        h.player.setRepeatMode(.stopAfterCurrent)
        h.player.play(h.ids, startingAt: 1)
        #expect(h.fake.nextURL == nil)
        h.fake.currentTime = 170
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1], "stays on the song that ended")
        #expect(h.player.currentItem?.id == h.player.queue.items[1].id)
        #expect(!h.player.isPlaying)
        #expect(h.fake.currentTime == 0)
        #expect(h.fake.loadedURL == h.url(1))
        #expect(h.player.repeatMode == .stopAfterCurrent, "a mode: stays on")
        #expect(h.fake.nextURL == nil, "still stops after this one")
        h.player.resume()
        #expect(h.player.isPlaying)
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1], "Play replays the song, and it stops there again")
        #expect(!h.player.isPlaying)
        #expect(h.fake.currentTime == 0)
    }

    @Test func stopAfterEachSongAtTheEndOfTheQueueStaysOnTheLastSong() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        h.player.setRepeatMode(.stopAfterCurrent)
        h.player.play(h.ids, startingAt: 2)
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[2], "no wrap to the first song")
        #expect(!h.player.isPlaying)
        #expect(h.fake.currentTime == 0)
    }

    // MARK: Open With

    @Test func insertAndPlayKeepsTheQueueAndPlaysTheFilesNext() async throws {
        let h = try await PlayerHarness.make()
        h.player.play([h.ids[0], h.ids[1], h.ids[2]], startingAt: 1)
        h.player.pause()
        h.player.insertAndPlay([h.ids[4], h.ids[3]])
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[1], h.ids[4], h.ids[3], h.ids[2]], "kept, files after the current song in the given order")
        #expect(h.player.currentTrack?.id == h.ids[4])
        #expect(h.player.isPlaying)
    }

    @Test func insertAndPlayOnAnEmptyQueuePlaysTheFiles() async throws {
        let h = try await PlayerHarness.make()
        h.player.insertAndPlay([h.ids[2]])
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[2]])
        #expect(h.player.isPlaying)
    }

    // MARK: Stop After Current Song (one-shot)

    @Test func stopAfterCurrentSongCancelsGaplessNextAndStopsOnTheSameSongAtItsStart() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 1)
        #expect(h.fake.nextURL == h.url(2))
        h.player.stopsAfterCurrentSong = true
        #expect(h.fake.nextURL == nil, "turning it on re-plans the gapless successor")
        h.fake.currentTime = 170
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1], "stays on the song that ended")
        #expect(h.player.currentItem?.id == h.player.queue.items[1].id)
        #expect(!h.player.isPlaying)
        #expect(h.fake.currentTime == 0)
        #expect(h.fake.loadedURL == h.url(1))
        #expect(!h.player.stopsAfterCurrentSong, "one-shot: clears itself when it fires")
        #expect(h.fake.nextURL == h.url(2), "the song gets its gapless successor again")
        h.player.resume()
        #expect(h.player.currentTrack?.id == h.ids[1], "Play plays the same song again")
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.player.isPlaying, "only the one song was affected")
    }

    @Test(arguments: [RepeatMode.off, .all])
    func stopAfterCurrentSongAtTheEndOfTheQueueStaysOnTheLastSong(_ mode: RepeatMode) async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        h.player.setRepeatMode(mode)
        h.player.play(h.ids, startingAt: 2)
        h.player.stopsAfterCurrentSong = true
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[2], "no wrap to the first song")
        #expect(!h.player.isPlaying)
        #expect(h.fake.currentTime == 0)
        #expect(!h.player.stopsAfterCurrentSong)
        #expect(h.fake.nextURL == (mode == .all ? h.url(0) : nil), "the repeat mode's own successor again")
    }

    @Test func stopAfterCurrentSongWithRepeatOneStaysOnTheSong() async throws {
        let h = try await PlayerHarness.make()
        h.player.setRepeatMode(.one)
        h.player.play(h.ids, startingAt: 1)
        h.player.stopsAfterCurrentSong = true
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(!h.player.isPlaying)
        #expect(h.fake.currentTime == 0)
        #expect(!h.player.stopsAfterCurrentSong)
        #expect(h.player.repeatMode == .one, "repeat mode is untouched")
        #expect(h.fake.nextURL == h.url(1))
        h.player.resume()
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.isPlaying, "Repeat One goes on as before once the flag has fired")
    }

    @Test func stopAfterCurrentSongStaysOnAcrossSkipsAndClearsWithTheQueue() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.player.stopsAfterCurrentSong = true
        h.player.next()
        #expect(h.player.stopsAfterCurrentSong, "applies to whichever song is playing")
        #expect(h.fake.nextURL == nil)
        h.player.clearQueue()
        #expect(!h.player.stopsAfterCurrentSong)
    }

    /// With loops on, the song "starts" at its first loop, so that's where it stops.
    @Test func stopAfterCurrentSongWithLoopsStopsAfterTheLastLoop() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.player.setLoops(TrackLoops(isEnabled: true, sections: [LoopSection(start: 10, end: 20, repeatCount: 2)]), for: h.ids[0])
        h.player.stopsAfterCurrentSong = true
        h.fake.finishLoopRegion()
        #expect(h.player.currentTrack?.id == h.ids[0], "stays on the song")
        #expect(!h.player.isPlaying)
        #expect(h.fake.currentTime == 10, "ready at its first loop")
        #expect(!h.player.stopsAfterCurrentSong)
    }

    // MARK: Errors

    /// Android PM-8: a broken song the user starts directly (a song table's double-click or Return) is skipped like
    /// one playback reaches: it's marked, and the song after it plays.
    @Test func brokenSongStartedDirectlyIsSkippedToTheNext() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 0)
        h.fake.failingURLs = [h.url(2)]
        h.player.play(h.ids, startingAt: 2) // double-click on its row
        #expect(h.player.currentTrack?.id == h.ids[3], "the next song plays")
        #expect(h.player.currentItem?.id == h.player.queue.items[3].id)
        #expect(h.player.isPlaying)
        #expect(h.fake.loadedURL == h.url(3))
        #expect(h.fake.currentTime == 0)
        #expect(h.player.unplayableTrackIDs == [h.ids[2]])
        #expect(h.player.lastFailure?.trackID == h.ids[2])
    }

    /// With Stop After Current Song on, starting a broken song plays the song after it, and the stop applies to that
    /// song (docs/design/sleep-timer.md, edge cases).
    @Test func stopAfterCurrentSongAppliesToTheSongAfterABrokenOne() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 0)
        h.player.stopsAfterCurrentSong = true
        h.fake.failingURLs = [h.url(2)]
        h.player.play(h.ids, startingAt: 2)
        #expect(h.player.currentTrack?.id == h.ids[3])
        #expect(h.player.isPlaying)
        #expect(h.player.stopsAfterCurrentSong)
        #expect(h.fake.nextURL == nil, "no gapless next while the flag is on")
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[3], "stopped on that song")
        #expect(!h.player.isPlaying)
        #expect(!h.player.stopsAfterCurrentSong)
    }

    /// A queue jump (double-click or Play on a queue row) onto a broken song plays the song after it.
    @Test func brokenQueueItemStartedDirectlyIsSkippedToTheNext() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 0)
        h.fake.failingURLs = [h.url(3)]
        h.player.skip(to: h.player.queue.items[3].id)
        #expect(h.player.currentTrack?.id == h.ids[4])
        #expect(h.player.isPlaying)
        #expect(h.player.unplayableTrackIDs == [h.ids[3]])
    }

    /// A list's Play button and Shuffle skip a broken first song too.
    @Test func listPlayAndShuffleSkipABrokenFirstSong() async throws {
        let h = try await PlayerHarness.make()
        h.fake.failingURLs = [h.url(0)]
        h.player.play(h.ids, startingAt: 0) // an album's Play button
        #expect(h.player.currentTrack?.id == h.ids[1], "the first playable song starts")
        #expect(h.player.isPlaying)
        #expect(h.player.unplayableTrackIDs == [h.ids[0]])
        h.player.play(h.ids) // a playlist's Play button
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.isPlaying)
        h.player.shuffleAndPlay([h.ids[0], h.ids[1]])
        #expect(h.player.currentTrack?.id == h.ids[1], "whichever comes first in the shuffle, the broken song is skipped")
        #expect(h.player.isPlaying)
    }

    /// PM-8: when the broken song is the last one, playback stops with it current and its error in the player bar:
    /// no wrap to the first song, no dialog. The Loops panel and seek bar don't keep the loops of the song loaded
    /// before it. Play tries it again and stays on it.
    @Test func brokenLastSongStartedDirectlyStopsWithItCurrent() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 0)
        h.player.setLoops(TrackLoops(isEnabled: true, sections: [LoopSection(start: 10, end: 20, repeatCount: 2)]), for: h.ids[0])
        h.fake.failingURLs = [h.url(4)]
        let loads = h.fake.loadCount
        h.player.play(h.ids, startingAt: 4)
        #expect(h.player.currentTrack?.id == h.ids[4], "the broken song stays current")
        #expect(h.player.currentItem?.id == h.player.queue.items[4].id)
        #expect(!h.player.isPlaying)
        #expect(h.fake.loadedURL == nil, "stopped, nothing loaded")
        #expect(h.fake.loadCount == loads + 1, "no wrap: the first song isn't tried")
        #expect(h.player.unplayableTrackIDs == [h.ids[4]])
        #expect(h.player.lastFailure?.trackID == h.ids[4], "the error the player bar shows")
        #expect(h.player.currentLoops == nil, "not the loops of the song before it")
        #expect(h.player.loopState == .inactive)

        h.player.resume()
        #expect(h.player.currentTrack?.id == h.ids[4], "Play tries it again and stays on it")
        #expect(!h.player.isPlaying)
        #expect(h.fake.loadCount == loads + 2)
    }

    /// The only song of a queue (a row's context menu › Play) is broken: it stays current and stopped, and the Loops
    /// panel shows its own loops.
    @Test func brokenOnlySongStopsWithItCurrentShowingItsOwnLoops() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 0)
        h.player.setLoops(TrackLoops(isEnabled: true, sections: [LoopSection(start: 10, end: 20, repeatCount: 2)]), for: h.ids[0])
        let own = TrackLoops(isEnabled: true, sections: [LoopSection(start: 30, end: 40, repeatCount: 1)])
        h.player.setLoops(own, for: h.ids[2])
        h.fake.failingURLs = [h.url(2)]
        h.player.play([h.ids[2]])
        #expect(h.player.queue.count == 1)
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(!h.player.isPlaying)
        #expect(h.player.unplayableTrackIDs == [h.ids[2]])
        #expect(h.player.currentLoops == own, "its own loops, not the previous song's")
        #expect(h.player.loopState == .inactive)
        #expect(h.player.activeLoopSectionID == nil)
    }

    /// Play on a broken current song once a song follows it (added to the queue): it's tried, then the next one plays.
    @Test func playOnABrokenCurrentSongMovesOnWhenASongFollows() async throws {
        let h = try await PlayerHarness.make()
        h.fake.failingURLs = [h.url(2)]
        h.player.play([h.ids[2]])
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(!h.player.isPlaying)
        h.player.addToQueue([h.ids[3]])
        h.player.togglePlayPause() // Play, or a second double-click on the broken row
        #expect(h.player.currentTrack?.id == h.ids[3])
        #expect(h.player.isPlaying)
    }

    /// Playback still skips a broken song it reaches: at the end of the song before it, and with Next.
    @Test func brokenSongReachedDuringPlaybackIsSkipped() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 0)
        h.fake.failingURLs = [h.url(1), h.url(3)]
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[2], "skipped to the next playable song")
        #expect(h.player.isPlaying)
        #expect(h.player.unplayableTrackIDs == [h.ids[1]])
        h.player.next()
        #expect(h.player.currentTrack?.id == h.ids[4])
        #expect(h.player.isPlaying)
        #expect(h.player.unplayableTrackIDs == [h.ids[1], h.ids[3]])
    }

    /// A broken last song reached at the end of the song before it: playback stops with it current (no wrap).
    @Test func brokenLastSongReachedDuringPlaybackStopsWithItCurrent() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 3)
        h.fake.failingURLs = [h.url(4)]
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[4])
        #expect(!h.player.isPlaying)
        #expect(h.fake.loadedURL == nil)
        #expect(h.player.unplayableTrackIDs == [h.ids[4]])
    }

    /// PM-17: a queue of only broken songs is walked once and stops on the last one, under Repeat All too.
    @Test func brokenQueueIsWalkedOnceThenStops() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        h.fake.failingURLs = Set(h.tracks.map(\.url))
        h.player.play(h.ids)
        #expect(!h.player.isPlaying)
        #expect(h.player.unplayableTrackIDs.count == 3)
        #expect(h.fake.loadCount == 3, "each file tried once, no wrap-around")
        #expect(h.player.lastFailure != nil)
        #expect(h.player.currentTrack?.id == h.ids[2])

        h.player.setRepeatMode(.all)
        h.player.play(h.ids)
        #expect(!h.player.isPlaying)
        #expect(h.fake.loadCount == 6, "Repeat All doesn't wrap the walk either")
        #expect(h.player.currentTrack?.id == h.ids[2])
    }

    // MARK: Resume positions

    @Test func skippingAwayAndBackResumesMidTrack() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.fake.currentTime = 60
        h.player.next()
        h.fake.currentTime = 5
        h.player.previous() // < 15 s → back to the first item
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(h.fake.currentTime == 60)
    }

    @Test func positionsNearStartOrEndAreNotKept() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.fake.currentTime = 175 // within 10 s of the end
        h.player.next()
        h.player.skip(to: h.player.queue.items[0].id)
        #expect(h.fake.currentTime == 0)
    }

    // MARK: Queue editing

    @Test func removingCurrentItemContinuesWithNext() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 1)
        let removed = h.player.removeFromQueue([h.player.queue.items[1].id])
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.player.isPlaying)
        h.player.restoreQueueItems(removed)
        #expect(h.player.queue.items.map(\.trackID) == h.ids)
    }

    @Test func playNextChangesGaplessTarget() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 0)
        h.player.playNext([h.ids[4]])
        #expect(h.fake.nextURL == h.url(4))
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[4], h.ids[1], h.ids[2], h.ids[3], h.ids[4]])
    }

    @Test func addToEmptyQueuePreparesWithoutPlaying() async throws {
        let h = try await PlayerHarness.make()
        h.player.addToQueue([h.ids[3]])
        #expect(h.player.currentTrack?.id == h.ids[3])
        #expect(!h.player.isPlaying)
    }

    @Test func clearQueueUnloads() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.player.clearQueue()
        #expect(h.player.currentTrack == nil)
        #expect(h.fake.loadedURL == nil)
        #expect(!h.player.isPlaying)
    }

    @Test func queueIsPersisted() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 0)
        h.player.moveQueueItems(fromOffsets: [0], toOffset: 5)
        await h.player.flushQueueSave()
        let stored = try await h.db.loadQueue()
        #expect(stored.items.map(\.trackID) == [h.ids[1], h.ids[2], h.ids[3], h.ids[4], h.ids[0]])
    }

    @Test func libraryRemovalDropsQueueItemsAndAdvances() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids, startingAt: 1)
        var library = h.library
        library[h.ids[1]] = nil
        h.player.setLibrary(library)
        #expect(!h.player.queue.items.contains { $0.trackID == h.ids[1] })
        #expect(h.player.currentTrack?.id == h.ids[2])
        #expect(h.player.isPlaying)
    }

    // MARK: Seeking & settings

    @Test func skipForwardPastEndIsIgnored() async throws {
        let h = try await PlayerHarness.make()
        h.player.play(h.ids)
        h.fake.currentTime = 175
        h.player.skipForward()
        #expect(h.fake.currentTime == 175)
        h.player.skipBackward()
        #expect(h.fake.currentTime == 165)
    }

    @Test func audioSettingsAreClampedAppliedAndPersisted() async throws {
        let h = try await PlayerHarness.make()
        h.player.setRate(3)
        h.player.setBalance(-2)
        h.player.setVolume(0.5)
        #expect(h.fake.rate == 2)
        #expect(h.fake.balance == -1)
        #expect(h.fake.volume == 0.5)
        #expect(h.state.rate == 2)
        h.player.setRate(1.234)
        #expect(h.player.rate == 1.23)
    }

    /// A switchable route for device-change tests.
    final class Routes {
        var current: OutputRoute
        init(_ current: OutputRoute) { self.current = current }
    }

    nonisolated static let airPods = OutputRoute(deviceID: 7, isPersonal: true)
    nonisolated static let speakers = OutputRoute(deviceID: 1, isPersonal: false)
    nonisolated static let display = OutputRoute(deviceID: 9, isPersonal: false)

    @Test(arguments: [PlayerControllerTests.speakers, PlayerControllerTests.display])
    func pausesWhenHeadphonesGoAwayWhateverTakesOver(_ fallback: OutputRoute) async throws {
        let routes = Routes(Self.airPods)
        let h = try await PlayerHarness.make(route: { routes.current })
        h.player.play(h.ids)
        routes.current = fallback
        h.fake.changeDevice()
        #expect(!h.player.isPlaying)
    }

    @Test func keepsPlayingWhenSwitchingToHeadphones() async throws {
        let routes = Routes(Self.speakers)
        let h = try await PlayerHarness.make(route: { routes.current })
        h.player.play(h.ids)
        routes.current = Self.airPods
        h.fake.changeDevice()
        #expect(h.player.isPlaying)
    }

    @Test func keepsPlayingOnOtherChangesWhileOnSpeakers() async throws {
        let routes = Routes(Self.speakers)
        let h = try await PlayerHarness.make(route: { routes.current })
        h.player.play(h.ids)
        h.fake.changeDevice() // e.g. a sample-rate change: same device
        #expect(h.player.isPlaying, "used to pause: the old rule was 'output is the built-in speaker'")
    }

    @Test func respectsTheSetting() async throws {
        let routes = Routes(Self.airPods)
        let h = try await PlayerHarness.make(route: { routes.current })
        h.player.pausesWhenHeadphonesDisconnect = false
        h.player.play(h.ids)
        routes.current = Self.speakers
        h.fake.changeDevice()
        #expect(h.player.isPlaying)
    }
}

@MainActor
@Suite("PlayerController robustness")
struct PlayerControllerRobustnessTests {
    @Test func staleTrackIDsFromViewsAreIgnored() async throws {
        let h = try await PlayerHarness.make()
        var library = h.library
        library[h.ids[1]] = nil
        h.player.setLibrary(library)
        // A view still showing the removed track asks to play from the row after it.
        h.player.play(h.ids, startingAt: 2)
        #expect(h.player.queue.items.map(\.trackID) == [h.ids[0], h.ids[2], h.ids[3], h.ids[4]])
        #expect(h.player.currentTrack?.id == h.ids[2], "start index is remapped past the removed row")
        h.player.playNext([h.ids[1]])
        h.player.addToQueue([h.ids[1]])
        #expect(!h.player.queue.items.contains { $0.trackID == h.ids[1] })
    }

    @Test func equalizerAppliesImmediatelyAndPersistsDebounced() async throws {
        let h = try await PlayerHarness.make()
        var eq = EqualizerSettings.flat
        eq.isEnabled = true
        for gain in stride(from: Float(0), through: 6, by: 1) {
            eq.gains[0] = gain
            h.player.setEqualizer(eq)
        }
        #expect(h.fake.appliedEqualizer?.gains[0] == 6, "applied live")
        #expect(h.state.equalizer.gains[0] == 0, "not yet persisted mid-drag")
        // The debounced write lands shortly after the last change (poll: the suite runs in parallel).
        for _ in 0..<100 where h.state.equalizer.gains[0] != 6 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(h.state.equalizer.gains[0] == 6)
        // Saving state (e.g. at quit) flushes a pending write immediately.
        eq.gains[0] = -3
        h.player.setEqualizer(eq)
        await h.player.saveState()
        #expect(h.state.equalizer.gains[0] == -3)
    }
}
