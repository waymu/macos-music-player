import Darwin
import Foundation
import Testing
@testable import PlayerCore

/// Opt-in budgets from the loop-editor brief, on synthesized 44.1 kHz stereo tracks:
/// `SMP_PERF=1 swift test --filter WaveformPerformance` (add `-c release -Xswiftc -enable-testing` for release numbers).
/// Prints `PERF …` lines. Budgets: cold analysis of 5 minutes ≤ 1 s, from the cache ≤ 50 ms, peaks ≤ 5 MB.
@Suite("Waveform performance", .enabled(if: ProcessInfo.processInfo.environment["SMP_PERF"] == "1"), .serialized)
struct WaveformPerformanceTests {
    /// Music-like stereo, one 0.5 s period (every partial completes whole cycles in it, so it loops seamlessly):
    /// a few partials, different per channel, under a 120 bpm pulse.
    private static let music: [[Float]] = (0..<2).map { channel in
        (0..<22_050).map { frame in
            let t = Double(frame) / 44_100
            let beat = 0.55 + 0.45 * cos(2 * .pi * 2 * t)
            let tone = sin(2 * .pi * 110 * t) + 0.5 * sin(2 * .pi * (220 + Double(channel) * 4) * t) + 0.25 * sin(2 * .pi * 1_320 * t)
            return Float(0.4 * beat * tone)
        }
    }

    private static func measure<T>(_ label: String, _ work: () async throws -> T) async rethrows -> (T, Duration) {
        let start = ContinuousClock.now
        let value = try await work()
        let elapsed = ContinuousClock.now - start
        print("PERF \(label): \(elapsed.formatted(.units(allowed: [.seconds, .milliseconds], fractionalPart: .show(length: 1))))")
        return (value, elapsed)
    }

    /// Physical footprint, in bytes.
    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    @Test(arguments: [WaveformTestAudio.Format.aac, .flac, .int16WAV])
    func fiveMinutesColdAndCached(format: WaveformTestAudio.Format) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (url, _) = try await Self.measure("write 5 min \(format.fileExtension)") {
            try await WaveformTestAudio.write(to: folder.file("five.\(format.fileExtension)"), format: format, frames: 300 * 44_100,
                                              repeating: Self.music)
        }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let analyzer = WaveformAnalyzer(cache: cache)

        // Cold, as the editor loads it: progressively.
        let start = ContinuousClock.now
        var firstPartial: Duration?
        var partials = 0
        var complete: WaveformPeaks?
        for try await update in analyzer.updates(for: url) {
            switch update {
            case .partial:
                partials += 1
                firstPartial = firstPartial ?? ContinuousClock.now - start
            case .complete(let peaks):
                complete = peaks
            }
        }
        let cold = ContinuousClock.now - start
        let peaks = try #require(complete)
        let cacheSize = try #require(try cache.entryURL(for: url).resourceValues(forKeys: [.fileSizeKey]).fileSize)
        print("PERF 5 min \(format.fileExtension) cold: \(cold), first partial after \(firstPartial.map { "\($0)" } ?? "—"), \(partials) partials")
        print("PERF 5 min peaks: \(peaks.byteCount) bytes in memory (\(peaks.levels.count) levels), cache file \(cacheSize) bytes")

        let (cached, warm) = try await Self.measure("5 min \(format.fileExtension) from cache") { try await analyzer.waveform(for: url) }
        #expect(cached == peaks)
        #expect(peaks.duration == 300)
        #expect(peaks.byteCount <= 5_000_000)
        #expect(cold <= .seconds(1), "cold budget")
        #expect(warm <= .milliseconds(50), "cache budget")
    }

    @Test func anHourCold() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (url, _) = try await Self.measure("write 60 min m4a") {
            try await WaveformTestAudio.write(to: folder.file("hour.m4a"), format: .aac, frames: 3_600 * 44_100, repeating: Self.music)
        }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let baseline = Self.footprint()
        let samples = Recorder<Int>()
        var analyzer = WaveformAnalyzer(cache: cache)
        analyzer.afterEachBuffer = { frames in
            if frames % (44_100 * 30) < 8_192 { samples.record(Self.footprint()) } // about every 30 s of audio
        }
        let (peaks, _) = try await Self.measure("60 min m4a cold") { [analyzer] in try await analyzer.waveform(for: url) }
        let cacheSize = try #require(try cache.entryURL(for: url).resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let growth = (samples.values.max() ?? baseline) - baseline
        print("PERF 60 min peaks: \(peaks.byteCount) bytes in memory, cache file \(cacheSize) bytes")
        print("PERF 60 min footprint while decoding: at most +\(growth >> 10) KB over the baseline (\(samples.values.count) samples)")
        let (_, warm) = try await Self.measure("60 min m4a from cache") { try await WaveformAnalyzer(cache: cache).waveform(for: url) }
        #expect(peaks.duration == 3_600)
        #expect(peaks.byteCount <= 5_000_000)
        #expect(warm <= .milliseconds(250))
    }

    /// The real-format fixtures (`scripts/make-waveform-fixtures.sh`): the formats AVFoundation can't write (MP3,
    /// Vorbis, Opus) next to AAC and FLAC, and the 60-minute song. Skipped when the fixtures are absent.
    @Test(.enabled(if: WaveformFixtures.isAvailable), arguments: ["five.mp3", "five.m4a", "five.flac", "five.ogg", "five.opus", "sixty.m4a"])
    func fixtureColdAndCached(name: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = WaveformFixtures.root.appending(path: name)
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let (peaks, cold) = try await Self.measure("fixture \(name) cold") { try await WaveformAnalyzer(cache: cache).waveform(for: url) }
        let (cached, warm) = try await Self.measure("fixture \(name) from cache") { try await WaveformAnalyzer(cache: cache).waveform(for: url) }
        print("PERF fixture \(name): \(peaks.byteCount) bytes of peaks, \(peaks.levels[0].count) buckets of \(peaks.bucketSize) frames")
        #expect(cached == peaks)
        #expect(peaks.byteCount <= 5_000_000)
        if name.hasPrefix("five") {
            #expect(abs(peaks.duration - 300) < 0.1)
            #expect(cold <= .seconds(1), "cold budget")
            #expect(warm <= .milliseconds(50), "cache budget")
        }
    }
}
