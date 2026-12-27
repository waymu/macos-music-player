import Foundation
import os
import Testing
@testable import PlayerCore

@MainActor
@Suite("SleepTimer")
struct SleepTimerTests {
    func makeTimer() async throws -> (SleepTimer, PlayerHarness) {
        let h = try await PlayerHarness.make()
        let defaults = UserDefaults(suiteName: "SleepTimer-\(UUID().uuidString)")!
        // A very long tick so the background task never fires during the test; we drive `advance` manually.
        return (SleepTimer(player: h.player, defaults: defaults, tick: .seconds(3600)), h)
    }

    @Test func countsDownOnlyWhilePlaying() async throws {
        let (timer, h) = try await makeTimer()
        timer.start(duration: 10)
        timer.advance(by: .seconds(4))
        #expect(timer.remaining == 10, "not playing → frozen")
        h.player.play(h.ids)
        timer.advance(by: .seconds(4))
        #expect(timer.remaining == 6)
    }

    @Test func firingPausesAndTurnsOff() async throws {
        let (timer, h) = try await makeTimer()
        h.player.play(h.ids)
        timer.start(duration: 3)
        timer.advance(by: .seconds(3))
        #expect(!timer.isRunning)
        #expect(!h.player.isPlaying)
    }

    @Test func finishCurrentSongLetsTheSongEndInsteadOfPausing() async throws {
        let (timer, h) = try await makeTimer()
        timer.finishesCurrentSong = true
        h.player.play(h.ids, startingAt: 1)
        timer.start(duration: 3)
        timer.advance(by: .seconds(3))
        #expect(!timer.isRunning)
        #expect(h.player.isPlaying, "keeps playing to the end of the song")
        #expect(h.player.stopsAfterCurrentSong)
        h.fake.currentTime = 170
        h.fake.finishItem()
        #expect(!h.player.isPlaying)
        #expect(h.player.currentTrack?.id == h.ids[1], "stops on the song that was playing (Android SLP-5)")
        #expect(h.fake.currentTime == 0, "paused at its start")
        #expect(!h.player.stopsAfterCurrentSong)
    }

    @Test func finishCurrentSongDoesNotWaitForAForeverLoop() async throws {
        let (timer, h) = try await makeTimer()
        timer.finishesCurrentSong = true
        h.player.play(h.ids)
        h.player.setLoops(TrackLoops(isEnabled: true, sections: [LoopSection(start: 10, end: 20, repeatCount: nil)]), for: h.ids[0])
        timer.start(duration: 3)
        timer.advance(by: .seconds(3))
        #expect(!h.player.isPlaying, "a forever loop never ends, so the timer pauses right away")
        #expect(!h.player.stopsAfterCurrentSong)
    }

    @Test func finishCurrentSongIsRemembered() async throws {
        let defaults = UserDefaults(suiteName: "SleepTimer-\(UUID().uuidString)")!
        let h = try await PlayerHarness.make()
        #expect(!SleepTimer(player: h.player, defaults: defaults).finishesCurrentSong, "off by default, like Android")
        SleepTimer(player: h.player, defaults: defaults).finishesCurrentSong = true
        #expect(SleepTimer(player: h.player, defaults: defaults).finishesCurrentSong)
    }

    @Test func durationIsRememberedAndStopClears() async throws {
        let (timer, _) = try await makeTimer()
        #expect(timer.duration == SleepTimer.defaultDuration)
        timer.start(duration: 90)
        #expect(timer.duration == 90)
        timer.stop()
        #expect(timer.remaining == nil)
    }

    /// The Controls menu observes only on/off. If ticks invalidated it, SwiftUI rebuilt the open menu every second and a
    /// click on Off landed on a replaced item (Sleep Timer › Off did nothing).
    @Test func countdownTicksDontInvalidateIsRunning() async throws {
        let (timer, h) = try await makeTimer()
        h.player.play(h.ids)
        timer.start(duration: 10)
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = timer.isRunning } onChange: { changed.withLock { $0 = true } }
        timer.advance(by: .seconds(1))
        timer.advance(by: .seconds(1))
        #expect(timer.remaining == 8)
        #expect(!changed.withLock { $0 }, "a tick changed isRunning's observation")
        timer.stop()
        #expect(changed.withLock { $0 }, "stopping changes isRunning")
        #expect(!timer.isRunning)
    }
}
