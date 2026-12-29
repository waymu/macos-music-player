import Foundation
import Testing
@testable import PlayerCore

/// A controller over a fake output and an in-memory store, with a folder of `count` files (/m/1.mp3 … /m/N.mp3).
@MainActor
struct PlayerHarness {
    let store: StateStore
    let fake: FakeAudioOutput
    let player: PlayerController
    let tracks: [Track]

    var ids: [Track.ID] { tracks.map(\.id) }
    func url(_ index: Int) -> URL { tracks[index].url }

    static func make(trackCount: Int = 5, store: StateStore = StateStore(fileURL: nil), route: @escaping @MainActor () -> OutputRoute = { .unknown }) -> PlayerHarness {
        let tracks = (1...trackCount).map { Track(url: URL(fileURLWithPath: "/m/\($0).mp3"), size: Int64($0)) }
        let fake = FakeAudioOutput()
        let player = PlayerController(output: fake, store: store, outputRoute: route)
        return PlayerHarness(store: store, fake: fake, player: player, tracks: tracks)
    }
}

@MainActor
@Suite("PlayerController")
struct PlayerControllerTests {
    @Test func playStartsAtTheFileAndPreparesTheNextGaplessly() {
        let h = PlayerHarness.make()
        h.player.play(h.tracks, startingAt: 1)
        #expect(h.player.currentTrack == h.tracks[1])
        #expect(h.player.isPlaying)
        #expect(h.fake.loadedURL == h.url(1))
        #expect(h.fake.nextURL == h.url(2))
        #expect(h.store.state.lastFile == h.ids[1])
    }

    @Test func theFolderPlaysInOrderAndStopsOnTheLastFileAtItsStart() {
        let h = PlayerHarness.make(trackCount: 3)
        h.player.play(h.tracks, startingAt: 1)
        h.fake.finishItem() // gapless into 3
        #expect(h.player.currentTrack == h.tracks[2])
        #expect(h.fake.nextURL == nil, "nothing after the last file")
        h.fake.currentTime = 100
        h.fake.finishItem()
        #expect(h.player.currentTrack == h.tracks[2], "stays on the last file")
        #expect(!h.player.isPlaying)
        #expect(h.fake.loadedURL == h.url(2) && h.fake.currentTime == 0, "paused at its start")
        h.player.togglePlayPause()
        #expect(h.player.isPlaying && h.fake.isPlaying, "Play starts it again")
    }

    @Test func launchLoadsTheLastFilePausedAtItsPlace() {
        let h = PlayerHarness.make()
        h.player.load(h.tracks, current: h.ids[3], at: 42)
        #expect(h.player.currentTrack == h.tracks[3])
        #expect(!h.player.isPlaying && !h.fake.isPlaying, "never starts by itself")
        #expect(h.fake.currentTime == 42)
        h.player.load(h.tracks, current: "/elsewhere/x.mp3", at: 0)
        #expect(h.player.currentTrack == h.tracks[3], "an unknown file changes nothing")
    }

    /// Decision 45: the last file is restored on its own, before its folder is listed. The list joins it without
    /// touching it; Next, Previous and the file's end wait for a list that holds it (or the final one), then happen.
    @Test func aRestoredFileWaitsForItsListToMove() {
        let h = PlayerHarness.make(trackCount: 4)
        h.player.restore(h.tracks[1], at: 42)
        #expect(h.player.currentTrack == h.tracks[1] && h.player.files == [h.tracks[1]])
        #expect(!h.player.isPlaying && h.fake.currentTime == 42, "paused at its place")
        #expect(h.player.hasNext, "Next isn't dimmed while the list is awaited")
        h.player.next()
        h.player.next()
        #expect(h.player.currentTrack == h.tracks[1] && h.fake.loadCount == 1, "Next waits")
        h.player.updateFiles([h.tracks[0], h.tracks[3]], isFinal: false)
        #expect(h.player.isWaitingForList, "a cached list without the file (made since): the read one decides")
        h.player.updateFiles(h.tracks)
        #expect(!h.player.isWaitingForList && h.player.currentTrack == h.tracks[3], "both presses, once it came")
        #expect(!h.player.isPlaying, "keeping the play/pause state")

        // The list joins without a load: same file, same place, the next one ready.
        let quiet = PlayerHarness.make(trackCount: 4)
        quiet.player.restore(quiet.tracks[2], at: 42)
        quiet.player.updateFiles(quiet.tracks, isFinal: false)
        #expect(quiet.player.currentIndex == 2 && quiet.fake.loadCount == 1 && quiet.fake.currentTime == 42)
        #expect(!quiet.player.isWaitingForList && quiet.fake.nextURL == quiet.url(3))

        // Previous in its first seconds goes back once the list came; the end, playing, plays on into the next file.
        let back = PlayerHarness.make(trackCount: 4)
        back.player.restore(back.tracks[2], at: 1)
        back.player.previous()
        back.player.updateFiles(back.tracks)
        #expect(back.player.currentTrack == back.tracks[1])
        let end = PlayerHarness.make(trackCount: 4)
        end.player.restore(end.tracks[2], at: 170)
        end.player.togglePlayPause()
        end.fake.finishItem()
        #expect(end.player.currentTrack == end.tracks[2] && !end.player.isPlaying && end.fake.currentTime == 0, "stopped at its start meanwhile")
        end.player.updateFiles(end.tracks, isFinal: false)
        #expect(end.player.currentTrack == end.tracks[3] && end.player.isPlaying)
    }

    /// Decision 45: the bar shows a relaunch's last file before it's loaded. Play pressed then plays it once it's
    /// restored (at its place), Next waits for it and its list, the rest does nothing; a file found gone cancels all.
    @Test func playBeforeTheRestoreLandsPlaysOnceItDoes() {
        let h = PlayerHarness.make(trackCount: 3)
        h.player.expectRestore()
        #expect(h.player.hasNext, "Next isn't dimmed meanwhile")
        h.player.togglePlayPause()
        h.player.seek(to: 30)
        h.player.previous()
        #expect(!h.player.isPlaying && h.fake.loadCount == 0 && h.player.currentTrack == nil, "nothing to play yet")
        h.player.restore(h.tracks[0], at: 12)
        #expect(h.player.isPlaying && h.fake.isPlaying && h.fake.currentTime == 12, "Play: it plays from its place once loaded")

        let twice = PlayerHarness.make(trackCount: 3)
        twice.player.expectRestore()
        twice.player.togglePlayPause()
        twice.player.togglePlayPause()
        twice.player.next()
        twice.player.restore(twice.tracks[0], at: 12)
        #expect(!twice.player.isPlaying && twice.fake.currentTime == 12, "Play, then Pause: paused at its place")
        twice.player.updateFiles(twice.tracks)
        #expect(twice.player.currentTrack == twice.tracks[1], "the Next pressed meanwhile, once the list came")

        let gone = PlayerHarness.make()
        gone.player.expectRestore()
        gone.player.togglePlayPause()
        gone.player.next()
        gone.player.cancelRestore()
        #expect(!gone.player.hasNext && !gone.player.isWaitingForList && gone.player.currentTrack == nil)
        gone.player.load(gone.tracks, current: gone.ids[1], at: 0)
        #expect(!gone.player.isPlaying && gone.player.currentTrack == gone.tracks[1], "nothing left over from before")
    }

    @Test func nextKeepsThePlayStateAndDoesNothingOnTheLastFile() {
        let h = PlayerHarness.make(trackCount: 3)
        h.player.play(h.tracks, startingAt: 0)
        h.player.pause()
        h.player.next()
        #expect(h.player.currentTrack == h.tracks[1] && !h.player.isPlaying)
        h.player.next()
        #expect(!h.player.hasNext)
        h.player.next()
        #expect(h.player.currentTrack == h.tracks[2])
    }

    @Test func previousRestartsAfterThreeSecondsOrGoesBackSkippingUnplayableFiles() {
        let h = PlayerHarness.make()
        h.fake.failingURLs = [h.url(1)]
        h.player.play(h.tracks, startingAt: 0)
        h.player.next() // 2 fails: skipped to 3
        #expect(h.player.currentTrack == h.tracks[2])
        #expect(h.player.unplayable == [h.ids[1]])
        h.fake.currentTime = 10
        h.player.previous()
        #expect(h.player.currentTrack == h.tracks[2] && h.fake.currentTime == 0, "restarts the file")
        h.player.previous()
        #expect(h.player.currentTrack == h.tracks[0], "jumps over the file that can't be played")
        h.player.previous()
        #expect(h.player.currentTrack == h.tracks[0], "the first file restarts")
    }

    @Test func aFileThatCantBePlayedIsSkippedAndTheLastOneStopsWithItCurrent() {
        let h = PlayerHarness.make(trackCount: 3)
        h.fake.failingURLs = [h.url(0), h.url(2)]
        h.player.play(h.tracks, startingAt: 0)
        #expect(h.player.currentTrack == h.tracks[1])
        #expect(h.player.isPlaying)
        h.fake.finishItem()
        #expect(h.player.currentTrack == h.tracks[2], "stops on the broken last file")
        #expect(!h.player.isPlaying)
        #expect(h.player.unplayable == Set([h.ids[0], h.ids[2]]))
        #expect(h.player.lastFailure?.trackID == h.ids[2])
    }

    @Test func aFileThatIsGoneIsReportedAsGoneAndSkipped() {
        let h = PlayerHarness.make(trackCount: 3)
        h.fake.failingURLs = [h.url(1)]
        h.fake.loadFailure = { AudioEngineError.fileNotFound($0) }
        h.player.play(h.tracks, startingAt: 0)
        h.fake.finishItem()
        #expect(h.player.currentTrack == h.tracks[2] && h.player.isPlaying)
        #expect(h.player.lastFailure?.isMissing == true && h.player.lastFailure?.trackID == h.ids[1])
        #expect(h.player.unplayable.isEmpty, "a file that's gone isn't marked \"Can't play this file\"")
    }

    /// The real engine with real files: one deleted while waiting its turn is skipped, and deleting the one that's
    /// playing doesn't stop it (it's open).
    @Test func filesDeletedWhilePlayingOrQueuedDontStopPlayback() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let urls = try (1...3).map { try TestAudio.writeTone(to: folder.url.appending(path: "\($0).caf"), seconds: 0.4) }
        let (engine, _) = try TestAudio.makeEngine()
        let player = PlayerController(output: engine, store: StateStore(fileURL: nil), outputRoute: { .unknown })
        try FileManager.default.removeItem(at: urls[1])
        player.play(urls.map { Track(url: $0) }, startingAt: 0)
        try FileManager.default.removeItem(at: urls[0])
        try await engine.render(seconds: 0.6)
        #expect(player.currentTrack?.url == urls[2], "on to the third file")
        #expect(player.isPlaying)
        #expect(player.lastFailure?.isMissing == true)
    }

    @Test func aFileThatLoadsAgainIsNoLongerMarked() {
        let h = PlayerHarness.make(trackCount: 2)
        h.fake.failingURLs = [h.url(0)]
        h.player.play(h.tracks, startingAt: 0)
        #expect(h.player.unplayable == [h.ids[0]])
        h.fake.failingURLs = []
        h.player.play(h.tracks, startingAt: 0)
        #expect(h.player.unplayable.isEmpty)
    }

    /// An output that won't start again (slow AirPods) isn't the file's fault: playback pauses on it, unmarked, and Play
    /// tries again.
    @Test func anOutputThatWontStartPausesOnTheFileWithoutMarkingIt() {
        let h = PlayerHarness.make(trackCount: 2)
        h.player.play(h.tracks, startingAt: 0)
        h.fake.delegate?.audioOutputDidFail(AudioEngineError.outputUnavailable)
        #expect(h.player.currentTrack == h.tracks[0] && !h.player.isPlaying && !h.fake.isPlaying)
        #expect(h.player.unplayable.isEmpty && h.player.lastFailure?.isMissing == false)
        h.player.resume()
        #expect(h.player.currentTrack == h.tracks[0] && h.player.isPlaying && h.fake.isPlaying)
    }

    @Test func updatedFolderKeepsTheCurrentFile() {
        let h = PlayerHarness.make(trackCount: 3)
        h.player.play(Array(h.tracks.prefix(2)), startingAt: 1)
        #expect(!h.player.hasNext)
        h.player.updateFiles(h.tracks)
        #expect(h.player.currentTrack == h.tracks[1] && h.player.hasNext)
        #expect(h.fake.nextURL == h.url(2))
        h.player.updateFiles([h.tracks[0]])
        #expect(h.player.files.count == 3, "the current file is gone: the queue stays")
        let reexported = Track(url: h.url(1), size: 999)
        h.player.updateFiles([h.tracks[0], reexported])
        #expect(h.player.files.count == 2 && h.player.currentTrack?.id == h.tracks[1].id, "a new size is the same file")
    }

    /// The queue's sidebar folder was renamed while the app was open: Next finds the files at their new paths, and the
    /// place is saved under the new path, not the old one.
    @Test func aMovedQueueFollowsItsFolder() {
        let h = PlayerHarness.make(trackCount: 3)
        h.player.play(h.tracks, startingAt: 0)
        h.player.followMove(from: "/m", to: "/renamed")
        #expect(h.player.files.map(\.id) == ["/renamed/1.mp3", "/renamed/2.mp3", "/renamed/3.mp3"])
        #expect(h.player.files.map(\.size) == h.tracks.map(\.size))
        #expect(h.fake.nextURL == URL(fileURLWithPath: "/renamed/2.mp3"))
        h.player.seek(to: 30)
        #expect(h.store.state.lastFile == "/renamed/1.mp3")
        h.player.next()
        #expect(h.player.currentTrack?.id == "/renamed/2.mp3")
        h.player.followMove(from: "/elsewhere", to: "/x")
        #expect(h.player.currentTrack?.id == "/renamed/2.mp3", "another folder's move changes nothing")
    }

    /// A file that couldn't be played is passed over without trying it again: Next goes straight to the one after it.
    @Test func aKnownUnplayableFileIsSkippedWithoutALoad() {
        let h = PlayerHarness.make(trackCount: 3)
        h.fake.failingURLs = [h.url(1)]
        h.player.play(h.tracks, startingAt: 0)
        h.player.next()
        #expect(h.player.currentTrack == h.tracks[2] && h.player.unplayable == [h.tracks[1].id])
        h.player.play(h.tracks, startingAt: 0)
        let loads = h.fake.loadCount
        h.player.next()
        #expect(h.player.currentTrack == h.tracks[2])
        #expect(h.fake.loadCount == loads + 1, "only the file after it is loaded")
    }

    @Test func seekSkipAndThePositionIsSaved() {
        let h = PlayerHarness.make()
        h.player.play(h.tracks, startingAt: 0)
        h.player.seek(to: 60)
        #expect(h.fake.currentTime == 60)
        #expect(h.store.state.lastPosition == 60)
        h.player.skipForward()
        #expect(h.fake.currentTime == 65)
        h.player.skipBackward()
        #expect(h.fake.currentTime == 60)
        h.player.seek(to: 178)
        h.player.skipForward()
        #expect(h.fake.currentTime == 178, "past the end is ignored")
        h.player.seek(to: -5)
        #expect(h.fake.currentTime == 0)
    }

    @Test func speedStepsAndVolumeAreKept() {
        let store = StateStore(fileURL: nil)
        let h = PlayerHarness.make(store: store)
        #expect(h.player.rate == 1)
        h.player.slower()
        #expect(h.player.rate == 0.9 && h.fake.rate == 0.9)
        h.player.faster()
        h.player.faster()
        h.player.faster()
        #expect(h.player.rate == 1.25)
        h.player.faster()
        h.player.faster()
        #expect(h.player.rate == 1.5, "the fastest step")
        h.player.setRate(0.77)
        #expect(h.player.rate == 0.8, "the nearest step")
        h.player.setVolume(2)
        #expect(h.player.volume == 1)
        h.player.setVolume(0.4)
        #expect(store.state.rate == 0.8 && store.state.volume == 0.4)
        let again = PlayerHarness.make(store: store)
        #expect(again.player.rate == 0.8 && again.fake.rate == 0.8 && again.player.volume == 0.4)
    }

    static let speakers = OutputRoute(deviceID: 1, isPersonal: false)
    static let headphones = OutputRoute(deviceID: 2, isPersonal: true)

    @MainActor final class Route { var value = PlayerControllerTests.headphones }

    @Test func pausesWhenHeadphonesGoAway() {
        let route = Route()
        let h = PlayerHarness.make(route: { route.value })
        h.player.play(h.tracks, startingAt: 0)
        route.value = Self.speakers
        h.fake.changeDevice()
        #expect(!h.player.isPlaying)
        h.player.resume()
        route.value = Self.headphones
        h.fake.changeDevice()
        #expect(h.player.isPlaying, "switching to headphones keeps playing")
    }
}
