import AVFoundation
import Testing
@testable import PlayerCore

/// Engine tests render offline (manual rendering mode): deterministic, faster than real time and silent.
@MainActor
@Suite("AudioEngine")
final class AudioEngineTests {
    private let directory: URL
    /// While playing at normal speed, positions match the rendered output within a render chunk.
    /// (Time-stretching adds ~70 ms, resampling ~40 ms; those tests use wider tolerances.)
    private let playingTolerance = 0.02

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "AudioEngineTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func tone(_ name: String, sampleRate: Double = 44_100, channels: UInt32 = 2, seconds: Double,
                      amplitude: Float = 0.5, phaseOffset: Int = 0) throws -> URL {
        try TestAudio.writeTone(to: directory.appending(path: "\(name).caf"), sampleRate: sampleRate, channels: channels,
                                seconds: seconds, amplitude: amplitude, phaseOffset: phaseOffset)
    }

    // MARK: Loading

    @Test(.enabled(if: Fixtures.isAvailable),
          arguments: [Fixtures.mp3, Fixtures.m4a, Fixtures.flac, Fixtures.wav])
    func loadReportsFileDuration(_ url: URL) throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(url, at: 0)
        let file = try AVAudioFile(forReading: url)
        #expect(engine.duration == Double(file.length) / file.processingFormat.sampleRate)
        #expect(engine.duration > 20)
        #expect(engine.currentTime == 0)
        #expect(!engine.isPlaying)
    }

    @Test func loadPositionsAtTime() throws {
        let url = try tone("a", seconds: 3)
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(url, at: 1.25)
        #expect(abs(engine.currentTime - 1.25) < 1e-4)
        try engine.load(url, at: 99)
        #expect(abs(engine.currentTime - engine.duration) < 1e-3)
        try engine.load(url, at: -4)
        #expect(engine.currentTime == 0)
    }

    @Test func loadThrowsForMissingFileOrDirectory() throws {
        let (engine, _) = try TestAudio.makeEngine()
        let missing = directory.appending(path: "missing.mp3")
        #expect(throws: AudioEngineError.fileNotFound(missing)) { try engine.load(missing, at: 0) }
        #expect(throws: AudioEngineError.fileNotFound(directory)) { try engine.load(directory, at: 0) }
    }

    @Test func loadThrowsForCorruptFile() throws {
        let broken = directory.appending(path: "broken.mp3")
        try Data("ID3\u{3}\0\0\0\0\0\u{10}not really an mp3 frame".utf8).write(to: broken)
        let empty = directory.appending(path: "empty.m4a")
        try Data().write(to: empty)
        let (engine, _) = try TestAudio.makeEngine()
        #expect(throws: AudioEngineError.unreadableFile(broken)) { try engine.load(broken, at: 0) }
        #expect(throws: AudioEngineError.unreadableFile(empty)) { try engine.load(empty, at: 0) }
    }

    @Test func failedLoadKeepsCurrentItem() throws {
        let url = try tone("a", seconds: 3)
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(url, at: 1)
        #expect(throws: AudioEngineError.self) { try engine.load(self.directory.appending(path: "nope.wav"), at: 0) }
        #expect(engine.duration == 3)
        #expect(abs(engine.currentTime - 1) < 1e-4)
    }

    /// The graph is made off the main thread by prepare() (v2 spec §8: no main-thread stall over 16 ms), once, with the
    /// small audio I/O buffer that keeps the player's restarts short (as far as the device allows); a load then plays.
    @Test(.enabled(if: TestAudio.realTimeTestsEnabled), .timeLimit(.minutes(1)))
    func preparedGraphIsMadeOnceWithTheSmallIOBuffer() async throws {
        let engine = AudioEngine()
        engine.volume = 0
        AudioEngine.prewarm() // at process start (decision 45); the engine takes that one, and prepare() waits for it
        engine.startPreparing()
        engine.startPreparing()
        await engine.prepare()
        let graph = engine.graph
        await engine.prepare()
        #expect(engine.graph === graph, "made once")
        let unit = try #require(graph.engine.outputNode.audioUnit)
        var frames: UInt32 = 0
        var range = AudioValueRange()
        var size = UInt32(MemoryLayout<UInt32>.size)
        var rangeSize = UInt32(MemoryLayout<AudioValueRange>.size)
        #expect(AudioUnitGetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, &size) == noErr)
        #expect(AudioUnitGetProperty(unit, kAudioDevicePropertyBufferFrameSizeRange, kAudioUnitScope_Global, 0, &range, &rangeSize) == noErr)
        let expected = min(max(Double(AudioEngineGraph.ioBufferFrames), range.mMinimum), range.mMaximum)
        #expect(Double(frames) == expected, "\(frames) frames (device range \(range.mMinimum)–\(range.mMaximum))")
        try engine.load(try tone("prepared", seconds: 1), at: 0)
        try engine.play()
        #expect(await waitUntil { engine.currentTime > 0.1 })
        engine.stop()
    }

    // MARK: Position and seeking

    @Test func positionFollowsRenderingAndFreezesWhilePaused() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        try engine.play()
        #expect(engine.isPlaying)
        #expect(engine.graph.isRunning)
        try await engine.render(seconds: 1)
        #expect(abs(engine.currentTime - 1) < playingTolerance)

        engine.pause()
        let pausedAt = engine.currentTime
        #expect(!engine.isPlaying)
        #expect(!engine.graph.isRunning, "audio I/O stops while paused")
        await settle()
        #expect(engine.currentTime == pausedAt)

        try engine.play()
        try await engine.render(seconds: 1)
        #expect(abs(engine.currentTime - (pausedAt + 1)) < playingTolerance)
    }

    @Test func seekWhilePlaying() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        try engine.play()
        try await engine.render(seconds: 0.5)
        engine.seek(to: 2.5)
        #expect(abs(engine.currentTime - 2.5) < playingTolerance)
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 3) < playingTolerance)
        #expect(engine.isPlaying)
    }

    @Test(arguments: [Float(0.5), 2])
    func positionScalesWithRate(_ rate: Float) async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 6), at: 0)
        engine.rate = rate
        try engine.play()
        try await engine.render(seconds: 2)
        #expect(abs(engine.currentTime - 2 * Double(rate)) < 0.2)
    }

    @Test func crossingNormalSpeedKeepsPlaying() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 6), at: 0)
        try engine.play()
        try await engine.render(seconds: 1)
        engine.rate = 2 // splices the time-pitch unit in
        #expect(engine.isPlaying && engine.graph.isRunning && engine.graph.usesTimePitch)
        #expect(abs(engine.currentTime - 1) < playingTolerance)
        try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - 2) < 0.2)
        engine.rate = 1 // and out again
        #expect(engine.isPlaying && !engine.graph.usesTimePitch)
        let resumedAt = engine.currentTime
        let audio = try await engine.render(seconds: 0.5)
        #expect(abs(engine.currentTime - (resumedAt + 0.5)) < playingTolerance)
        #expect(abs(audio.rms(channel: 0) - Float(0.5 / 2.squareRoot())) < 0.01, "audible after reconnecting")
    }

    /// Regression: after reconnecting for another sample rate the mixers kept a stale timeline, so
    /// positions (and completion bookkeeping) were off by ~38 ms (22→44 kHz) to ~0.8 s (44→22 kHz).
    @Test func positionsStayExactAcrossSampleRateChanges() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        engine.volume = 0.5
        for (name, rate) in [("a", 22_050.0), ("b", 44_100.0), ("c", 22_050.0), ("d", 48_000.0)] {
            try engine.load(try tone(name, sampleRate: rate, seconds: 2), at: 0)
            try engine.play()
            let audio = try await engine.render(seconds: 0.5)
            #expect(abs(engine.currentTime - 0.5) < 0.05, "\(rate) Hz: \(engine.currentTime)")
            #expect(abs(audio.rms(channel: 0, in: 8_000..<22_050) - Float(0.25 / 2.squareRoot())) < 0.01, "volume kept")
            #expect(abs(audio.rms(channel: 1, in: 8_000..<22_050) - Float(0.25 / 2.squareRoot())) < 0.01, "both channels")
        }
    }

    /// Regression: with the time-pitch unit connected, resuming a paused player never delivered the
    /// completions of already-scheduled audio, so gapless transitions, item ends and loops stalled.
    @Test func pauseAndResumeAtNonNormalSpeedKeepsCompletions() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        engine.rate = 1.5
        try engine.load(try tone("a", seconds: 1), at: 0.4)
        engine.setNext(try tone("b", seconds: 1))
        try engine.play()
        try await engine.render(seconds: 0.1)
        engine.pause()
        try engine.play()
        try await engine.render(seconds: 0.5) // the rest of "a" takes 0.3 s at 1.5×
        #expect(spy.finishes == [true])

        engine.setLoopRegion(LoopRegion(start: 0.6, end: 0.8, repeatCount: 2, pauseBetweenRepeats: 0.1))
        try await engine.render(seconds: 0.1)
        engine.pause()
        try engine.play()
        try await engine.render(seconds: 2)
        #expect(spy.startedLoops.first == 0, "the loop's plays finished and it started over")
    }

    @Test func outputRenderedAtDifferentDeviceRate() async throws {
        let (engine, _) = try TestAudio.makeEngine(sampleRate: 48_000)
        try engine.load(try tone("a", seconds: 3), at: 0)
        try engine.play()
        let audio = try await engine.render(seconds: 1)
        #expect(abs(engine.currentTime - 1) < playingTolerance)
        let unity = Float(0.5 / 2.squareRoot())
        #expect(abs(audio.rms(channel: 0, in: 12_000..<48_000) - unity) < 0.01)
    }

    // MARK: Channels

    @Test func monoIsPlayedOnBothChannelsAtUnityGain() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("mono", channels: 1, seconds: 2), at: 0)
        try engine.play()
        let audio = try await engine.render(seconds: 1)
        let unity = Float(0.5 / 2.squareRoot())
        #expect(abs(audio.rms(channel: 0, in: 11_025..<44_100) - unity) < 0.005)
        #expect(abs(audio.rms(channel: 1, in: 11_025..<44_100) - unity) < 0.005)
    }

    // MARK: Gapless playback

    @Test func sameSampleRateTransitionIsGapless() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 2), at: 1.5)
        engine.setNext(try tone("b", channels: 1, seconds: 3))
        #expect(!engine.hasScheduledNext, "scheduled lazily, while playing")
        try engine.play()
        #expect(engine.hasScheduledNext)
        try await engine.render(seconds: 1)
        #expect(spy.finishes == [true])
        #expect(engine.duration == 3)
        #expect(abs(engine.currentTime - 0.5) < playingTolerance)
        #expect(engine.isPlaying)
    }

    @Test func differentSampleRateEndsWithoutNext() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        let next = try tone("b", sampleRate: 48_000, seconds: 1)
        try engine.load(try tone("a", seconds: 1), at: 0.5)
        engine.setNext(next)
        try engine.play()
        #expect(!engine.hasScheduledNext)
        try await engine.render(seconds: 1)
        #expect(spy.finishes == [false])
        #expect(!engine.isPlaying)
        #expect(!engine.graph.isRunning)
        #expect(engine.currentTime == engine.duration)

        // What the controller does next.
        try engine.load(next, at: 0)
        try engine.play()
        try await engine.render(seconds: 0.5)
        #expect(engine.duration == 1)
        #expect(abs(engine.currentTime - 0.5) < 0.05, "resampling 48 → 44.1 kHz looks ahead ~40 ms")
    }

    @Test func clearingNextAfterItWasScheduled() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 2), at: 1.5)
        engine.setNext(try tone("b", seconds: 3))
        try engine.play()
        engine.setNext(nil)
        #expect(!engine.hasScheduledNext)
        try await engine.render(seconds: 1)
        #expect(spy.finishes == [false])
    }

    // MARK: Stale completions

    @Test func seekIgnoresCompletionOfReplacedSegment() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 3), at: 2.7)
        try engine.play()
        try await engine.render(seconds: 0.05)
        engine.seek(to: 0)
        try await engine.render(seconds: 0.5)
        await settle()
        #expect(spy.finishes.isEmpty)
        #expect(abs(engine.currentTime - 0.5) < playingTolerance)
    }

    @Test func loadIgnoresCompletionOfPreviousItem() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 1), at: 0.7)
        try engine.play()
        try await engine.render(seconds: 0.05)
        try engine.load(try tone("b", seconds: 2), at: 0)
        await settle()
        #expect(spy.finishes.isEmpty)
        #expect(engine.duration == 2 && !engine.isPlaying)
    }

    // MARK: Device changes

    @Test func configurationChangeRestoresPlayback() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 0)
        try engine.play()
        try await engine.render(seconds: 1)
        let before = engine.currentTime
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine.graph.engine)
        #expect(await waitUntil { spy.deviceChanges == 1 })
        #expect(engine.isPlaying)
        #expect(abs(engine.currentTime - before) < playingTolerance)
        try await engine.render(seconds: 1)
        #expect(abs(engine.currentTime - (before + 1)) < playingTolerance)
    }
}
