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
