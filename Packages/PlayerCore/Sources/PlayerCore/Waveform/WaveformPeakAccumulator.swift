import Accelerate

/// Mixes decoded audio down to mono and reduces it to level-0 peaks, one bucket at a time, so a track of any
/// length streams through a buffer's worth of memory. Pure (no I/O): the decoder feeds it sample buffers,
/// interleaved (AVAssetReader) or one per channel (AVAudioFile).
struct WaveformPeakAccumulator {
    let bucketSize: Int
    /// Frames past this are ignored (decoder padding after the playable end); `nil` for no limit.
    let frameLimit: Int?
    /// Frames consumed so far.
    private(set) var frameCount = 0
    private(set) var minimums: [Int16] = []
    private(set) var maximums: [Int16] = []
    /// Scratch space for the mono mix of one buffer.
    private var mono: [Float] = []
    /// The start of a bucket that the next buffer completes.
    private var pending: [Float]
    private var pendingCount = 0

    init(bucketSize: Int, frameLimit: Int? = nil) {
        self.bucketSize = max(1, bucketSize)
        self.frameLimit = frameLimit
        pending = [Float](repeating: 0, count: self.bucketSize)
        if let frameLimit {
            let buckets = (max(0, frameLimit) + self.bucketSize - 1) / self.bucketSize
            minimums.reserveCapacity(buckets)
            maximums.reserveCapacity(buckets)
        }
    }

    /// Frames covered by the complete buckets so far.
    var completeFrameCount: Int { minimums.count * bucketSize }

    /// Adds `frames` interleaved frames of `channels` channels (AVAssetReader's layout), mixed down to their average.
    mutating func append(interleaved samples: UnsafePointer<Float>, frames: Int, channels: Int) {
        let frames = take(frames, channels: channels)
        guard frames > 0 else { return }
        guard channels > 1 else {
            reduce(UnsafeBufferPointer(start: samples, count: frames))
            return
        }
        mixDown(frames: frames, channels: channels) { output, length in
            let stride = vDSP_Stride(channels)
            vDSP_vadd(samples, stride, samples + 1, stride, output, 1, length)
            for channel in 2..<channels {
                vDSP_vadd(samples + channel, stride, output, 1, output, 1, length)
            }
        }
    }

    /// Adds `frames` frames given as one buffer per channel (`AVAudioPCMBuffer.floatChannelData`, from the
    /// AVAudioFile fallback), mixed down to their average.
    mutating func append(deinterleaved channelData: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int, channels: Int) {
        let frames = take(frames, channels: channels)
        guard frames > 0 else { return }
        guard channels > 1 else {
            reduce(UnsafeBufferPointer(start: channelData[0], count: frames))
            return
        }
        mixDown(frames: frames, channels: channels) { output, length in
            vDSP_vadd(channelData[0], 1, channelData[1], 1, output, 1, length)
            for channel in 2..<channels {
                vDSP_vadd(channelData[channel], 1, output, 1, output, 1, length)
            }
        }
    }

    /// Counts up to `frames` new frames, stopping at ``frameLimit``; returns how many to use (0 for none).
    private mutating func take(_ frames: Int, channels: Int) -> Int {
        let frames = min(frames, (frameLimit ?? .max) - frameCount)
        guard frames > 0, channels > 0 else { return 0 }
        frameCount += frames
        return frames
    }

    /// Reduces the average of `channels` channels, which `sum` adds up into the scratch buffer it's given.
    private mutating func mixDown(frames: Int, channels: Int, sum: (UnsafeMutablePointer<Float>, vDSP_Length) -> Void) {
        if mono.count < frames {
            mono = [Float](repeating: 0, count: frames)
        }
        var mix = mono
        mono = [] // keep `mix` uniquely referenced while it's written
        mix.withUnsafeMutableBufferPointer { buffer in
            guard let output = buffer.baseAddress else { return }
            let length = vDSP_Length(frames)
            sum(output, length)
            var scale = 1 / Float(channels)
            vDSP_vsmul(output, 1, &scale, output, 1, length)
            reduce(UnsafeBufferPointer(start: output, count: frames))
        }
        mono = mix
    }

    /// Closes the last, partly filled bucket.
    mutating func finish() {
        guard pendingCount > 0 else { return }
        let count = pendingCount
        pendingCount = 0
        pending.withUnsafeBufferPointer { appendBucket($0.baseAddress!, count: count) }
    }

    private mutating func reduce(_ samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress else { return }
        var offset = 0
        if pendingCount > 0 {
            let taken = min(bucketSize - pendingCount, samples.count)
            let start = pendingCount
            pending.withUnsafeMutableBufferPointer { $0.baseAddress!.advanced(by: start).update(from: base, count: taken) }
            pendingCount += taken
            offset = taken
            if pendingCount == bucketSize {
                pendingCount = 0
                pending.withUnsafeBufferPointer { appendBucket($0.baseAddress!, count: bucketSize) }
            }
        }
        while samples.count - offset >= bucketSize {
            appendBucket(base + offset, count: bucketSize)
            offset += bucketSize
        }
        let rest = samples.count - offset
        if rest > 0 {
            pending.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: base + offset, count: rest) }
            pendingCount = rest
        }
    }

    private mutating func appendBucket(_ samples: UnsafePointer<Float>, count: Int) {
        var low: Float = 0
        var high: Float = 0
        vDSP_minv(samples, 1, &low, vDSP_Length(count))
        vDSP_maxv(samples, 1, &high, vDSP_Length(count))
        minimums.append(WaveformLevel.quantize(low))
        maximums.append(WaveformLevel.quantize(high))
    }
}
