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

    @Test(arguments: [1, 2, 3, 7, 8, 1_000, 51_680])
    func eachLevelCombinesPairsOfTheLevelBelow(count: Int) {
        let (minimums, maximums) = randomPeaks(count: count)
        let peaks = WaveformPeaks(sampleRate: 44_100, frameCount: count * 256, minimums: minimums, maximums: maximums)
        #expect(peaks.levels.last?.count == 1)
        for (fine, coarse) in zip(peaks.levels, peaks.levels.dropFirst()) {
            #expect(coarse.count == (fine.count + 1) / 2)
            #expect(coarse.framesPerBucket == 2 * fine.framesPerBucket)
            for bucket in 0..<coarse.count {
                let pair = (2 * bucket)..<min(2 * bucket + 2, fine.count)
                #expect(coarse.minimums[bucket] == fine.minimums[pair].min())
                #expect(coarse.maximums[bucket] == fine.maximums[pair].max())
            }
        }
        // The top is the extreme of the whole track.
        #expect(peaks.levels.last?.minimums[0] == peaks.levels[0].minimums.min())
        #expect(peaks.levels.last?.maximums[0] == peaks.levels[0].maximums.max())
    }

    @Test func levelCountAndSizes() {
        // A 5-minute 44.1 kHz track: 51,680 buckets → 17 levels, under 5 MB (about 400 KB).
        let (minimums, maximums) = randomPeaks(count: 51_680)
        let peaks = WaveformPeaks(sampleRate: 44_100, frameCount: 13_230_000, minimums: minimums, maximums: maximums)
        #expect(peaks.levels.count == 17)
        #expect(peaks.levels.map(\.framesPerBucket) == (0..<17).map { 256 << $0 })
        #expect(peaks.duration == 300)
        #expect(peaks.byteCount < 420_000)
    }

    @Test func emptyPeaksHaveOneEmptyLevel() {
        let peaks = WaveformPeaks(sampleRate: 44_100, frameCount: 0, minimums: [], maximums: [])
        #expect(peaks.levels.count == 1)
        #expect(peaks.levels[0].count == 0)
        #expect(peaks.levels[0].peak(in: 0..<10) == .zero)
        #expect(peaks.duration == 0)
    }

    @Test func publicInitializerSanitizesInput() {
        let peaks = WaveformPeaks(sampleRate: .nan, frameCount: -5, bucketSize: 0, minimums: [-2, .nan, -0.5], maximums: [2, 0.25])
        #expect(peaks.sampleRate == 0 && peaks.frameCount == 0 && peaks.bucketSize == 1)
        #expect(peaks.levels[0].count == 2, "the longer array is cut to the shorter")
        #expect(peaks.levels[0][0] == WaveformPeak(min: -1, max: 1), "clipped to full scale")
        #expect(peaks.levels[0][1] == WaveformPeak(min: 0, max: Float(WaveformLevel.quantize(0.25)) / 32767), "NaN becomes 0")
    }

    @Test func quantization() {
        #expect(WaveformLevel.quantize(0) == 0)
        #expect(WaveformLevel.quantize(1) == 32767)
        #expect(WaveformLevel.quantize(-1) == -32767)
        #expect(WaveformLevel.quantize(0.5) == 16384)
        #expect(WaveformLevel.quantize(7) == 32767)
        #expect(WaveformLevel.quantize(-.infinity) == -32767)
        #expect(WaveformLevel.quantize(.nan) == 0)
    }

    @Test func peakOfARangeOfBuckets() {
        let peaks = WaveformPeaks(sampleRate: 1_000, frameCount: 1_024, minimums: [-0.1, -0.5, -0.2, 0], maximums: [0.1, 0.2, 0.9, 0])
        let level = peaks.levels[0]
        #expect(level.peak(in: 1..<3) == WaveformPeak(min: level[1].min, max: level[2].max))
        #expect(level.peak(in: 3..<99) == level[3], "clamped to the level")
        #expect(level.peak(in: 2..<2) == .zero)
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

    @Test(arguments: [1, 3, 4, 5, 64])
    func bucketsDontDependOnBufferBoundaries(chunk: Int) {
        let samples: [Float] = [0.1, -0.2, 0.3, 0, 0.5, 0.5, -1, 0.25, 0.75, -0.75]
        let accumulator = accumulate(samples, chunk: chunk)
        #expect(accumulator.frameCount == 10)
        #expect(accumulator.minimums == [-0.2, -1, -0.75].map(WaveformLevel.quantize))
        #expect(accumulator.maximums == [0.3, 0.5, 0.75].map(WaveformLevel.quantize))
    }

    @Test func interleavedChannelsAreAveraged() {
        // Frames: (1, -1), (0.5, 0.5), (0.2, 0), (-0.4, -0.2) in 3 channels with a third channel of 0.3.
        let samples: [Float] = [1, -1, 0.3, 0.5, 0.5, 0.3, 0.2, 0, 0.3, -0.4, -0.2, 0.3]
        let accumulator = accumulate(samples, channels: 3, chunk: 3)
        let mix: [Float] = [0.1, 1.3 / 3, 0.5 / 3, -0.1]
        #expect(accumulator.minimums == [WaveformLevel.quantize(mix.min()!)])
        #expect(accumulator.maximums == [WaveformLevel.quantize(mix.max()!)])
    }

    @Test func framesPastTheLimitAreIgnored() {
        let samples: [Float] = [0.1, 0.1, 0.1, 0.1, 0.2, 0.2, 0.9, 0.9]
        let accumulator = accumulate(samples, chunk: 3, frameLimit: 6)
        #expect(accumulator.frameCount == 6)
        #expect(accumulator.maximums == [0.1, 0.2].map(WaveformLevel.quantize))
    }

    @Test func nonFiniteSamplesNeverTrap() {
        let accumulator = accumulate([.nan, .nan, .nan, .nan, .infinity, -.infinity, 0, 0], chunk: 8)
        #expect(accumulator.minimums.count == 2)
        #expect(accumulator.minimums[1] == -32767 && accumulator.maximums[1] == 32767)
    }
}
