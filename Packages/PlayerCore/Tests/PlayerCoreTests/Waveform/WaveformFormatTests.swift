import AVFoundation
import Foundation
import Testing
@testable import PlayerCore

/// Real-format files made by `scripts/make-waveform-fixtures.sh` (ffmpeg): the same 5-minute 44.1 kHz stereo song
/// as MP3, M4A, FLAC, Ogg Vorbis and Opus. Override the location with `SMP_WAVEFORM_FIXTURES`; tests that need them
/// are skipped when they're absent.
enum WaveformFixtures {
    static let root = URL(
        fileURLWithPath: ProcessInfo.processInfo.environment["SMP_WAVEFORM_FIXTURES"] ?? "/private/tmp/SimpleMusicPlayerWaveformFixtures",
        isDirectory: true
    )

    static var isAvailable: Bool {
        ["five.mp3", "five.ogg", "five.opus"].allSatisfy { FileManager.default.fileExists(atPath: root.appending(path: $0).path) }
    }
}

/// Every type the library picks up gets a waveform aligned with what the engine plays, through AVAssetReader and
/// through the AVAudioFile fallback (used when the reader can't read a file; forced here with the test hook).
/// AVAssetReader reads all of them on macOS 26; it fails only on Ogg FLAC, which the engine can't play either.
@Suite("Waveform formats and the AVAudioFile fallback")
struct WaveformFormatTests {
    /// Types AVAudioFile writes (by extension), so the test makes them.
    static let synthesized: [String: WaveformTestAudio.Format] = [
        "aac": .aac, "aif": .int16AIFF, "aifc": .int16AIFF, "aiff": .int16AIFF, "caf": .floatCAF, "flac": .flac,
        "m4a": .aac, "m4b": .aac, "wav": .int16WAV,
    ]
    /// Types only the fixtures have: the fixture file for each (an `.oga` is an Ogg Vorbis file renamed).
    static let fromFixtures: [String: String] = ["mp3": "five.mp3", "oga": "five.ogg", "ogg": "five.ogg", "opus": "five.opus"]

    /// One normalized LSB of the Int16 peaks, plus float rounding.
    private let lsb: Float = 1.5 / 32767

    @Test func everyLibraryTypeIsCovered() {
        #expect(Set(Self.synthesized.keys).union(Self.fromFixtures.keys) == AudioFileTypes.defaultExtensions)
    }

    /// Decodes `url` with AVAssetReader and with the AVAudioFile fallback.
    private func bothWays(_ url: URL) async throws -> (reader: WaveformPeaks, audioFile: WaveformPeaks, engineLength: Int) {
        let reader = try await WaveformAnalyzer.testing().waveform(for: url)
        let audioFile = try await WaveformAnalyzer.testing(alwaysUsesAudioFile: true).waveform(for: url)
        return (reader, audioFile, Int(try AVAudioFile(forReading: url).length))
    }

    @Test(arguments: synthesized.keys.sorted())
    func synthesizedTypes(fileExtension: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let format = try #require(Self.synthesized[fileExtension])
        // A fading 441 Hz tone with a loud burst at 0.5 s, in stereo.
        let url = try await WaveformTestAudio.write(to: folder.file("tone.\(fileExtension)"), format: format, channels: 2, frames: 44_100) { channel, frame in
            let burst: Float = (22_050..<22_562).contains(frame) ? 0.9 : 0.4 * Float(frame) / 44_100
            return burst * Float(sin(2 * Double.pi * 441 * Double(frame) / 44_100)) * (channel == 0 ? 1 : 0.8)
        }
        let (reader, audioFile, engineLength) = try await bothWays(url)
        #expect(reader.frameCount == engineLength && audioFile.frameCount == engineLength)
        #expect(reader.sampleRate == 44_100 && audioFile.sampleRate == 44_100)
        #expect(reader.levels[0].count == audioFile.levels[0].count)
        // Both decode with the system's codecs and mix down alike: the same peaks, give or take an LSB.
        for bucket in 0..<min(reader.levels[0].count, audioFile.levels[0].count) {
            let (a, b) = (reader.levels[0][bucket], audioFile.levels[0][bucket])
            #expect(abs(a.min - b.min) <= lsb && abs(a.max - b.max) <= lsb, "bucket \(bucket): \(a) vs \(b)")
        }
        // Lossless files keep the burst where it was written. (AAC rings after it; the existing alignment test
        // covers AAC with a burst in silence.)
        if format != .aac {
            let level = audioFile.levels[0]
            let loudest = try #require(level.maximums.indices.max { level.maximums[$0] < level.maximums[$1] })
            #expect((86...88).contains(loudest), "the burst at frame 22,050 → bucket 86–87, got \(loudest)")
        }
    }

    @Test(.enabled(if: WaveformFixtures.isAvailable), arguments: fromFixtures.keys.sorted())
    func fixtureTypes(fileExtension: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let fixture = WaveformFixtures.root.appending(path: try #require(Self.fromFixtures[fileExtension]))
        let url = folder.file("five.\(fileExtension)")
        try FileManager.default.copyItem(at: fixture, to: url)
        let (reader, audioFile, engineLength) = try await bothWays(url)
        // The same peaks either way, bucket for bucket: aligned with the frames the engine plays. (Ogg Vorbis
        // always decodes with AVAudioFile: AVAssetReader starts it 128 frames late.)
        #expect(reader == audioFile)
        #expect(abs(reader.duration - 300) < 0.1)
        if fileExtension == "ogg" || fileExtension == "oga" {
            // AVAudioFile's length is an estimate for Ogg: its reads end a little short of it.
            #expect(reader.frameCount <= engineLength && engineLength - reader.frameCount <= Int(reader.sampleRate / 10))
        } else {
            #expect(reader.frameCount == engineLength, "bounded by the engine's length (MP3 padding)")
        }
    }

    // MARK: The fallback's progress, cancellation and failures

    @Test func theFallbackDeliversGrowingPartials() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 200_000,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        let partials = Recorder<(WaveformPeaks, Double)>()
        let complete = try await WaveformAnalyzer.testing(alwaysUsesAudioFile: true).analyze(url) { partials.record(($0, $1)) }
        #expect(complete.frameCount == 200_000)
        let recorded = partials.values
        #expect(recorded.count >= 6, "a partial after each 32,768-frame chunk")
        var previous = 0
        for (partial, fraction) in recorded {
            #expect(partial.frameCount > previous && partial.frameCount == partial.levels[0].count * 256)
            #expect(Array(complete.levels[0].maximums.prefix(partial.levels[0].count)) == partial.levels[0].maximums)
            #expect(abs(fraction - Double(partial.frameCount) / 200_000) < 0.01)
            previous = partial.frameCount
        }
    }

    @Test func cancellingStopsTheFallbackWithinAChunk() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 1_000_000) { _, frame in Float(frame % 100) / 100 }
        let gate = DecodeGate()
        var analyzer = WaveformAnalyzer.testing(cache: cache, alwaysUsesAudioFile: true)
        analyzer.afterEachBuffer = { gate.hook($0) }
        let task = Task { [analyzer] in try await analyzer.waveform(for: url) }
        await gate.waitUntilHeld()
        task.cancel()
        gate.open()
        await #expect(throws: WaveformError.cancelled) { try await task.value }
        #expect(gate.callsAfterOpening.load(ordering: .sequentiallyConsistent) == 0, "stops before the next chunk")
        #expect(!FileManager.default.fileExists(atPath: cache.entryURL(for: url).path), "nothing cached")
    }

    @Test func filesTheEngineCantOpenKeepTheReadersError() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try Data("not audio at all".utf8).write(to: folder.file("text.mp3"))
        let empty = try await WaveformTestAudio.write(to: folder.file("empty.wav"), format: .int16WAV, frames: 0) { _, _ in 0 }
        for url in [folder.file("text.mp3"), empty] {
            for forced in [false, true] {
                await #expect(throws: WaveformError.self, "\(url.lastPathComponent)") {
                    try await WaveformAnalyzer.testing(alwaysUsesAudioFile: forced).waveform(for: url)
                }
            }
        }
    }
}
