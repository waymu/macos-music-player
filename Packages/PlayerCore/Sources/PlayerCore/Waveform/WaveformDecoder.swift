import AVFoundation

/// Decodes a track and reduces it to peaks: with `AVAssetReader`, or with `AVAudioFile` (what the playback engine
/// reads) when the reader can't read the file. Every call here blocks: it runs only on the analyzer's analysis
/// queue (``DispatchQueue/perform(_:)``), never on Swift's cooperative pool.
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
    /// Test hook: decode with AVAudioFile whenever the engine could play the file, as if AVAssetReader couldn't.
    let alwaysUsesAudioFile: Bool
    /// The asset's duration, for sizing the buckets when the engine's frame count is unknown.
    var estimatedDuration: TimeInterval? = nil

    /// Output: interleaved native-endian Float32 at the file's own sample rate and channel count.
    private static var outputSettings: [String: Any] { [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false,
    ] }

    /// What AVAssetReader made of a track.
    private enum ReaderResult {
        case decoded(WaveformPeaks)
        /// It couldn't read the track at all (nothing was decoded, so nothing was sent to `onPartial`).
        case unreadable(WaveformError)
    }

    /// Formats decoded with AVAudioFile even though AVAssetReader reads them, because the reader's frames differ
    /// from the engine's: it starts Ogg Vorbis 128 frames (2.9 ms at 44.1 kHz) later than AVAudioFile does, which
    /// would draw every loop edge that much off. (Checked on macOS 26.0.2: MP3, AAC, FLAC and Opus files made by
    /// ffmpeg, and WAV, AIFF and CAF, give the same peaks both ways, and decode about as fast either way.)
    static let audioFileFormats: Set<AudioFormatID> = [vorbisFormatID]
    /// `'vorb'`, Ogg Vorbis (the SDK has no constant for it; this is what AVAudioFile reports).
    static let vorbisFormatID: AudioFormatID = 0x766F_7262

    /// The peaks of the mono mix of `asset`'s audio. `onPartial` gets the peaks decoded so far (and the estimated
    /// fraction done): the first time ``firstPartialDelay`` after the first decoded buffer, then at most every
    /// ``partialInterval``.
    ///
    /// Decodes `track` with AVAssetReader, except ``audioFileFormats``. If there's no track (loading the asset
    /// failed with `loadError`), or the reader fails before decoding anything, it decodes the file with AVAudioFile
    /// instead, as the engine reads it: a file the engine plays always gets a waveform. If the engine can't play it
    /// either, the reader's error is thrown. A read that fails after decoding started is a damaged file and isn't
    /// retried.
    ///
    /// Returns the peaks and how they were made, for the log ("decoded" or "decoded with AVAudioFile").
    func decode(
        _ track: AVAssetTrack?, of asset: AVURLAsset, loadError: WaveformError?, onPartial: ((WaveformPeaks, Double) -> Void)?
    ) throws(WaveformError) -> (WaveformPeaks, source: String) {
        guard !cancellation.isCancelled else { throw .cancelled }
        // The playback engine plays `AVAudioFile` frames. Its length bounds the result, because AVAssetReader can
        // add decoder padding at the end (a few thousand frames for FLAC, sometimes 529 for MP3).
        let playable = try? AVAudioFile(forReading: asset.url) // blocking-ok: analysis queue; reads the header
        // What the engine accepts (`AudioEngine` refuses a file without frames).
        let engineFile = playable.flatMap { file in
            file.length > 0 && file.processingFormat.sampleRate > 0 && file.processingFormat.channelCount > 0 ? file : nil
        }
        let name = asset.url.lastPathComponent
        if let engineFile, alwaysUsesAudioFile || Self.audioFileFormats.contains(engineFile.fileFormat.formatID) {
            return (try decode(engineFile, name: name, onPartial: onPartial), "decoded with AVAudioFile")
        }
        let failure: WaveformError
        if let track {
            switch try read(track, of: asset, playable: playable, onPartial: onPartial) {
            case .decoded(let peaks): return (peaks, "decoded")
            case .unreadable(let error): failure = error
            }
        } else {
            failure = loadError ?? .unsupportedFormat
        }
        guard let engineFile else { throw failure }
        Log.waveform.info("""
            AVAssetReader can't read \(name, privacy: .public) (\(String(describing: failure), privacy: .public)); \
            decoding it with AVAudioFile
            """)
        return (try decode(engineFile, name: name, onPartial: onPartial), "decoded with AVAudioFile")
    }

    /// Decodes `track` with AVAssetReader.
    private func read(
        _ track: AVAssetTrack, of asset: AVURLAsset, playable: AVAudioFile?, onPartial: ((WaveformPeaks, Double) -> Void)?
    ) throws(WaveformError) -> ReaderResult {
        let name = asset.url.lastPathComponent
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset) // blocking-ok: analysis queue
        } catch {
            Log.waveform.error("Can't read \(name, privacy: .public): \(error, privacy: .public)")
            return .unreadable(WaveformError.from(avFoundation: error))
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: Self.outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return .unreadable(.unsupportedFormat) }
        reader.add(output)
        guard reader.startReading() else { // blocking-ok: analysis queue
            Log.waveform.error("Can't start reading \(name, privacy: .public): \(String(describing: reader.error), privacy: .public)")
            return .unreadable(WaveformError.from(avFoundation: reader.error))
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
                // Without the engine's length (it can't open the file, or the rates differ), the asset's duration still
                // sizes the buckets, so a long track stays under the bucket cap (≤ 5 MB of peaks).
                let estimatedFrames = estimatedDuration.flatMap { $0 > 0 && $0.isFinite ? Int(($0 * sampleRate).rounded(.up)) : nil }
                accumulator = WaveformPeakAccumulator(
                    bucketSize: levelZeroBucketSize(forFrameCount: expectedFrames ?? estimatedFrames), frameLimit: expectedFrames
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
            let error = WaveformError.from(avFoundation: reader.error).replacingUnsupported(with: .unreadableFile)
            guard accumulator != nil else { return .unreadable(error) }
            throw error
        }
        guard var accumulator, accumulator.frameCount > 0 else { return .unreadable(.unreadableFile) }
        accumulator.finish()
        return .decoded(Self.peaks(of: accumulator, sampleRate: sampleRate, frameCount: accumulator.frameCount))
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

private extension AVAudioFormat {
    /// The format ID of the file's encoding, e.g. `kAudioFormatMPEG4AAC`.
    var formatID: AudioFormatID { streamDescription.pointee.mFormatID }
}
