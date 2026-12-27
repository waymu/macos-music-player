import Foundation
import Testing
@testable import PlayerCore

/// The peak pyramid and the mixdown/bucketing behind it, without decoding.
@Suite("WaveformPeaks")
struct WaveformPeaksTests {
    /// Deterministic pseudo-random level-0 peaks (min ≤ max).
    private func randomPeaks(count: Int, seed: UInt64 = 42) -> (minimums: [Float], maximums: [Float]) {
        var state = seed
        func next() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(state >> 40) / Float(1 << 24) * 2 - 1
        }
        var minimums: [Float] = []
        var maximums: [Float] = []
        for _ in 0..<count {
            let (a, b) = (next(), next())
            minimums.append(min(a, b))
            maximums.append(max(a, b))
        }
        return (minimums, maximums)
    }

    // MARK: Long tracks: the bucket rule

    @Test func aThreeHourTrackStaysUnderFiveMegabytes() {
        let frames = 3 * 3_600 * 48_000
        let bucketSize = WaveformPeaks.bucketSize(forFrameCount: frames)
        let buckets = (frames + bucketSize - 1) / bucketSize
        #expect(buckets == 506_250)
        let silence = [Float](repeating: 0, count: buckets)
        let peaks = WaveformPeaks(sampleRate: 48_000, frameCount: frames, bucketSize: bucketSize, minimums: silence, maximums: silence)
        #expect(peaks.duration == 10_800)
        #expect(peaks.byteCount <= 5_000_000, "\(peaks.byteCount) bytes")
        // The worst case, a track right at the maximum, is still under 5 MB (4.8 MB).
        let full = [Float](repeating: 0, count: WaveformPeaks.maximumBucketCount)
        let largest = WaveformPeaks(sampleRate: 48_000, frameCount: 600_000 * 1_024, bucketSize: 1_024, minimums: full, maximums: full)
        #expect(largest.byteCount <= 5_000_000, "\(largest.byteCount) bytes")
    }

    // MARK: Accumulator

    private func accumulate(_ samples: [Float], channels: Int = 1, bucketSize: Int = 4, chunk: Int, frameLimit: Int? = nil) -> WaveformPeakAccumulator {
        var accumulator = WaveformPeakAccumulator(bucketSize: bucketSize, frameLimit: frameLimit)
        let frames = samples.count / channels
        samples.withUnsafeBufferPointer { buffer in
            var frame = 0
            while frame < frames {
                let count = min(chunk, frames - frame)
                accumulator.append(interleaved: buffer.baseAddress! + frame * channels, frames: count, channels: channels)
                frame += count
            }
        }
        accumulator.finish()
        return accumulator
    }

}
