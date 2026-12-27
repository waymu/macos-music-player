import AVFoundation
import Testing
@testable import PlayerCore

/// A-B repeat through the real engine, rendered offline so repeat counts, pauses and finish timing
/// can be checked sample by sample.
@MainActor
@Suite("AudioEngine loops")
final class AudioEngineLoopTests {
    private let directory: URL
    private let sampleRate = 44_100.0
    /// Region used by most tests: 1.0–1.5 s of a 4 s file.
    private let region = (start: 1.0, end: 1.5)

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "AudioEngineLoopTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func tone(seconds: Double = 4) throws -> URL {
        try TestAudio.writeTone(to: directory.appending(path: "tone.caf"), seconds: seconds)
    }

    private func ramp(seconds: Double = 4) throws -> URL {
        try TestAudio.writeRamp(to: directory.appending(path: "ramp.caf"), seconds: seconds)
    }

    private func loop(count: Int?, between: TimeInterval = 0, after: TimeInterval = 0) -> LoopRegion {
        LoopRegion(start: region.start, end: region.end, repeatCount: count, pauseBetweenRepeats: between, pauseAfter: after)
    }

    private func frames(_ seconds: Double) -> Int { Int((seconds * sampleRate).rounded()) }

    private func rms(_ audio: RenderedAudio, _ from: Double, _ to: Double) -> Float {
        audio.rms(channel: 0, in: frames(from)..<min(frames(to), audio.channels[0].count))
    }

    private let toneRMS = Float(0.5 / 2.squareRoot())

    // MARK: Repeats and finishing

    @Test func repeatsTheRegionThenPlaysTheRestOfTheItem() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 3))
        #expect(engine.loopStatus == LoopStatus(repeatNumber: 1, pauseRemaining: nil))
        try engine.play()

        try await engine.render(seconds: 0.4)
        #expect(abs(engine.currentTime - 1.4) < 0.01)
        try await engine.render(seconds: 0.2)
        #expect(engine.loopStatus?.repeatNumber == 2)
        #expect(abs(engine.currentTime - 1.1) < 0.01)

        let rest = try await engine.render(seconds: 1.2) // the rest of play 2, play 3, then 0.3 s of the rest
        #expect(spy.loopFinishes == 1)
        #expect(engine.isPlaying, "the rest of the item plays on, without a stop")
        #expect(engine.loopStatus == nil)
        #expect(abs(engine.currentTime - (region.end + 0.3)) < 0.01)
        #expect(longestSilence(rest.channels[0]) < 3, "no gap after the last play")
        let tail = try await engine.render(seconds: 3)
        #expect(spy.finishes == [false], "then the item ends")
        #expect(abs(Double(tail.channels[0].count) / sampleRate - (4 - region.end - 0.3)) < 0.03)
    }

    @Test func repeatsAreSampleAccurateAndSeamless() async throws {
        let url = try ramp()
        let total = frames(4)
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(url, at: region.start)
        engine.setLoopRegion(loop(count: 3))
        try engine.play()
        let output = try await engine.render(seconds: 1.4).channels[0]
        let start = frames(region.start), length = frames(region.end - region.start)
        let tolerance = 0.25 * 0.9 / Float(total)
        var mismatches = 0
        for index in output.indices where abs(output[index] - TestAudio.rampValue(start + index % length, frames: total)) > tolerance {
            mismatches += 1
        }
        #expect(mismatches == 0, "every output frame is the expected source frame, across loop boundaries")
    }

    @Test func pausesAreSilentAndReportedWhileCountingDown() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(seconds: region.end), at: region.start) // the region ends with the item
        engine.setLoopRegion(loop(count: 2, between: 0.5, after: 0.3))
        try engine.play()

        let first = try await engine.render(seconds: 0.75)
        #expect(abs(rms(first, 0.05, 0.45) - toneRMS) < 0.01)
        #expect(rms(first, 0.52, 0.74) < 1e-4, "pause is silence")
        let status = try #require(engine.loopStatus)
        #expect(status.repeatNumber == 1)
        #expect(abs((status.pauseRemaining ?? 0) - 0.25) < 0.01)
        #expect(engine.currentTime == region.end, "reports the region end during a pause")

        let rest = try await engine.render(seconds: 2)
        #expect(spy.loopFinishes == 1)
        // Remaining: 0.25 pause + 0.5 repeat 2 + 0.3 pause after.
        #expect(abs(Double(rest.channels[0].count) / sampleRate - 1.05) < 0.03, "finish waits for pauseAfter")
        #expect(abs(rms(rest, 0.27, 0.73) - toneRMS) < 0.01)
        #expect(rms(rest, 0.77, 1.0) < 1e-4)
    }

    @Test func foreverRepeatsUntilChanged() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: nil))
        try engine.play()
        try await engine.render(seconds: 3.1)
        #expect(engine.loopStatus?.repeatNumber == 7)
        #expect(abs(engine.currentTime - 1.1) < 0.01)
        #expect(spy.loopFinishes == 0 && engine.isPlaying)
    }

    // MARK: Pausing

    @Test func pauseAndResumeMidGap() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 3, between: 1))
        try engine.play()
        try await engine.render(seconds: 0.9)
        engine.pause()
        #expect(!engine.graph.isRunning)
        let remaining = try #require(engine.loopStatus?.pauseRemaining)
        #expect(abs(remaining - 0.6) < 0.01)
        await settle()
        #expect(engine.loopStatus?.pauseRemaining == remaining, "frozen while paused")

        try engine.play()
        let audio = try await engine.render(seconds: 0.8)
        #expect(rms(audio, 0.02, 0.58) < 1e-4, "the rest of the pause")
        #expect(abs(rms(audio, 0.62, 0.78) - toneRMS) < 0.01)
        #expect(engine.loopStatus == LoopStatus(repeatNumber: 2, pauseRemaining: nil))
        #expect(abs(engine.currentTime - 1.2) < 0.01)
    }

    // MARK: Sequences

    /// The user's example (v2 spec §2.1), scaled down: loops X, Y and Z, each played 3 times with a pause between
    /// plays and a longer one between loops, then the rest of the file. Every sample lands where it should: the
    /// sequence is one continuous schedule on the running player.
    @Test func theUsersExampleIsOneSampleAccurateSchedule() async throws {
        let seconds = 2.0
        let url = try ramp(seconds: seconds)
        let total = frames(seconds)
        let (engine, spy) = try TestAudio.makeEngine()
        let between = 0.1, betweenLoops = 0.2
        let regions = [(0.5, 0.7), (1.0, 1.2), (1.5, 1.7)].enumerated().map { index, range in
            LoopRegion(start: range.0, end: range.1, repeatCount: 3, pauseBetweenRepeats: between, pauseAfter: index < 2 ? betweenLoops : 0)
        }
        try engine.load(url, at: 0.5)
        engine.setLoops(LoopSequence(regions: regions, index: 0))
        try engine.play()
        let output = try await engine.render(seconds: 5).channels[0]

        #expect(spy.startedLoops == [1, 2], "Y, then Z, by themselves")
        #expect(spy.loopFinishes == 1)
        #expect(spy.finishes == [false], "then the rest of the file, then its end")
        // Expected: for each loop 3 plays with `between` silence, `betweenLoops` after X and Y; then 1.7–2.0 s.
        var expected: [Int?] = [] // a source frame, or nil for silence
        for (index, region) in regions.enumerated() {
            for play in 1...3 {
                expected += (frames(region.start)..<frames(region.end)).map { $0 }
                expected += Array(repeating: nil, count: frames(play < 3 ? between : (index < 2 ? betweenLoops : 0)))
            }
        }
        expected += (frames(1.7)..<total).map { $0 }
        #expect(output.count >= expected.count && output.count - expected.count < frames(0.03), "\(output.count) frames rendered, \(expected.count) expected")
        let tolerance = 0.25 * 0.9 / Float(total)
        var mismatches = 0
        for (index, source) in expected.prefix(output.count).enumerated() {
            let value = source.map { TestAudio.rampValue($0, frames: total) } ?? 0
            if abs(output[index] - value) > tolerance { mismatches += 1 }
        }
        #expect(mismatches == 0, "every play, pause and the rest of the file exactly in place")
    }

    /// Changing a later loop while it's already queued behind the playing one reschedules from the current position:
    /// the change applies, with nothing played twice.
    @Test func changingTheNextLoopWhileItIsQueued() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(seconds: 3), at: 0.5)
        let first = LoopRegion(start: 0.5, end: 0.7, repeatCount: 1, pauseBetweenRepeats: 0, pauseAfter: 0.5)
        var second = LoopRegion(start: 1.0, end: 1.2, repeatCount: 1)
        engine.setLoops(LoopSequence(regions: [first, second], index: 0))
        try engine.play()
        try await engine.render(seconds: 0.4) // in the pause after the first loop: the second is queued
        #expect(engine.loopStatus?.pauseRemaining != nil)
        second.repeatCount = 2
        engine.setLoops(LoopSequence(regions: [first, second], index: 0))
        try await engine.render(seconds: 0.4) // the rest of the pause, then the second loop's first play
        #expect(spy.startedLoops == [1])
        try await engine.render(seconds: 0.2)
        #expect(engine.loopStatus?.repeatNumber == 2, "the new count applies")
        try await engine.render(seconds: 3)
        #expect(spy.loopFinishes == 1 && spy.finishes == [false])
    }

    /// The controller's update for the loop it thinks is playing can come after playback went on to the next loop, or
    /// past the last one, but before that news reached the main actor: playback stays where it is.
    @Test func anUpdateAsPlaybackGoesOnAppliesFromWherePlaybackIs() async throws {
        let x = LoopRegion(start: 0.5, end: 0.7, repeatCount: 1)
        let y = LoopRegion(start: 1.0, end: 1.2, repeatCount: 1)
        for (regions, after) in [([x, y], 1.0..<1.2), ([y], 1.2..<3.0)] {
            let (engine, spy) = try TestAudio.makeEngine()
            try engine.load(try tone(seconds: 3), at: regions[0].start)
            engine.setLoops(LoopSequence(regions: regions, index: 0))
            try engine.play()
            try await engine.render(seconds: 0.15)
            try engine.renderWithoutCompletions(seconds: 0.1)
            engine.setLoops(LoopSequence(regions: regions, index: 0))
            #expect(after.contains(engine.currentTime), "still 0.05 s into what follows, not back in the loop: \(engine.currentTime)")
            try await engine.render(seconds: 3)
            #expect(spy.startedLoops == (regions.count == 2 ? [1] : []) && spy.loopFinishes == 1 && spy.finishes == [false])
        }
    }

    /// A jump (``AudioEngine/setLoops(_:from:)`` with a time) starts the loop at play 1 from there, whatever was
    /// playing, and what follows still plays behind it; without loops, playback goes on from there.
    @Test func aJumpStartsTheLoopAtPlayOneFromThere() async throws {
        let x = LoopRegion(start: 0.5, end: 0.7, repeatCount: 2)
        let y = LoopRegion(start: 1.0, end: 1.2, repeatCount: 1)
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(seconds: 3), at: x.start)
        engine.setLoops(LoopSequence(regions: [x, y], index: 0))
        try engine.play()
        try await engine.render(seconds: 0.3)
        #expect(engine.loopStatus?.repeatNumber == 2)
        engine.setLoops(LoopSequence(regions: [x, y], index: 0), from: x.start)
        #expect(engine.loopStatus?.repeatNumber == 1 && abs(engine.currentTime - x.start) < 0.01)
        try await engine.render(seconds: 0.5) // X twice (0.4 s), then into Y
        #expect(spy.startedLoops == [1])
        engine.setLoops(nil, from: 2)
        #expect(engine.loopStatus == nil && abs(engine.currentTime - 2) < 0.01)
        try await engine.render(seconds: 1.5)
        #expect(spy.finishes == [false], "the rest of the file from 2 s, then its end")
    }

    // MARK: Changing the region

    @Test func resettingTheSameRegionKeepsTheCurrentRepeatWithoutInterruption() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(seconds: region.end), at: region.start) // the region ends with the item
        engine.setLoopRegion(loop(count: 3))
        try engine.play()
        let before = try await engine.render(seconds: 0.7)
        engine.setLoopRegion(loop(count: 5))
        #expect(engine.loopStatus?.repeatNumber == 2)
        #expect(abs(engine.currentTime - 1.2) < 0.01)
        let after = try await engine.render(seconds: 3)
        #expect(spy.loopFinishes == 1)
        #expect(abs(Double(after.channels[0].count) / sampleRate - 1.8) < 0.03, "3 more repeats after the current one")
        let samples = before.channels[0] + after.channels[0]
        #expect(longestSilence(Array(samples.prefix(frames(2.5)))) < 3, "no dropout when only the count changed")
    }

    @Test func changingThePauseAppliesAtTheNextPauseWithoutInterruptingAudio() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 3, between: 0.5))
        try engine.play()
        let before = try await engine.render(seconds: 0.2)
        engine.setLoopRegion(loop(count: 3, between: 1))
        let after = try await engine.render(seconds: 1.6)
        let samples = before.channels[0] + after.channels[0]
        let audio = RenderedAudio(channels: [samples])
        #expect(longestSilence(Array(samples[0..<frames(0.49)])) < 3, "repeat 1 plays through")
        #expect(rms(audio, 0.52, 1.48) < 1e-4, "the new 1 s pause")
        #expect(abs(rms(audio, 1.52, 1.78) - toneRMS) < 0.01)
        #expect(engine.loopStatus?.repeatNumber == 2)
    }

    /// Regression: a pause change waiting for the next pause was dropped when playback restarted
    /// (seek, resume, device or speed change) before that pause began.
    @Test func aDeferredPauseChangeSurvivesASeek() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 3, between: 0.5))
        try engine.play()
        try await engine.render(seconds: 0.2)
        engine.setLoopRegion(loop(count: 3, between: 1)) // waits for the pause after repeat 1
        engine.seek(to: 1.2)
        try await engine.render(seconds: 0.35) // 0.05 s into the pause
        let remaining = try #require(engine.loopStatus?.pauseRemaining)
        #expect(abs(remaining - 0.95) < 0.02, "the new 1 s pause, not the old 0.5 s one")
    }

    @Test func reducingTheCountBelowTheCurrentRepeatFinishesAfterIt() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 5))
        try engine.play()
        try await engine.render(seconds: 1.2) // repeat 3
        engine.setLoopRegion(loop(count: 2))
        #expect(engine.loopStatus?.repeatNumber == 2)
        try await engine.render(seconds: 1)
        #expect(spy.loopFinishes == 1)
    }

    @Test func aDifferentRangeRestartsAtRepeatOne() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 3))
        try engine.play()
        try await engine.render(seconds: 0.7)
        engine.setLoopRegion(LoopRegion(start: 1.1, end: 1.6, repeatCount: 3))
        #expect(engine.loopStatus == LoopStatus(repeatNumber: 1, pauseRemaining: nil), "inside the new range: continue")
        #expect(abs(engine.currentTime - 1.2) < 0.01)
        engine.setLoopRegion(LoopRegion(start: 0.2, end: 0.6, repeatCount: 3))
        #expect(abs(engine.currentTime - 0.2) < 0.01, "after the new range: move to its start")
    }

    @Test func leadInEntersTheRegionSeamlessly() async throws {
        let url = try ramp(seconds: region.end) // the region ends with the item
        let total = frames(region.end)
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(url, at: 0.5)
        engine.setLoopRegion(loop(count: 2))
        #expect(engine.loopStatus == LoopStatus(repeatNumber: 1, pauseRemaining: nil, isLeadIn: true))
        #expect(engine.currentTime == 0.5)
        try engine.play()
        let first = try await engine.render(seconds: 0.3)
        #expect(engine.loopStatus?.isLeadIn == true)
        let rest = try await engine.render(seconds: 3)
        #expect(spy.loopFinishes == 1)

        // Lead-in (0.5 s) + 2 repeats; the lead-in isn't counted as a repeat.
        let output = first.channels[0] + rest.channels[0]
        #expect(abs(Double(output.count) / sampleRate - 1.5) < 0.03)
        let leadIn = frames(0.5), start = frames(region.start), length = frames(region.end - region.start)
        let tolerance = 0.25 * 0.9 / Float(total)
        var mismatches = 0
        for index in 0..<min(output.count, leadIn + 2 * length) {
            let source = index < leadIn ? frames(0.5) + index : start + (index - leadIn) % length
            if abs(output[index] - TestAudio.rampValue(source, frames: total)) > tolerance { mismatches += 1 }
        }
        #expect(mismatches == 0)
    }

    @Test func seekingWithARegion() async throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 3))
        try engine.play()
        try await engine.render(seconds: 0.7) // repeat 2
        engine.seek(to: 1.3)
        #expect(engine.loopStatus == LoopStatus(repeatNumber: 2, pauseRemaining: nil), "inside keeps the repeat")
        #expect(abs(engine.currentTime - 1.3) < 0.01)
        engine.seek(to: 3)
        #expect(engine.loopStatus?.repeatNumber == 2)
        #expect(abs(engine.currentTime - region.start) < 0.01, "after the end moves to the start")
        engine.seek(to: 0.4)
        #expect(engine.loopStatus == LoopStatus(repeatNumber: 1, pauseRemaining: nil, isLeadIn: true), "before is a lead-in")
        #expect(abs(engine.currentTime - 0.4) < 0.01)
        try await engine.render(seconds: 0.7)
        #expect(engine.loopStatus == LoopStatus(repeatNumber: 1, pauseRemaining: nil))
        #expect(abs(engine.currentTime - 1.1) < 0.01)
    }

    @Test func clearingTheRegionContinuesFromThePosition() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 3))
        try engine.play()
        try await engine.render(seconds: 0.7)
        engine.setLoopRegion(nil)
        #expect(engine.loopStatus == nil)
        #expect(abs(engine.currentTime - 1.2) < 0.01)
        try await engine.render(seconds: 1)
        #expect(abs(engine.currentTime - 2.2) < 0.01, "plays past the old end")
        #expect(spy.loopFinishes == 0)
    }

    @Test func loadAndStopClearTheRegion() throws {
        let (engine, _) = try TestAudio.makeEngine()
        let url = try tone()
        try engine.load(url, at: 0)
        engine.setLoopRegion(loop(count: 2))
        #expect(engine.loopStatus != nil)
        try engine.load(url, at: 0)
        #expect(engine.loopStatus == nil)
        engine.setLoopRegion(loop(count: 2))
        engine.stop()
        #expect(engine.loopStatus == nil)
        engine.setLoopRegion(loop(count: 2))
        #expect(engine.loopStatus == nil, "ignored with nothing loaded")
    }

    @Test func invalidRegionsAreIgnoredAndTinyOnesExtended() throws {
        let (engine, _) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: 0)
        engine.setLoopRegion(LoopRegion(start: 2, end: 1, repeatCount: 1))
        #expect(engine.loopStatus == nil)
        engine.setLoopRegion(LoopRegion(start: 2, end: 2.001, repeatCount: 1))
        #expect(engine.loopStatus != nil)
    }

    @Test func noGaplessNextWhileLooping() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: nil))
        engine.setNext(try TestAudio.writeTone(to: directory.appending(path: "next.caf"), seconds: 1))
        try engine.play()
        #expect(!engine.hasScheduledNext)
        engine.setLoopRegion(LoopRegion(start: 3.6, end: 3.9, repeatCount: nil))
        engine.seek(to: 3.7)
        #expect(!engine.hasScheduledNext)
        engine.setLoopRegion(nil)
        #expect(engine.hasScheduledNext, "re-armed once the region is cleared near the end")
        try await engine.render(seconds: 0.6)
        #expect(spy.finishes == [true])
    }

    @Test func deviceChangeKeepsTheLoopPosition() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(), at: region.start)
        engine.setLoopRegion(loop(count: 3, between: 1))
        try engine.play()
        try await engine.render(seconds: 0.8) // in the pause after repeat 1
        let before = try #require(engine.loopStatus?.pauseRemaining)
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine.graph.engine)
        #expect(await waitUntil { spy.deviceChanges == 1 })
        #expect(engine.isPlaying)
        #expect(abs((engine.loopStatus?.pauseRemaining ?? 0) - before) < 0.01)
    }

    // MARK: Playback rate

    /// Pauses last their wall-clock duration at any rate; region audio is time-stretched.
    @Test(arguments: [Float(0.5), 2])
    func pausesAreWallClockAtAnyRate(_ rate: Float) async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(seconds: region.end), at: region.start) // the region ends with the item
        engine.rate = rate
        engine.setLoopRegion(loop(count: 2, between: 1))
        try engine.play()
        let repeatDuration = 0.5 / Double(rate)

        try await engine.render(seconds: repeatDuration + 0.5)
        let remaining = try #require(engine.loopStatus?.pauseRemaining)
        #expect(abs(remaining - 0.5) < 0.15)

        let rest = try await engine.render(seconds: 5)
        #expect(spy.loopFinishes == 1)
        let total = repeatDuration + 0.5 + Double(rest.channels[0].count) / sampleRate
        #expect(abs(total - (2 * repeatDuration + 1)) < 0.2)
    }

    /// A speed change in the middle of a loop keeps its count and pauses: the rest of the current play and the later
    /// plays are time-stretched, the pauses stay wall-clock, and it still finishes after the 3rd play (v2 amendment 2).
    @Test func aSpeedChangeMidLoopKeepsTheCountAndPauses() async throws {
        let (engine, spy) = try TestAudio.makeEngine()
        try engine.load(try tone(seconds: region.end), at: region.start) // the region ends with the item
        engine.setLoopRegion(loop(count: 3, between: 0.5))
        try engine.play()
        try await engine.render(seconds: 0.25) // halfway through play 1 at 1×
        engine.rate = 2
        let rest = try await engine.render(seconds: 5)
        #expect(spy.loopFinishes == 1, "finishes once, after play 3")
        // 0.25 s left of play 1 → 0.125 s; plays 2–3 → 0.25 s each; two 0.5 s pauses.
        let total = 0.25 + Double(rest.channels[0].count) / sampleRate
        #expect(abs(total - (0.25 + 0.125 + 0.5 + 0.25 + 0.5 + 0.25)) < 0.2)
    }

    /// A speed change during a pause keeps the pause as long as it was set (wall clock), the part already heard
    /// counted at the old speed (v2 amendment 2): from 1×, which splices the time-pitch unit in, and between two other
    /// speeds, which doesn't.
    @Test(arguments: [(Float(1), Float(1.25)), (1.25, 1.5), (0.6, 0.5)])
    func aSpeedChangeDuringAPauseKeepsItsLength(_ rates: (from: Float, to: Float)) async throws {
        /// The silence heard: play 1, then a 2 s pause, at `from` until 1 s into the pause, then at `to`.
        func pause(_ from: Float, _ to: Float) async throws -> Double {
            let (engine, _) = try TestAudio.makeEngine()
            try engine.load(try tone(seconds: region.end), at: region.start) // the region ends with the item
            engine.rate = from
            engine.setLoopRegion(loop(count: 2, between: 2))
            try engine.play()
            let before = try await engine.render(seconds: 0.5 / Double(from) + 1)
            engine.rate = to
            let after = try await engine.render(seconds: 5)
            return Double(longestSilence(before.channels[0] + after.channels[0])) / sampleRate
        }
        // The time-pitch unit blurs each edge of a silence a little, depending on the speed: compare with the speeds
        // unchanged. Silence already scheduled at the change (half a second or so) plays at the new speed.
        let expected = try await (pause(rates.from, rates.from) + pause(rates.to, rates.to)) / 2
        let changed = try await pause(rates.from, rates.to)
        #expect(abs(changed - expected) < 0.03, "the pause lasted \(changed) s, \(expected) s expected")
    }

    // MARK: Real time

    /// Short muted run on the audio device: render callbacks drive the steps, and the finish is
    /// reported once the audio has been heard (after the device's output latency).
    ///
    /// The lower bound is strict (never early). The upper bound allows for the device and for a busy
    /// machine: when other tests keep the main actor busy, completion hops arrive late (seen on a
    /// 12-core Mac running the suite in parallel: ~3 s instead of ~1 s).
    @Test(.enabled(if: TestAudio.realTimeTestsEnabled), .timeLimit(.minutes(1)))
    func realTimeLoopFinishesOnTime() async throws {
        let engine = AudioEngine()
        let spy = AudioOutputDelegateSpy()
        engine.delegate = spy
        engine.volume = 0
        try engine.load(try tone(seconds: 1.3), at: region.start) // the region ends with the item
        engine.setLoopRegion(LoopRegion(start: 1, end: 1.3, repeatCount: 2, pauseBetweenRepeats: 0.2))
        let started = ContinuousClock.now
        try engine.play()
        #expect(await waitUntil(timeout: .seconds(10)) { spy.loopFinishes == 1 })
        let elapsed = started.duration(to: .now)
        // 0.3 + 0.2 + 0.3 s of region and pause, plus what the engine waits for the output to play it.
        let expected = Duration.seconds(0.8 + engine.graph.outputLatency + 0.05)
        #expect(elapsed >= expected - .milliseconds(100), "finished early: \(elapsed), expected ≥ \(expected)")
        #expect(elapsed < expected + .seconds(3), "finished late: \(elapsed), expected about \(expected)")
        #expect(!engine.isPlaying)
        #expect(engine.graph.isRunning, "audio I/O idles a while before it pauses")
        engine.stop()
    }

    // MARK: Helpers

    private func longestSilence(_ samples: [Float]) -> Int {
        var longest = 0, run = 0
        for sample in samples {
            run = abs(sample) < 1e-6 ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }
}
