import AVFoundation

/// Decodes a track with `AVAssetReader` and reduces it to peaks. Every call here blocks: it runs only on the
/// analyzer's analysis queue (``DispatchQueue/perform(_:)``), never on Swift's cooperative pool.
struct WaveformDecoder {
    /// Frames per level-0 bucket, doubled for tracks that would have more than ``maximumBucketCount`` buckets.
    let bucketSize: Int
    let maximumBucketCount: Int
    /// Minimum time between partial results.
    let partialInterval: Duration
    /// Time from the first decoded buffer to the first partial result.
    let firstPartialDelay: Duration
    let cancellation: WaveformCancellation
    /// Test hook, called after each decoded sample buffer with the frames consumed so far.
    let afterEachBuffer: (@Sendable (Int) -> Void)?

    /// Output: interleaved native-endian Float32 at the file's own sample rate and channel count.
    private static var outputSettings: [String: Any] { [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false,
    ] }

    /// The peaks of `track`'s mono mix. `onPartial` gets the peaks decoded so far (and the estimated fraction
    /// done): the first time ``firstPartialDelay`` after the first decoded buffer, then at most every
    /// ``partialInterval``.
    func decode(
        _ track: AVAssetTrack, of asset: AVURLAsset, onPartial: ((WaveformPeaks, Double) -> Void)?
    ) throws(WaveformError) -> WaveformPeaks {
        guard !cancellation.isCancelled else { throw .cancelled }
        // The playback engine plays `AVAudioFile` frames. Its length bounds the result, because AVAssetReader can
        // add decoder padding at the end (a few thousand frames for FLAC, sometimes 529 for MP3).
        let playable = try? AVAudioFile(forReading: asset.url) // blocking-ok: analysis queue; reads the header
        let name = asset.url.lastPathComponent
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset) // blocking-ok: analysis queue
        } catch {
            Log.waveform.error("Can't read \(name, privacy: .public): \(error, privacy: .public)")
            throw WaveformError.from(avFoundation: error)
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: Self.outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw .unsupportedFormat }
        reader.add(output)
        guard reader.startReading() else { // blocking-ok: analysis queue
            Log.waveform.error("Can't start reading \(name, privacy: .public): \(String(describing: reader.error), privacy: .public)")
            throw WaveformError.from(avFoundation: reader.error)
        }

        var accumulator: WaveformPeakAccumulator?
        var sampleRate: Double = 0
        var expectedFrames: Int?
        var partials = WaveformPartialSender(firstDelay: firstPartialDelay, interval: partialInterval, onPartial: onPartial)
        // copyNextSampleBuffer waits for CoreMedia to read and decode.
        while !cancellation.isCancelled, let buffer = output.copyNextSampleBuffer() { // blocking-ok: analysis queue
            guard let format = CMSampleBufferGetFormatDescription(buffer),
                  let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                  description.mSampleRate > 0
            else { continue }
            if accumulator == nil {
                sampleRate = description.mSampleRate
                let length = playable.flatMap { $0.processingFormat.sampleRate == sampleRate ? Int($0.length) : nil }
                expectedFrames = length.flatMap { $0 > 0 ? $0 : nil }
                accumulator = WaveformPeakAccumulator(
                    bucketSize: levelZeroBucketSize(forFrameCount: expectedFrames), frameLimit: expectedFrames
                )
            }
            let mapped = Self.withSamples(of: buffer) { samples, frames, channels in
                accumulator?.append(interleaved: samples, frames: frames, channels: channels)
            }
            guard mapped, let accumulator else {
                // Skipping it would shift the rest of the waveform in time.
                reader.cancelReading()
                Log.waveform.error("Can't access decoded samples of \(name, privacy: .public)")
                throw .unreadableFile
            }
            partials.bufferDecoded(accumulator, sampleRate: sampleRate, expectedFrames: expectedFrames)
            afterEachBuffer?(accumulator.frameCount)
        }
        if cancellation.isCancelled {
            reader.cancelReading()
            throw .cancelled
        }
        guard reader.status == .completed else {
            Log.waveform.error("Decoding \(name, privacy: .public) failed: \(String(describing: reader.error), privacy: .public)")
            throw WaveformError.from(avFoundation: reader.error).replacingUnsupported(with: .unreadableFile)
        }
        guard var accumulator, accumulator.frameCount > 0 else { throw .unreadableFile }
        accumulator.finish()
        return Self.peaks(of: accumulator, sampleRate: sampleRate, frameCount: accumulator.frameCount)
    }

    /// The level-0 bucket size for a track of `frameCount` frames (base size when unknown).
    func levelZeroBucketSize(forFrameCount frameCount: Int?) -> Int {
        WaveformPeaks.bucketSize(forFrameCount: frameCount ?? 0, base: bucketSize, maximumBuckets: maximumBucketCount)
    }

    static func peaks(of accumulator: WaveformPeakAccumulator, sampleRate: Double, frameCount: Int) -> WaveformPeaks {
        WaveformPeaks(
            sampleRate: sampleRate, frameCount: frameCount, bucketSize: accumulator.bucketSize,
            quantizedMinimums: accumulator.minimums, quantizedMaximums: accumulator.maximums
        )
    }

    /// Calls `body` with the buffer's interleaved samples (contiguous, retained for the call), frames and channels;
    /// `false` if they can't be accessed.
    private static func withSamples(of buffer: CMSampleBuffer, _ body: (UnsafePointer<Float>, Int, Int) -> Void) -> Bool {
        var list = AudioBufferList()
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: nil, bufferListOut: &list, bufferListSize: MemoryLayout<AudioBufferList>.size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block
        )
        guard status == noErr, list.mNumberBuffers == 1, let data = list.mBuffers.mData else { return false }
        let channels = max(1, Int(list.mBuffers.mNumberChannels))
        let frames = min(CMSampleBufferGetNumSamples(buffer), Int(list.mBuffers.mDataByteSize) / (channels * MemoryLayout<Float>.size))
        withExtendedLifetime(block) {
            body(data.assumingMemoryBound(to: Float.self), frames, channels)
        }
        return true
    }
}

/// Sends a decoder's partial results: the first `firstDelay` after the first decoded buffer, then at most every
/// `interval`. The first comes soon (30 ms by default) because the editor's first paint has a 150 ms budget that
/// also has to cover opening the file, yet not on the very first buffer, which may hold only a few milliseconds of
/// audio.
struct WaveformPartialSender {
    let firstDelay: Duration
    let interval: Duration
    let onPartial: ((WaveformPeaks, Double) -> Void)?
    private let clock = ContinuousClock()
    private var next: ContinuousClock.Instant?

    init(firstDelay: Duration, interval: Duration, onPartial: ((WaveformPeaks, Double) -> Void)?) {
        self.firstDelay = firstDelay
        self.interval = interval
        self.onPartial = onPartial
    }

    /// Call after each decoded buffer: sends the complete buckets so far if a partial is due (and there's one).
    mutating func bufferDecoded(_ accumulator: WaveformPeakAccumulator, sampleRate: Double, expectedFrames: Int?) {
        guard let onPartial else { return }
        let now = clock.now
        let due = next ?? now + firstDelay
        next = due
        guard now >= due, accumulator.minimums.count > 0 else { return }
        let fraction = expectedFrames.map { min(1, Double(accumulator.frameCount) / Double($0)) } ?? 0
        onPartial(WaveformDecoder.peaks(of: accumulator, sampleRate: sampleRate, frameCount: accumulator.completeFrameCount), fraction)
        next = clock.now + interval
    }
}

private extension WaveformError {
    /// A read that started and then failed is a damaged file, whatever AVFoundation calls it.
    func replacingUnsupported(with replacement: WaveformError) -> WaveformError {
        self == .unsupportedFormat ? replacement : self
    }
}
