import AVFoundation
import Testing
@testable import PlayerCore

/// Stress tests: thousands of random operations (including invalid input) against the engine, checking
/// that nothing raises, positions stay in range, loop status matches the region, and delegate callbacks
/// always describe the current state (never a stale item).
@MainActor
@Suite("AudioEngine fuzz")
final class AudioEngineFuzzTests {
    private let directory: URL
    private var files: [Audio] = []
    private let missing: URL
    private let corrupt: URL

    /// A playable test file.
    struct Audio {
        let url: URL
        let duration: TimeInterval
        let sampleRate: Double
    }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "AudioEngineFuzz-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        missing = directory.appending(path: "missing.mp3")
        corrupt = directory.appending(path: "corrupt.m4a")
        try Data("not audio at all".utf8).write(to: corrupt)

        var urls = [
            try TestAudio.writeTone(to: directory.appending(path: "a44.caf"), seconds: 0.8),
            try TestAudio.writeTone(to: directory.appending(path: "b44mono.caf"), channels: 1, seconds: 1.3),
            try TestAudio.writeTone(to: directory.appending(path: "c48.caf"), sampleRate: 48_000, seconds: 1.5),
            try TestAudio.writeTone(to: directory.appending(path: "d22.caf"), sampleRate: 22_050, channels: 1, seconds: 1),
            try TestAudio.writeTone(to: directory.appending(path: "tiny.caf"), seconds: 0.02),
        ]
        if Fixtures.isAvailable {
            urls += [Fixtures.mp3WithSyncedLyrics, Fixtures.m4aWithPlainLyrics, Fixtures.flacMultiGenre, Fixtures.untaggedWav]
        }
        files = try urls.map { url in
            let file = try AVAudioFile(forReading: url)
            return Audio(url: url, duration: Double(file.length) / file.processingFormat.sampleRate,
                         sampleRate: file.processingFormat.sampleRate)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Offline fuzz

    /// 8 seeds × 600 operations, rendered offline (well under a second each).
    @Test(arguments: ProcessInfo.processInfo.environment["SMP_FUZZ_SEEDS"].flatMap { UInt64($0) }.map { Array(1...$0) } ?? [1, 2, 3, 4, 5, 6, 7, 8])
    func randomOperationsKeepInvariants(seed: UInt64) async throws {
        let (engine, _) = try TestAudio.makeEngine(sampleRate: seed.isMultiple(of: 2) ? 44_100 : 48_000)
        let model = FuzzModel(engine: engine, files: files)
        engine.delegate = model
        var random = SplitMix64(seed: seed)
        var history: [String] = []
        for step in 0..<600 {
            let operation = randomOperation(&random)
            history = Array((history + ["\(operation)"]).suffix(12))
            let traced = ProcessInfo.processInfo.environment["SMP_FUZZ_TRACE"] == "\(seed)"
            do {
                try await perform(operation, on: engine, model: model, random: &random)
            } catch {
                Issue.record("seed \(seed) step \(step): \(error) after \(history.joined(separator: ", ")) — \(engine.debugState)")
                return
            }
            if traced { print("TRACE \(step) \(operation) t=\(engine.currentTime) d=\(engine.duration) \(engine.debugState)") }
            model.checkInvariants("seed \(seed) step \(step) after \(history.suffix(4).joined(separator: ", ")) — \(engine.debugState)")
            model.stats.steps = step + 1
            if model.issues > 0 { break } // the first failure is the interesting one
        }
        #expect(model.failures == 0, "no render-time failures offline")
        // Coverage: the run must reach item ends, gapless starts and loop completions, and render enough.
        let stats = model.stats
        if ProcessInfo.processInfo.environment["SMP_FUZZ_STATS"] != nil { print("STATS seed \(seed): \(stats)") }
        #expect(stats.steps == 600)
        #expect(stats.renderedSeconds > 5)
        #expect(stats.itemEnds + stats.gaplessStarts + stats.loopEnds > 3)
    }

    enum Operation {
        case load, loadInvalid, play, pause, seek, seekNearEnd, setNext, loop, loopUpdate, clearLoop
        case rate, balance, volume, equalizer, stop, configurationChange, render
    }

    private func randomOperation(_ random: inout SplitMix64) -> Operation {
        let weighted: [(Operation, Int)] = [
            (.render, 30), (.seek, 8), (.seekNearEnd, 6), (.play, 8), (.pause, 4), (.load, 7), (.loadInvalid, 2),
            (.setNext, 7), (.loop, 6), (.loopUpdate, 4), (.clearLoop, 2), (.rate, 5), (.balance, 2), (.volume, 2),
            (.equalizer, 3), (.stop, 2), (.configurationChange, 2),
        ]
        var pick = Int(random.next() % UInt64(weighted.reduce(0) { $0 + $1.1 }))
        for (operation, weight) in weighted {
            if pick < weight { return operation }
            pick -= weight
        }
        return .render
    }

    private func perform(_ operation: Operation, on engine: AudioEngine, model: FuzzModel, random: inout SplitMix64) async throws {
        switch operation {
        case .load:
            let audio = files[random.index(files.count)]
            try engine.load(audio.url, at: random.time(around: audio.duration))
            model.didLoad(audio)
        case .loadInvalid:
            let url = [missing, corrupt, directory][random.index(3)]
            #expect(throws: AudioEngineError.self) { try engine.load(url, at: 0) }
        case .play:
            try engine.play()
        case .pause:
            engine.pause()
        case .seek:
            engine.seek(to: random.time(around: engine.duration))
        case .seekNearEnd:
            engine.seek(to: max(0, engine.duration - random.double(in: 0...0.15)))
            try engine.play()
        case .setNext:
            let choice = random.index(files.count + 2)
            let audio = choice < files.count ? files[choice] : nil
            let url = choice == files.count ? model.loaded?.url : audio?.url // "same" as the current item
            engine.setNext(url)
            model.next = url.flatMap { url in files.first { $0.url == url } }
        case .loop:
            let region = random.region(duration: engine.duration)
            engine.setLoopRegion(region)
            model.didSetRegion(region)
        case .loopUpdate:
            // Same range, new counts/pauses (often mid-repeat).
            guard let current = model.region else {
                return try await perform(.loop, on: engine, model: model, random: &random)
            }
            var region = current
            region.repeatCount = random.bool() ? nil : random.index(5)
            region.pauseBetweenRepeats = random.bool() ? 0 : random.double(in: 0...0.4)
            region.pauseAfter = random.bool() ? 0 : random.double(in: 0...0.3)
            engine.setLoopRegion(region)
            model.didSetRegion(region)
        case .clearLoop:
            engine.setLoopRegion(nil)
            model.didSetRegion(nil)
        case .rate:
            let values: [Float] = [1, 1, 0.5, 2, 1.25, 0.25, 0.1, 3, .nan, 0.8]
            engine.rate = values[random.index(values.count)]
        case .balance:
            engine.balance = [Float(-1), -0.4, 0, 0.7, 5, .nan][random.index(6)]
        case .volume:
            engine.volume = [Float(0), 0.3, 1, -1, 2, .nan][random.index(6)]
        case .equalizer:
            var settings = EqualizerSettings(isEnabled: random.bool(), preamp: [Float(0), -6, 20, .nan][random.index(4)])
            if random.bool() { settings.select(EqualizerPreset.all[random.index(EqualizerPreset.all.count)]) }
            if random.bool() { settings.gains[random.index(settings.gains.count)] = [Float.nan, .infinity, -40, 7][random.index(4)] }
            if random.bool() { settings.gains = Array(settings.gains.prefix(random.index(10))) }
            engine.apply(settings)
        case .stop:
            engine.stop()
            model.didStop()
        case .configurationChange:
            NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine.graph.engine)
        case .render:
            guard engine.isPlaying else { return }
            #expect(engine.graph.isRunning, "playing implies audio I/O is running")
            let audio = try await engine.render(seconds: random.double(in: 0.02...0.4))
            model.stats.renderedSeconds += Double(audio.channels[0].count) / engine.graph.engine.manualRenderingFormat.sampleRate
        }
    }

    // MARK: Real-time soak

    /// Rapid operations on the real output (muted), including simulated device changes. 5 s by default
    /// to keep everyday runs fast; `SMP_SOAK_SECONDS=20 swift test --filter realTimeSoak` for a longer soak.
    @Test(.enabled(if: TestAudio.realTimeTestsEnabled), .timeLimit(.minutes(1)))
    func realTimeSoak() async throws {
        let engine = AudioEngine()
        engine.volume = 0
        let model = FuzzModel(engine: engine, files: files)
        engine.delegate = model
        var random = SplitMix64(seed: 42)
        let seconds = ProcessInfo.processInfo.environment["SMP_SOAK_SECONDS"].flatMap(Int.init) ?? 5
        let end = ContinuousClock.now + .seconds(seconds)
        var step = 0
        while ContinuousClock.now < end, model.issues == 0 {
            step += 1
            var operation = randomOperation(&random)
            if case .render = operation { operation = .seek } // real time renders by itself
            if case .configurationChange = operation, !random.bool() { operation = .play }
            try await perform(operation, on: engine, model: model, random: &random)
            if engine.isPlaying { engine.volume = 0 } // keep it silent whatever the fuzz set
            model.checkInvariants("soak step \(step) after \(operation)")
            try await Task.sleep(for: .milliseconds(Int(random.double(in: 10...80))))
        }
        engine.stop()
        #expect(model.failures == 0)
        #expect(step > seconds * 5) // ~20 steps/s when idle; fewer on a busy machine
    }
}

/// Tracks what the engine should be doing and validates state and callbacks against it.
@MainActor
final class FuzzModel: AudioOutputDelegate {
    let engine: AudioEngine
    let files: [AudioEngineFuzzTests.Audio]
    private(set) var loaded: AudioEngineFuzzTests.Audio?
    var next: AudioEngineFuzzTests.Audio?
    private(set) var region: LoopRegion?
    private(set) var issues = 0
    private(set) var events = 0
    private(set) var failures = 0
    var stats = Stats()
    private var random = SplitMix64(seed: 7)

    struct Stats {
        var steps = 0
        var renderedSeconds = 0.0
        var itemEnds = 0
        var gaplessStarts = 0
        var loopEnds = 0
        var reentrantLoads = 0
    }

    init(engine: AudioEngine, files: [AudioEngineFuzzTests.Audio]) {
        self.engine = engine
        self.files = files
    }

    func didLoad(_ audio: AudioEngineFuzzTests.Audio) {
        loaded = audio
        next = nil
        region = nil
    }

    func didStop() {
        loaded = nil
        next = nil
        region = nil
    }

    /// Mirrors the engine's acceptance rule: ignored with nothing loaded or for an empty/inverted range.
    func didSetRegion(_ newRegion: LoopRegion?) {
        guard loaded != nil else { return }
        guard let newRegion else { return region = nil }
        if newRegion.start.isFinite, newRegion.end.isFinite, newRegion.end > newRegion.start { region = newRegion }
    }

    func checkInvariants(_ context: @autoclosure () -> String) {
        let time = engine.currentTime, duration = engine.duration
        check(time.isFinite && time >= 0 && time <= duration + 1e-6, "currentTime \(time) outside 0...\(duration)", context())
        check(duration == (loaded?.duration ?? 0), "duration \(duration) ≠ loaded \(loaded?.duration ?? 0)", context())
        check(!engine.isPlaying || engine.graph.isRunning, "playing without running audio I/O", context())
        check((engine.loopStatus != nil) == (region != nil), "loop status \(String(describing: engine.loopStatus)) vs region \(String(describing: region))", context())
        guard let status = engine.loopStatus, let region else { return }
        check(status.repeatNumber >= 1, "repeat number \(status.repeatNumber)", context())
        if let count = region.repeatCount { check(status.repeatNumber <= max(1, count), "repeat \(status.repeatNumber) of \(count)", context()) }
        if let remaining = status.pauseRemaining { check(remaining.isFinite && remaining >= 0, "pause remaining \(remaining)", context()) }
        let (start, end) = bounds(of: region, duration: duration)
        if status.isLeadIn {
            check(status.repeatNumber == 1 && status.pauseRemaining == nil, "lead-in status \(status)", context())
            check(time < start + 1e-3, "lead-in at \(time) after the start \(start)", context())
        } else {
            check(time >= start - 1e-3 && time <= end + 1e-3, "loop position \(time) outside \(start)...\(end)", context())
        }
    }

    /// The region as the engine applies it: clamped to the item, at least 0.1 s long.
    private func bounds(of region: LoopRegion, duration: TimeInterval) -> (TimeInterval, TimeInterval) {
        let start = min(max(0, region.start), duration)
        return (start, min(max(region.end, start + LoopSchedule.Plan.minimumDuration), duration))
    }

    private func check(_ condition: Bool, _ message: @autoclosure () -> String, _ context: String) {
        guard !condition else { return }
        issues += 1
        Issue.record("\(message()) — \(context)")
    }

    // MARK: AudioOutputDelegate

    func audioOutputDidFinishItem(startedNext: Bool) {
        events += 1
        check(region == nil, "item finished while a loop region is set", "finish callback")
        if startedNext {
            stats.gaplessStarts += 1
            check(next != nil && next?.sampleRate == loaded?.sampleRate, "gapless start without a compatible next item", "finish callback")
            loaded = next
            next = nil
            check(engine.duration == (loaded?.duration ?? -1), "after a gapless start the duration is the next item's", "finish callback")
        } else {
            stats.itemEnds += 1
            check(!engine.isPlaying && engine.currentTime == engine.duration, "finished but playing or not at the end", "finish callback")
            // Behave like the controller sometimes: load and play another item from inside the callback.
            if random.bool(), let audio = files.randomElement(using: &random) {
                try? engine.load(audio.url, at: 0)
                didLoad(audio)
                stats.reentrantLoads += 1
                try? engine.play()
            }
        }
    }

    func audioOutputDidFinishLoopRegion() {
        events += 1
        stats.loopEnds += 1
        guard let region else { return check(false, "loop finished without a region", "loop callback") }
        let (_, end) = bounds(of: region, duration: engine.duration)
        check(!engine.isPlaying, "loop finished but still playing", "loop callback")
        check(abs(engine.currentTime - end) < 1e-3, "loop finished at \(engine.currentTime), not at its end \(end)", "loop callback")
    }

    func audioOutputDidFail(_ error: any Error) {
        failures += 1
    }

    func audioOutputDeviceDidChange() {}
}

/// Deterministic random numbers (SplitMix64) so failures reproduce by seed.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func index(_ count: Int) -> Int { Int(next() % UInt64(max(1, count))) }
    mutating func bool() -> Bool { next() & 1 == 0 }
    mutating func double(in range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &self) }

    /// Mostly inside the item, sometimes NaN, ±∞, negative or past the end.
    mutating func time(around duration: TimeInterval) -> TimeInterval {
        switch index(10) {
        case 0: return .nan
        case 1: return -double(in: 0...5)
        case 2: return duration + double(in: 0...5)
        case 3: return [.infinity, -.infinity][index(2)]
        default: return double(in: 0...max(0.001, duration))
        }
    }

    /// Valid, tiny, inverted, NaN or out-of-range regions with random counts and pauses.
    mutating func region(duration: TimeInterval) -> LoopRegion {
        if index(20) == 0 {   // absurd but finite values must clamp, not overflow
            return LoopRegion(start: -1e300, end: 1e300, repeatCount: Int.max, pauseBetweenRepeats: 1e300, pauseAfter: 1e300)
        }
        let start = double(in: -0.2...max(0.01, duration))
        let end: TimeInterval = switch index(6) {
        case 0: start - double(in: 0...0.5)               // inverted
        case 1: start + 0.001                              // tiny (extended to 0.1 s)
        case 2: .nan
        case 3: duration + double(in: 0...2)               // past the end
        default: start + double(in: 0.05...max(0.06, duration / 2))
        }
        let count: Int? = bool() ? nil : index(5) - 1      // includes 0 and -1
        return LoopRegion(start: start, end: end, repeatCount: count,
                          pauseBetweenRepeats: [0, 0, 0.05, 0.3, -1, .nan][index(6)],
                          pauseAfter: [0, 0, 0.1, .infinity][index(4)])
    }
}
