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
          arguments: [Fixtures.mp3WithSyncedLyrics, Fixtures.m4aWithPlainLyrics, Fixtures.flacMultiGenre, Fixtures.untaggedWav])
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

    @Test(.enabled(if: Fixtures.isAvailable))
    func loadThrowsForNonAudioFile() throws {
        let (engine, _) = try TestAudio.makeEngine()
        #expect(throws: AudioEngineError.unsupportedFormat(Fixtures.nonAudio)) { try engine.load(Fixtures.nonAudio, at: 0) }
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

    @Test func errorsAreUserPresentable() {
        let url = URL(fileURLWithPath: "/Music/Song Title.flac")
        for error in [AudioEngineError.fileNotFound(url), .unsupportedFormat(url), .unreadableFile(url)] {
            #expect(error.errorDescription?.contains("Song Title.flac") == true)
            #expect(error.recoverySuggestion?.isEmpty == false)
        }
        #expect(AudioEngineError.outputUnavailable.errorDescription?.isEmpty == false)
    }

    @Test func failedLoadKeepsCurrentItem() throws {
        let url = try tone("a", seconds: 3)
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(url, at: 1)
        #expect(throws: AudioEngineError.self) { try engine.load(self.directory.appending(path: "nope.wav"), at: 0) }
        #expect(engine.duration == 3)
        #expect(abs(engine.currentTime - 1) < 1e-4)
    }

    // MARK: Position and seeking

    @Test func seekWhilePaused() throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 3), at: 0)
        engine.seek(to: 2)
        #expect(abs(engine.currentTime - 2) < 1e-4)
        engine.seek(to: -1)
        #expect(engine.currentTime == 0)
        engine.seek(to: .infinity)
        #expect(abs(engine.currentTime - 3) < 1e-3)
        engine.seek(to: .nan)
        #expect(engine.currentTime == 0)
        #expect(!engine.isPlaying)
    }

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
        engine.balance = -1
        engine.volume = 0.5
        for (name, rate) in [("a", 22_050.0), ("b", 44_100.0), ("c", 22_050.0), ("d", 48_000.0)] {
            try engine.load(try tone(name, sampleRate: rate, seconds: 2), at: 0)
            try engine.play()
            let audio = try await engine.render(seconds: 0.5)
            #expect(abs(engine.currentTime - 0.5) < 0.05, "\(rate) Hz: \(engine.currentTime)")
            #expect(abs(audio.rms(channel: 0, in: 8_000..<22_050) - Float(0.25 / 2.squareRoot())) < 0.01, "volume kept")
            #expect(audio.rms(channel: 1, in: 8_000..<22_050) < 0.001, "balance kept")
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
        #expect(spy.loopFinishes == 1)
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

    // MARK: Parameters

    @Test func parametersAreClamped() throws {
        let (engine, _) = try TestAudio.makeEngine()
        let graph = engine.graph

        engine.volume = 1.5
        #expect(engine.volume == 1 && graph.engine.mainMixerNode.outputVolume == 1)
        engine.volume = -1
        #expect(engine.volume == 0 && graph.engine.mainMixerNode.outputVolume == 0)
        engine.volume = .nan
        #expect(engine.volume == 0)

        #expect(!graph.usesTimePitch, "no time-stretching (or its latency) at normal speed")
        engine.rate = 3
        #expect(engine.rate == 2 && graph.timePitch.rate == 2 && graph.usesTimePitch)
        engine.rate = 0.1
        #expect(engine.rate == 0.25 && graph.timePitch.rate == 0.25)
        engine.rate = 1
        #expect(!graph.usesTimePitch)

        engine.balance = -3
        #expect(engine.balance == -1 && graph.player.pan == -1)
        engine.balance = 2
        #expect(engine.balance == 1 && graph.player.pan == 1)
    }

    @Test func equalizerSettingsAreApplied() throws {
        let (engine, _) = try TestAudio.makeEngine()
        let eq = engine.graph.equalizer
        #expect(eq.bands.map(\.frequency) == EqualizerSettings.frequencies)
        #expect(eq.bands.allSatisfy { $0.filterType == .parametric && $0.bandwidth == 1 && !$0.bypass })
        #expect(eq.bypass, "disabled by default")

        var settings = EqualizerSettings(isEnabled: true, gains: [20, -20, 3, 0, 0, 0, 0, 0, 0, 1], preamp: -30)
        engine.apply(settings)
        #expect(!eq.bypass)
        #expect(eq.bands.map(\.gain) == [15, -15, 3, 0, 0, 0, 0, 0, 0, 1])
        #expect(eq.globalGain == -15)

        settings.isEnabled = false
        engine.apply(settings)
        #expect(eq.bypass)

        engine.apply(EqualizerSettings(isEnabled: true))
        #expect(eq.bypass, "a flat curve is bypassed to save CPU")

        engine.apply(EqualizerSettings(isEnabled: true, gains: [4]))
        #expect(eq.bands.map(\.gain) == [4, 0, 0, 0, 0, 0, 0, 0, 0, 0], "malformed gains are tolerated")
    }

    @Test func equalizerShapesRenderedAudio() async throws {
        let url = try tone("a", seconds: 2)
        let window = 22_050..<44_100
        let (flat, _) = try TestAudio.makeEngine()
        try flat.load(url, at: 0)
        try flat.play()
        let reference = try await flat.render(seconds: 1).rms(channel: 0, in: window)

        let (boosted, _) = try TestAudio.makeEngine()
        var settings = EqualizerSettings(isEnabled: true)
        settings.setGain(12, forBand: 4) // 500 Hz, near the 440 Hz tone
        boosted.apply(settings)
        try boosted.load(url, at: 0)
        try boosted.play()
        let level = try await boosted.render(seconds: 1).rms(channel: 0, in: window)
        #expect(level / reference > 2.5)
    }

    /// Balance is a linear per-channel gain: the favored side keeps full gain, the other is scaled.
    @Test(arguments: [(Float(-1), Float(1), Float(0)), (-0.5, 1, 0.5), (0, 1, 1), (0.5, 0.5, 1), (1, 0, 1)])
    func balanceAppliesLinearChannelGains(balance: Float, left: Float, right: Float) async throws {
        let (engine, _) = try TestAudio.makeEngine()
        engine.balance = balance
        try engine.load(try tone("a", seconds: 2), at: 0)
        try engine.play()
        let audio = try await engine.render(seconds: 1)
        let window = 11_025..<44_100
        let unity = Float(0.5 / 2.squareRoot())
        #expect(abs(audio.rms(channel: 0, in: window) / unity - left) < 0.01)
        #expect(abs(audio.rms(channel: 1, in: window) / unity - right) < 0.01)
    }

    @Test func monoIsPlayedOnBothChannelsAtUnityGain() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone("mono", channels: 1, seconds: 2), at: 0)
        try engine.play()
        let audio = try await engine.render(seconds: 1)
        let unity = Float(0.5 / 2.squareRoot())
        #expect(abs(audio.rms(channel: 0, in: 11_025..<44_100) - unity) < 0.005)
        #expect(abs(audio.rms(channel: 1, in: 11_025..<44_100) - unity) < 0.005)
    }

    @Test func volumeScalesOutput() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        engine.volume = 0.5
        try engine.load(try tone("a", seconds: 2), at: 0)
        try engine.play()
        let audio = try await engine.render(seconds: 1)
        #expect(abs(audio.rms(channel: 0, in: 11_025..<44_100) - Float(0.25 / 2.squareRoot())) < 0.005)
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

    @Test func transitionIsSampleContinuous() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("first", seconds: 1), at: 0)
        engine.setNext(try tone("second", seconds: 1, phaseOffset: 44_100))
        try engine.play()
        let samples = try await engine.render(seconds: 1.8).channels[0]
        #expect(spy.finishes == [true])
        // One continuous sine wave across the boundary: no click (second difference stays tiny) and no gap.
        let start = try #require(samples.firstIndex { abs($0) > 1e-3 })
        let step = 2 * Float.pi * 440 / 44_100
        let ideal: Float = 0.5 * step * step
        var worst: Float = 0
        for index in (start + 2)..<min(samples.count, start + 75_000) {
            worst = max(worst, abs(samples[index] - 2 * samples[index - 1] + samples[index - 2]))
        }
        #expect(worst < ideal * 1.2)
    }

    @Test(.enabled(if: Fixtures.isAvailable))
    func mp3ToFlacTransitionIsGapless() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(Fixtures.mp3WithSyncedLyrics, at: 0)
        engine.seek(to: engine.duration - 1)
        engine.setNext(Fixtures.flacMultiGenre)
        try engine.play()
        try await engine.render(seconds: 1.5)
        #expect(spy.finishes == [true])
        let flac = try AVAudioFile(forReading: Fixtures.flacMultiGenre)
        #expect(engine.duration == Double(flac.length) / flac.processingFormat.sampleRate)
        #expect(abs(engine.currentTime - 0.5) < 0.1)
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

    @Test func playAfterFinishRestartsItem() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 1), at: 0.5)
        try engine.play()
        try await engine.render(seconds: 1)
        #expect(spy.finishes == [false])
        try engine.play()
        #expect(engine.currentTime < playingTolerance)
        try await engine.render(seconds: 0.3)
        #expect(abs(engine.currentTime - 0.3) < playingTolerance)
    }

    @Test func successorIsScheduledShortlyBeforeTheEnd() throws {
        let (engine, _) = try TestAudio.makeEngine()
        engine.preloadLeadTime = 2
        try engine.load(try tone("a", seconds: 10), at: 0)
        engine.setNext(try tone("b", seconds: 1))
        try engine.play()
        #expect(!engine.hasScheduledNext)
        engine.seek(to: 8.5)
        #expect(engine.hasScheduledNext)
        engine.seek(to: 1)
        #expect(!engine.hasScheduledNext)
        engine.rate = 2
        engine.seek(to: 6) // 4 s left at 2× = 2 s
        #expect(engine.hasScheduledNext)
        engine.pause()
        #expect(engine.hasScheduledNext, "stays queued while paused")
    }

    @Test func changingNextAfterItWasScheduledReschedules() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 2), at: 1.5)
        engine.setNext(try tone("b", seconds: 3))
        try engine.play()
        try await engine.render(seconds: 0.2)
        engine.setNext(try tone("c", seconds: 4))
        #expect(engine.hasScheduledNext)
        #expect(abs(engine.currentTime - 1.7) < playingTolerance, "keeps the position")
        try await engine.render(seconds: 1)
        #expect(spy.finishes == [true])
        #expect(engine.duration == 4)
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

    @Test func consecutiveGaplessTransitions() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 1), at: 0.5)
        engine.setNext(try tone("b", seconds: 1))
        try engine.play()
        try await engine.render(seconds: 0.7)
        #expect(spy.finishes == [true])
        #expect(!engine.hasScheduledNext, "the next item must be set again after a transition")
        engine.setNext(try tone("c", seconds: 2))
        try await engine.render(seconds: 1)
        #expect(spy.finishes == [true, true])
        #expect(engine.duration == 2)
    }

    // MARK: Stale completions

    @Test func stopIgnoresPendingCompletions() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 2), at: 1.8)
        engine.setNext(try tone("b", seconds: 2))
        try engine.play()
        try await engine.render(seconds: 0.1)
        engine.stop()
        await settle()
        #expect(spy.finishes.isEmpty)
        #expect(engine.duration == 0 && engine.currentTime == 0 && !engine.isPlaying)
    }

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

    @Test func configurationChangeWhilePausedStaysPaused() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone("a", seconds: 4), at: 2)
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine.graph.engine)
        #expect(await waitUntil { spy.deviceChanges == 1 })
        #expect(!engine.isPlaying)
        #expect(abs(engine.currentTime - 2) < 1e-4)
    }

    // MARK: Real time

    /// A configuration-change notification while the engine runs (late or duplicate) must not leave
    /// it silent or stuck: playback continues from the same position.
    @Test(.enabled(if: TestAudio.realTimeTestsEnabled), .timeLimit(.minutes(1)))
    func realTimeConfigurationChangeWhilePlaying() async throws {
        let engine = AudioEngine()
        let spy = AudioOutputDelegateSpy()
        engine.delegate = spy
        engine.volume = 0
        try engine.load(try tone("a", seconds: 4), at: 0)
        try engine.play()
        try await Task.sleep(for: .milliseconds(400))
        let before = engine.currentTime
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine.graph.engine)
        #expect(spy.deviceChanges == 1)
        #expect(engine.isPlaying && engine.graph.isRunning)
        try await Task.sleep(for: .milliseconds(600))
        #expect(engine.currentTime > before + 0.4, "still advancing: \(before) → \(engine.currentTime)")
        #expect(spy.failures.isEmpty)
        engine.stop()
    }

    /// Short real-time check of the device path (`.dataPlayedBack` completions, the preload timer,
    /// pausing audio I/O). Muted.
    @Test(.enabled(if: TestAudio.realTimeTestsEnabled), .timeLimit(.minutes(1)))
    func realTimeGaplessTransitionAndPause() async throws {
        let engine = AudioEngine()
        let spy = AudioOutputDelegateSpy()
        engine.delegate = spy
        engine.volume = 0
        engine.preloadLeadTime = 1
        try engine.load(try tone("a", seconds: 3), at: 1.4)
        engine.setNext(try tone("b", seconds: 2))
        try engine.play()
        #expect(engine.graph.isRunning)
        #expect(!engine.hasScheduledNext, "waits for the preload timer")
        // Generous timeouts: on a busy machine (parallel tests) main-actor hops can be late.
        #expect(await waitUntil(timeout: .seconds(8)) { engine.hasScheduledNext })
        #expect(await waitUntil(timeout: .seconds(10)) { spy.finishes == [true] })
        #expect(engine.duration == 2)
        #expect(engine.currentTime < 1)
        engine.pause()
        #expect(!engine.isPlaying && !engine.graph.isRunning)
        engine.stop()
    }
}
