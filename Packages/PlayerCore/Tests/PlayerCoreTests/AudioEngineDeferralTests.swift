import AVFoundation
import Testing
@testable import PlayerCore

/// Real-time, the engine does its slow work (stop, reconnect, start, reschedule) in the next pass after the frame, in
/// the order it was asked for (§8). These tests force that on the offline engine and check fast sequences of calls: what
/// the engine reports meanwhile, and where it ends up.
@MainActor
@Suite("AudioEngine work after the frame")
final class AudioEngineDeferralTests {
    private let directory: URL
    private let playingTolerance = 0.02

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "AudioEngineDeferralTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func tone(_ name: String, seconds: Double) throws -> URL {
        try TestAudio.writeTone(to: directory.appending(path: "\(name).caf"), seconds: seconds)
    }

    /// ⌘= ⌘= ⌘− within one frame: one change of the graph, to the last speed; playback goes on at it.
    @Test func speedChangesInOneFrameMakeOne() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 6), at: 0)
        try engine.play()
        try await engine.render(seconds: 1)
        engine.forcesDeferral = true
        engine.rate = 1.1
        engine.rate = 1.25
        engine.rate = 1.1
        #expect(engine.pending.count == 1 && engine.rate == 1.1, "one change waits")
        #expect(!engine.graph.usesTimePitch, "the graph is untouched until the next pass")
        #expect(abs(engine.currentTime - 1) < playingTolerance)
        engine.applyPending()
        #expect(engine.pending.isEmpty && engine.graph.usesTimePitch && engine.isPlaying)
        try await engine.render(seconds: 1)
        #expect(abs(engine.currentTime - 2.1) < 0.2, "at 1.1× (is \(engine.currentTime))")
    }

    /// A speed change there and back within one frame changes nothing.
    @Test func speedThereAndBackInOneFrameIsNothing() throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 2), at: 0)
        engine.forcesDeferral = true
        engine.rate = 0.9
        engine.rate = 1
        engine.applyPending()
        #expect(!engine.graph.usesTimePitch && engine.rate == 1)
    }

    /// A seek during a pending load is where the new item starts; Play then plays it from there.
    @Test func aSeekDuringAPendingLoadIsTheLoadsPlace() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        engine.forcesDeferral = true
        try engine.load(try tone("b", seconds: 6), at: 0)
        engine.seek(to: 3)
        try engine.play()
        #expect(engine.duration == 6 && abs(engine.currentTime - 3) < 0.001, "reads as the new item at the seek")
        engine.applyPending()
        #expect(engine.isPlaying && engine.duration == 6)
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 3.5) < playingTolerance)
    }

    /// Seeks in a row make one; a play and a pause within one frame cancel out.
    @Test func seeksInARowMakeOneAndPlayThenPauseIsNothing() throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 6), at: 0)
        engine.forcesDeferral = true
        engine.seek(to: 1)
        engine.seek(to: 2)
        engine.seek(to: 4)
        try engine.play()
        engine.pause()
        #expect(engine.pending.count == 1 && abs(engine.currentTime - 4) < 0.001)
        engine.applyPending()
        #expect(!engine.isPlaying && abs(engine.currentTime - 4) < playingTolerance)
    }

    /// A loop jump asked for after a seek wins: playback is in the loop, at its start.
    @Test func aLoopJumpAfterASeekWins() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 6), at: 0)
        try engine.play()
        engine.forcesDeferral = true
        engine.seek(to: 4)
        engine.setLoops(LoopSequence(regions: [LoopRegion(start: 1, end: 2, repeatCount: 3)], index: 0), from: 1)
        #expect(abs(engine.currentTime - 1) < 0.001 && engine.loopStatus == nil, "the jump's place, no status until it's done")
        engine.applyPending()
        try await engine.render(seconds: 0.25)
        #expect(abs(engine.currentTime - 1.25) < playingTolerance)
        #expect(engine.loopStatus?.repeatNumber == 1)
    }

    /// Play after audio I/O paused (idle) waits for the next pass; then it starts I/O and plays.
    @Test func playAfterIOPausedWaitsForThePass() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        engine.graph.pause() // as after the idle time
        engine.forcesDeferral = true
        try engine.play()
        #expect(engine.pending.count == 1 && !engine.isPlaying, "nothing started yet")
        engine.applyPending()
        #expect(engine.isPlaying && engine.graph.isRunning)
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 0.5) < playingTolerance)
    }

    /// Real-time, Play after audio I/O paused starts it off the main actor, then plays; what's asked for meanwhile waits
    /// and keeps its order.
    @Test func playAfterIOPausedStartsTheOutputOffTheMainActor() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 6), at: 0)
        engine.graph.pause() // as after the idle time
        engine.forcesDeferral = true
        engine.forcesGraphWorkOffMain = true
        try engine.play()
        engine.applyPending()
        let start = try #require(engine.graphWork, "the output starts")
        #expect(!engine.isPlaying && !engine.isOutputRunning)
        engine.seek(to: 2)
        #expect(engine.pending.count == 1 && abs(engine.currentTime - 2) < 0.001, "the seek waits, and reads as asked for")
        await start.value
        #expect(engine.isPlaying && engine.isOutputRunning)
        engine.applyPending()
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 2.5) < playingTolerance)
    }

    /// A stop while the output starts is done once it has; a load asked for after the stop is kept.
    @Test func aStopWhileTheOutputStartsWaitsForIt() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        engine.graph.pause()
        engine.forcesDeferral = true
        engine.forcesGraphWorkOffMain = true
        try engine.play()
        engine.applyPending()
        let start = try #require(engine.graphWork, "the output starts")
        engine.stop()
        try engine.load(try tone("b", seconds: 6), at: 1)
        await start.value
        #expect(!engine.isPlaying && !engine.isOutputRunning, "stopped")
        engine.applyPending()
        #expect(engine.duration == 6 && abs(engine.currentTime - 1) < 0.001, "then the load")
    }

    /// Real-time, a speed across 1× (⌘= ⌘= ⌘− in one frame: one change) splices the time-pitch unit in off the main
    /// actor; meanwhile the place reads as where it was, and a seek and another speed asked for wait, in order.
    @Test func aSpeedAcross1RestartsOffTheMainActor() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 8), at: 0)
        try engine.play()
        try await engine.render(seconds: 1)
        engine.forcesDeferral = true
        engine.forcesGraphWorkOffMain = true
        engine.rate = 1.1
        engine.rate = 1.25
        engine.rate = 1.1
        engine.applyPending()
        let restart = try #require(engine.graphWork, "the graph is rewired off the main actor")
        #expect(!engine.isOutputRunning && abs(engine.currentTime - 1) < playingTolerance, "the place, where it was")
        engine.seek(to: 3)
        engine.rate = 1.25
        #expect(engine.pending.count == 2 && abs(engine.currentTime - 3) < 0.001, "both wait; the seek reads as asked for")
        await restart.value
        #expect(engine.isPlaying && engine.isOutputRunning && engine.graph.usesTimePitch)
        engine.applyPending()
        #expect(engine.graphWork == nil, "1.1× → 1.25× needs no rewire")
        try await engine.render(seconds: 1)
        #expect(abs(engine.currentTime - 4.25) < 0.2, "from the seek at 1.25× (is \(engine.currentTime))")
    }

    /// A loop jump asked for during the rewire wins over where playback was.
    @Test func aLoopJumpDuringASpeedRestartIsWherePlaybackGoesOn() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 8), at: 0)
        try engine.play()
        try await engine.render(seconds: 0.5)
        engine.forcesDeferral = true
        engine.forcesGraphWorkOffMain = true
        engine.rate = 0.9
        engine.applyPending()
        let restart = try #require(engine.graphWork, "the graph is rewired off the main actor")
        engine.setLoops(LoopSequence(regions: [LoopRegion(start: 4, end: 6, repeatCount: 3)], index: 0), from: 4)
        await restart.value
        engine.applyPending()
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 4.45) < 0.1, "in the loop at 0.9× (is \(engine.currentTime))")
        #expect(engine.loopStatus?.repeatNumber == 1)
    }

    /// Paused, a speed across 1× rewires without starting the output; Play starts it (off the main actor too).
    @Test func aSpeedAcross1WhilePausedThenPlay() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 1)
        engine.forcesDeferral = true
        engine.forcesGraphWorkOffMain = true
        engine.rate = 0.9
        engine.applyPending()
        let restart = try #require(engine.graphWork)
        await restart.value
        #expect(!engine.isPlaying && !engine.isOutputRunning && engine.graph.usesTimePitch)
        try engine.play()
        engine.applyPending()
        let start = try #require(engine.graphWork, "the output starts off the main actor")
        await start.value
        #expect(engine.isPlaying && engine.isOutputRunning)
        try await engine.render(seconds: 1)
        #expect(abs(engine.currentTime - 1.9) < 0.1, "from 1 s at 0.9× (is \(engine.currentTime))")
    }

    /// Real-time, a file at another sample rate has the chain connected for it off the main actor before its load;
    /// meanwhile it reads as the new file at its place, and a seek and a play asked for wait, in order.
    @Test func aLoadAtAnotherSampleRateRewiresOffTheMainActorFirst() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        try engine.play()
        try await engine.render(seconds: 0.5)
        engine.forcesDeferral = true
        engine.forcesGraphWorkOffMain = true
        try engine.load(try TestAudio.writeTone(to: directory.appending(path: "b48.caf"), sampleRate: 48_000, seconds: 6), at: 1)
        engine.seek(to: 2)
        try engine.play()
        engine.applyPending()
        let rewire = try #require(engine.graphWork, "the chain is connected for 48 kHz off the main actor")
        #expect(engine.duration == 6 && abs(engine.currentTime - 2) < 0.001, "reads as the new file at the seek")
        await rewire.value
        #expect(engine.graph.sampleRate == 48_000)
        engine.applyPending()
        let start = try #require(engine.graphWork, "then the output starts off the main actor")
        await start.value
        #expect(engine.isPlaying)
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 2.5) < playingTolerance, "is \(engine.currentTime)")
    }

    /// Next and previous across sample rates within one frame: only the last file is loaded, rewired for if it needs it.
    @Test func fastFileChangesAcrossSampleRatesMakeOneRewire() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        let a = try tone("a", seconds: 4)
        let b = try TestAudio.writeTone(to: directory.appending(path: "b48.caf"), sampleRate: 48_000, seconds: 6)
        try engine.load(a, at: 0)
        engine.forcesDeferral = true
        engine.forcesGraphWorkOffMain = true
        try engine.load(b, at: 0)
        try engine.load(a, at: 0)
        engine.applyPending()
        #expect(engine.graphWork == nil && engine.duration == 4, "back at a's rate: no rewire")
        try engine.load(b, at: 0)
        try engine.load(a, at: 0)
        try engine.load(b, at: 1)
        #expect(engine.pending.count == 1)
        engine.applyPending()
        let rewire = try #require(engine.graphWork, "one rewire, for b")
        await rewire.value
        engine.applyPending()
        #expect(engine.graphWork == nil && engine.graph.sampleRate == 48_000 && engine.duration == 6)
        #expect(abs(engine.currentTime - 1) < 0.001)
    }

    /// A loop jump asked for with a load at another sample rate is where playback goes on, after the rewire.
    @Test func aLoopJumpWithALoadAtAnotherSampleRate() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        engine.forcesDeferral = true
        engine.forcesGraphWorkOffMain = true
        try engine.load(try TestAudio.writeTone(to: directory.appending(path: "b48.caf"), sampleRate: 48_000, seconds: 8), at: 0)
        engine.setLoops(LoopSequence(regions: [LoopRegion(start: 3, end: 5, repeatCount: 2)], index: 0), from: 3)
        try engine.play()
        engine.applyPending()
        let rewire = try #require(engine.graphWork)
        await rewire.value
        engine.applyPending()
        let start = try #require(engine.graphWork, "the output starts")
        await start.value
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 3.5) < playingTolerance, "in the loop (is \(engine.currentTime))")
        #expect(engine.loopStatus?.repeatNumber == 1)
    }

    /// A file change with its loops on (a load and a loop jump in one pass): playback goes on in the loop, at its start.
    @Test func aLoadWithItsLoopsOnPlaysInTheLoop() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        try engine.play()
        try await engine.render(seconds: 0.5)
        engine.forcesDeferral = true
        try engine.load(try tone("b", seconds: 8), at: 0)
        engine.setLoops(LoopSequence(regions: [LoopRegion(start: 2, end: 4, repeatCount: 2), LoopRegion(start: 5, end: 6, repeatCount: 1)], index: 0), from: 2)
        try engine.play()
        engine.applyPending()
        #expect(engine.isPlaying && engine.duration == 8)
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 2.5) < playingTolerance, "in the first loop (is \(engine.currentTime))")
        #expect(engine.loopStatus?.repeatNumber == 1)
    }
}

