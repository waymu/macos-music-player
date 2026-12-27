import AVFoundation

/// What ``WaveformAnalyzer/updates(for:)`` delivers while a waveform loads.
public enum WaveformUpdate: Sendable {
    /// The waveform of the beginning of the track, decoded so far, and an estimate of the fraction done (0...1).
    /// Each partial covers more of the track than the one before.
    case partial(WaveformPeaks, fractionCompleted: Double)
    /// The whole track's waveform, from the cache or freshly decoded. Always the last element.
    case complete(WaveformPeaks)
}

/// Makes the waveform (``WaveformPeaks``) of an audio file: decodes it with AVAssetReader (or AVAudioFile, for a
/// file the reader can't read) into a mono mix and reduces it to min/max peaks per bucket with vDSP, streaming, so
/// memory stays bounded for any length (under 5 MB of peaks; long tracks get coarser buckets). Uses and fills a
/// ``WaveformCache`` when given one.
///
/// Decoding blocks, so it never runs on Swift's cooperative pool: each analyzer has a serial dispatch queue
/// (utility QoS) that runs one analysis at a time, plus one for short ``samples(of:in:)`` reads so zero-crossing
/// snaps don't wait behind a long analysis. Share one analyzer: a second request for a track that is being
/// analyzed queues behind it and then hits the cache. Cancelling (the consuming task, or dropping the stream)
/// stops decoding within one sample buffer.
public struct WaveformAnalyzer: Sendable {
    /// Default ``partialInterval``.
    static let defaultPartialInterval: Duration = .milliseconds(100)
    /// Default ``firstPartialDelay`` (when the interval is longer).
    static let defaultFirstPartialDelay: Duration = .milliseconds(30)

    let cache: WaveformCache?
    /// Frames per level-0 bucket (the base: doubled for long tracks, see ``maximumBucketCount``).
    let bucketSize: Int
    /// The most buckets level 0 may have (``WaveformPeaks/maximumBucketCount``; tests lower it).
    let maximumBucketCount: Int
    /// Minimum time between partial updates.
    let partialInterval: Duration
    /// Time from the first decoded buffer to the first partial update.
    let firstPartialDelay: Duration
    /// Test hook, called on the analysis queue after each decoded sample buffer with the frames so far.
    var afterEachBuffer: (@Sendable (Int) -> Void)?
    /// Test hook: decode with AVAudioFile whenever the engine could play the file, as if AVAssetReader couldn't.
    var alwaysUsesAudioFile = false
    private let analysisQueue = DispatchQueue(label: "dev.simplemusicplayer.waveform.analysis", qos: .utility)
    let sampleQueue = DispatchQueue(label: "dev.simplemusicplayer.waveform.samples", qos: .userInitiated)

    /// - Parameter cache: Where finished waveforms are saved and looked up; `nil` to always decode.
    public init(cache: WaveformCache? = nil) {
        self.init(cache: cache, bucketSize: WaveformPeaks.defaultBucketSize, partialInterval: Self.defaultPartialInterval)
    }

    /// `firstPartialDelay` defaults to ``defaultFirstPartialDelay`` or `partialInterval`, whichever is shorter.
    init(
        cache: WaveformCache?, bucketSize: Int, maximumBucketCount: Int = WaveformPeaks.maximumBucketCount,
        partialInterval: Duration, firstPartialDelay: Duration? = nil
    ) {
        self.cache = cache
        self.bucketSize = max(1, bucketSize)
        self.maximumBucketCount = max(1, maximumBucketCount)
        self.partialInterval = partialInterval
        self.firstPartialDelay = firstPartialDelay ?? min(Self.defaultFirstPartialDelay, partialInterval)
    }

    /// The waveform of `url`, delivered progressively: ``WaveformUpdate/partial(_:fractionCompleted:)`` updates
    /// while decoding (the first 30 ms after the first decoded audio, then every 100 ms; none on a cache hit), then
    /// ``WaveformUpdate/complete(_:)``.
    ///
    /// Iterate it from any context (e.g. the main actor) to paint as it loads. Updates the consumer hasn't read
    /// yet are replaced by newer ones, so a busy consumer never piles them up. Fails with a ``WaveformError``.
    /// Cancelling the iterating task, or dropping the stream, cancels the work.
    public func updates(for url: URL) -> AsyncThrowingStream<WaveformUpdate, any Error> {
        makeUpdates(for: url).stream
    }

    /// ``updates(for:)`` plus the task producing it (tests await it to see the work end).
    func makeUpdates(for url: URL) -> (stream: AsyncThrowingStream<WaveformUpdate, any Error>, task: Task<Void, Never>) {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: WaveformUpdate.self, bufferingPolicy: .bufferingNewest(1))
        let task = Task(priority: .utility) {
            do throws(WaveformError) {
                let peaks = try await analyze(url) { peaks, fraction in
                    continuation.yield(.partial(peaks, fractionCompleted: fraction))
                }
                continuation.yield(.complete(peaks))
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return (stream, task)
    }

    /// The complete waveform of `url`, from the cache or decoded.
    public func waveform(for url: URL) async throws(WaveformError) -> WaveformPeaks {
        try await analyze(url, onPartial: nil)
    }

    /// Cache lookup, then decoding (and caching the result). `onPartial` is called on the analysis queue.
    func analyze(_ url: URL, onPartial: (@Sendable (WaveformPeaks, Double) -> Void)?) async throws(WaveformError) -> WaveformPeaks {
        let name = url.lastPathComponent
        let signposter = Log.signposter
        let interval = signposter.beginInterval("Waveform", id: signposter.makeSignpostID(), "\(name, privacy: .public)")
        let start = ContinuousClock.now
        let cancellation = WaveformCancellation()
        Log.waveform.info("Waveform of \(name, privacy: .public): started")
        do throws(WaveformError) {
            let result = await withTaskCancellationHandler { () async -> Result<(WaveformPeaks, String), WaveformError> in
                do throws(WaveformError) {
                    return .success(try await load(url, cancellation: cancellation, onPartial: onPartial))
                } catch {
                    return .failure(error)
                }
            } onCancel: {
                cancellation.cancel()
            }
            let (peaks, source) = try result.get()
            let elapsed = ContinuousClock.now - start
            signposter.endInterval("Waveform", interval, "\(source, privacy: .public)")
            Log.waveform.info("""
                Waveform of \(name, privacy: .public) (\(source, privacy: .public)): \(peaks.levels[0].count) buckets of \
                \(peaks.bucketSize) frames (\(peaks.byteCount / 1_024) KB), \(peaks.duration, format: .fixed(precision: 1)) s of audio \
                in \(elapsed.formatted(.units(allowed: [.milliseconds])), privacy: .public)
                """)
            return peaks
        } catch {
            signposter.endInterval("Waveform", interval, "\(String(describing: error), privacy: .public)")
            if error == .cancelled {
                Log.waveform.debug("Waveform of \(name, privacy: .public) cancelled")
            } else {
                Log.waveform.error("No waveform for \(name, privacy: .public): \(String(describing: error), privacy: .public)")
            }
            throw error
        }
    }

    private func load(
        _ url: URL, cancellation: WaveformCancellation, onPartial: (@Sendable (WaveformPeaks, Double) -> Void)?
    ) async throws(WaveformError) -> (WaveformPeaks, source: String) {
        let (cache, bucketSize) = (cache, bucketSize)
        let (stamp, cached) = try await analysisQueue.perform { () throws(WaveformError) -> (FileStamp, WaveformPeaks?) in
            guard !cancellation.isCancelled else { throw .cancelled }
            guard let stamp = FileStamp(contentsOf: url) else { throw .fileNotFound } // blocking-ok: analysis queue
            return (stamp, cache?.peaks(for: url, stamp: stamp, bucketSize: bucketSize))
        }
        if let cached {
            Log.signposter.emitEvent("Waveform cache hit")
            return (cached, "cache hit")
        }
        if cache != nil {
            Log.signposter.emitEvent("Waveform cache miss")
        }

        // No track isn't the end yet: the decoder falls back to AVAudioFile, which may read what AVAsset can't.
        let asset = AVURLAsset(url: url)
        let track: AVAssetTrack?
        let loadError: WaveformError?
        do {
            track = try await asset.loadTracks(withMediaType: .audio).first
            loadError = track == nil ? .unsupportedFormat : nil
        } catch {
            Log.waveform.error("Can't open \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            (track, loadError) = (nil, WaveformError.from(avFoundation: error))
        }
        guard !cancellation.isCancelled else { throw .cancelled }

        let decoder = WaveformDecoder(
            bucketSize: bucketSize, maximumBucketCount: maximumBucketCount, partialInterval: partialInterval,
            firstPartialDelay: firstPartialDelay, cancellation: cancellation, afterEachBuffer: afterEachBuffer,
            alwaysUsesAudioFile: alwaysUsesAudioFile
        )
        return try await analysisQueue.perform { () throws(WaveformError) -> (WaveformPeaks, String) in
            // A request queued behind an analysis of the same track finds its result here.
            if let cached = cache?.peaks(for: url, stamp: stamp, bucketSize: bucketSize) { return (cached, "cache hit") }
            let (peaks, source) = try decoder.decode(track, of: asset, loadError: loadError, onPartial: onPartial)
            cache?.store(peaks, for: url, stamp: stamp)
            return (peaks, source)
        }
    }
}
