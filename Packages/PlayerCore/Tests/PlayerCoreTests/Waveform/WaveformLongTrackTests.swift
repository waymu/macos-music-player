import Foundation
import Testing
@testable import PlayerCore

/// Long tracks get coarser level-0 buckets (at most ``WaveformPeaks/maximumBucketCount``): the decoders apply the
/// rule, and the cache still finds such entries without reading the audio file's header.
@Suite("Waveform long tracks")
struct WaveformLongTrackTests {
    private let stamp = FileStamp(size: 4_000_000, modifiedAt: Date(timeIntervalSince1970: 1_700_000_000))

    private func peaks(buckets: Int, bucketSize: Int) -> WaveformPeaks {
        let maximums = (0..<buckets).map { Float($0 % 100) / 100 }
        return WaveformPeaks(sampleRate: 44_100, frameCount: buckets * bucketSize - 7, bucketSize: bucketSize,
                             minimums: maximums.map { -$0 }, maximums: maximums)
    }

    @Test func pyramidMultiples() {
        for (stored, base) in [(256, 256), (512, 256), (1_024, 256), (1 << 30, 256), (6, 3), (12, 3)] {
            #expect(WaveformCacheFile.isPyramidMultiple(stored, of: base), "\(stored) of \(base)")
        }
        for (stored, base) in [(768, 256), (128, 256), (0, 256), (256, 0), (-512, 256), (9, 3), (300, 256)] {
            #expect(!WaveformCacheFile.isPyramidMultiple(stored, of: base), "\(stored) of \(base)")
        }
    }

    @Test func anEntryWithDoubledBucketsHitsForItsBase() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let track = folder.file("long.m4a")
        let doubled = peaks(buckets: 3_000, bucketSize: 1_024)
        cache.store(doubled, for: track, stamp: stamp)
        // Any base it's a power-of-two multiple of: 256 × 4, 512 × 2, 1,024 × 1.
        for base in [256, 512, 1_024] {
            #expect(cache.peaks(for: track, stamp: stamp, bucketSize: base) == doubled, "base \(base)")
        }
        // An analyzer with another base misses, and the entry stays (the next store replaces it).
        for base in [2_048, 300, 384, 1_000] {
            #expect(cache.peaks(for: track, stamp: stamp, bucketSize: base) == nil, "base \(base)")
        }
        #expect(FileManager.default.fileExists(atPath: cache.entryURL(for: track).path))
    }

    // MARK: With the analyzer (a lowered maximum, so a short file exercises the rule)

    @Test(arguments: [false, true])
    func decodingDoublesTheBucketSize(withAudioFile: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // 10,000 frames: 40 buckets of 256 frames, more than the maximum of 10, so 1,024 frames (10 buckets).
        let url = try await WaveformTestAudio.write(to: folder.file("tone.caf"), channels: 2, frames: 10_000) { channel, frame in
            Float(sin(Double(frame) * 0.07)) * Float(frame) / 10_000 * (channel == 0 ? 1 : 0.5)
        }
        let base = try await WaveformAnalyzer.testing().waveform(for: url)
        let partials = Recorder<WaveformPeaks>()
        let capped = try await WaveformAnalyzer.testing(maximumBucketCount: 10, alwaysUsesAudioFile: withAudioFile)
            .analyze(url) { peaks, _ in partials.record(peaks) }
        #expect(capped.bucketSize == 1_024 && capped.levels[0].count == 10)
        #expect(capped.frameCount == 10_000 && capped.sampleRate == 44_100)
        // The same values as the full-resolution pyramid's level 2 (min/max of the same quantized samples).
        #expect(capped.levels[0] == base.levels[2])
        #expect(capped.levels.count == base.levels.count - 2)
        for partial in partials.values {
            #expect(partial.bucketSize == 1_024 && partial.frameCount == partial.levels[0].count * 1_024)
        }
    }

    @Test func doubledEntriesAreServedFromTheCache() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let url = try await WaveformTestAudio.write(to: folder.file("tone.caf"), frames: 10_000,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        let buffers = Recorder<Int>()
        var capped = WaveformAnalyzer.testing(cache: cache, maximumBucketCount: 10)
        capped.afterEachBuffer = { buffers.record($0) }
        let decoded = try await capped.waveform(for: url)
        #expect(decoded.bucketSize == 1_024)
        let decodedBuffers = buffers.values.count
        #expect(decodedBuffers > 0)

        // A hit: no decoding, no partial updates, and the stored 1,024-frame buckets.
        let updates = try await collect(capped.updates(for: url))
        #expect(updates.count == 1 && updates[0].isComplete && updates[0].peaks == decoded)
        #expect(buffers.values.count == decodedBuffers, "not decoded again")
        // An analyzer with the default maximum and the same base hits it too: it can't know the track's length
        // without opening the audio file, and any power-of-two multiple of its base is a valid pyramid.
        var standard = WaveformAnalyzer.testing(cache: cache)
        standard.afterEachBuffer = { buffers.record($0) }
        #expect(try await standard.waveform(for: url) == decoded)
        #expect(buffers.values.count == decodedBuffers)
        // Another base misses and decodes (and replaces the entry).
        var other = WaveformAnalyzer.testing(cache: cache, bucketSize: 300)
        other.afterEachBuffer = { buffers.record($0) }
        let redecoded = try await other.waveform(for: url)
        #expect(redecoded.bucketSize == 300 && redecoded.levels[0].count == 34)
        #expect(buffers.values.count > decodedBuffers)
    }
}
