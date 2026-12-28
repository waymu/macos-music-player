import Foundation
import Testing
@testable import PlayerCore

/// The peak pyramid and the mixdown/bucketing behind it, without decoding.
@Suite("WaveformPeaks")
struct WaveformPeaksTests {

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

}
