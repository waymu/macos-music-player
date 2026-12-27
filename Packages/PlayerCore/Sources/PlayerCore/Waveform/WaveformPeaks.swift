import Accelerate

/// The lowest and highest sample of a stretch of audio, normalized to -1...1.
public struct WaveformPeak: Hashable, Sendable {
    public var min: Float
    public var max: Float

    public init(min: Float, max: Float) {
        self.min = min
        self.max = max
    }

    public static let zero = WaveformPeak(min: 0, max: 0)
}

/// One resolution of a waveform: the min/max of each run of ``framesPerBucket`` frames ("bucket").
///
/// Values are stored as Int16 (`-32767...32767` for -1...1) to keep a track's peaks small: a 5-minute track takes
/// about 400 KB for all levels together. Use ``subscript(_:)`` or ``peak(in:)`` for normalized values.
public struct WaveformLevel: Equatable, Sendable {
    /// The Int16 value that stands for full scale (1.0).
    public static let fullScale: Float = 32767

    /// Frames covered by each bucket (the last bucket may cover fewer).
    public let framesPerBucket: Int
    /// The lowest sample of each bucket, scaled by ``fullScale``.
    public let minimums: [Int16]
    /// The highest sample of each bucket, scaled by ``fullScale``.
    public let maximums: [Int16]

    init(framesPerBucket: Int, minimums: [Int16], maximums: [Int16]) {
        self.framesPerBucket = framesPerBucket
        self.minimums = minimums
        self.maximums = maximums
    }

    /// Number of buckets.
    public var count: Int { minimums.count }

    /// The normalized peak of one bucket.
    public subscript(bucket: Int) -> WaveformPeak {
        WaveformPeak(min: Float(minimums[bucket]) / Self.fullScale, max: Float(maximums[bucket]) / Self.fullScale)
    }

    /// The combined peak of a range of buckets (clamped to the level), e.g. the buckets under one pixel column;
    /// ``WaveformPeak/zero`` if the range is empty.
    public func peak(in buckets: Range<Int>) -> WaveformPeak {
        let range = buckets.clamped(to: 0..<count)
        guard let low = minimums[range].min(), let high = maximums[range].max() else { return .zero }
        return WaveformPeak(min: Float(low) / Self.fullScale, max: Float(high) / Self.fullScale)
    }

    /// `value` (nominally -1...1) as a stored sample: rounded, clipped to full scale; NaN becomes 0.
    static func quantize(_ value: Float) -> Int16 {
        guard !value.isNaN else { return 0 }
        return Int16(min(max((value * fullScale).rounded(), -fullScale), fullScale))
    }
}

/// The min/max envelope of a track's mono mix, at several resolutions for drawing at any zoom.
///
/// ``levels`` is a pyramid: level 0 has one bucket per ``bucketSize`` frames (5.8 ms at 44.1 kHz), and each
/// following level combines pairs of buckets of the one before (half the buckets, twice the frames per bucket),
/// down to a single bucket. ``WaveformViewport/level(in:displayScale:)`` picks the level for the current zoom.
public struct WaveformPeaks: Equatable, Sendable {
    /// Frames per bucket at level 0 unless configured otherwise.
    public static let defaultBucketSize = 256
    /// The most buckets level 0 has (``bucketSize(forFrameCount:base:maximumBuckets:)``): about 58 minutes at
    /// 44.1 kHz with the default bucket size. All levels together take about 8 bytes per level-0 bucket, so this
    /// keeps any track's peaks under 5 MB (4.8 MB).
    public static let maximumBucketCount = 600_000

    /// The level-0 bucket size for a track of `frameCount` frames: `base`, doubled until level 0 has at most
    /// `maximumBuckets` buckets. Longer tracks get coarser level-0 buckets instead of more memory; they still have
    /// far more buckets than any view has pixels.
    ///
    /// The result is always `base` × 2^k, which lets the cache accept a long track's entry without opening its audio
    /// file to learn the frame count (`WaveformCacheFile.decode`). A frame count ≤ 0 (unknown) gives `base`. `base`
    /// and `maximumBuckets` are at least 1.
    public static func bucketSize(
        forFrameCount frameCount: Int, base: Int = defaultBucketSize, maximumBuckets: Int = maximumBucketCount
    ) -> Int {
        let maximumBuckets = max(1, maximumBuckets)
        var size = max(1, base)
        // Stops at one bucket for the whole track at the latest, and never overflows.
        while size < frameCount, size <= Int.max / 2, (frameCount - 1) / size + 1 > maximumBuckets {
            size *= 2
        }
        return size
    }

    /// Decoded frames per second.
    public let sampleRate: Double
    /// Mono frames covered. A partial waveform (still loading) covers the beginning of the track.
    public let frameCount: Int
    /// From finest (level 0) to coarsest (one bucket). Never empty.
    public let levels: [WaveformLevel]

    /// A waveform from normalized level-0 peaks (e.g. for previews); the coarser levels are computed.
    /// Values are clipped to -1...1; extra values in the longer array are ignored.
    public init(sampleRate: Double, frameCount: Int, bucketSize: Int = defaultBucketSize, minimums: [Float], maximums: [Float]) {
        let count = min(minimums.count, maximums.count)
        self.init(
            sampleRate: sampleRate, frameCount: frameCount, bucketSize: bucketSize,
            quantizedMinimums: minimums.prefix(count).map(WaveformLevel.quantize),
            quantizedMaximums: maximums.prefix(count).map(WaveformLevel.quantize)
        )
    }

    init(sampleRate: Double, frameCount: Int, bucketSize: Int, quantizedMinimums: [Int16], quantizedMaximums: [Int16]) {
        self.sampleRate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 0
        self.frameCount = max(0, frameCount)
        levels = Self.pyramid(minimums: quantizedMinimums, maximums: quantizedMaximums, bucketSize: max(1, bucketSize))
    }

    /// Frames per bucket at level 0.
    public var bucketSize: Int { levels[0].framesPerBucket }

    /// Seconds covered (``frameCount`` ÷ ``sampleRate``).
    public var duration: TimeInterval { sampleRate > 0 ? Double(frameCount) / sampleRate : 0 }

    /// Memory taken by the peak values of all levels, in bytes.
    public var byteCount: Int { levels.reduce(0) { $0 + 2 * $1.count * MemoryLayout<Int16>.size } }

    /// Level 0 plus each coarser level, built with vDSP on Float copies (exact: the values are integers).
    private static func pyramid(minimums: [Int16], maximums: [Int16], bucketSize: Int) -> [WaveformLevel] {
        var levels = [WaveformLevel(framesPerBucket: bucketSize, minimums: minimums, maximums: maximums)]
        guard minimums.count > 1 else { return levels }
        var lows = vDSP.integerToFloatingPoint(minimums, floatingPointType: Float.self)
        var highs = vDSP.integerToFloatingPoint(maximums, floatingPointType: Float.self)
        var framesPerBucket = bucketSize
        while lows.count > 1 {
            lows = combinePairs(lows, using: vDSP_vmin)
            highs = combinePairs(highs, using: vDSP_vmax)
            framesPerBucket *= 2
            levels.append(WaveformLevel(
                framesPerBucket: framesPerBucket,
                minimums: vDSP.floatingPointToInteger(lows, integerType: Int16.self, rounding: .towardNearestInteger),
                maximums: vDSP.floatingPointToInteger(highs, integerType: Int16.self, rounding: .towardNearestInteger)
            ))
        }
        return levels
    }

    private typealias PairwiseOperation = (
        UnsafePointer<Float>, vDSP_Stride, UnsafePointer<Float>, vDSP_Stride, UnsafeMutablePointer<Float>, vDSP_Stride,
        vDSP_Length
    ) -> Void

    /// `[op(v0, v1), op(v2, v3), …]`; an odd last value is carried over as is.
    private static func combinePairs(_ values: [Float], using operation: PairwiseOperation) -> [Float] {
        let pairs = values.count / 2
        let count = (values.count + 1) / 2
        return [Float](unsafeUninitializedCapacity: count) { output, initialized in
            values.withUnsafeBufferPointer { input in
                guard let source = input.baseAddress, let target = output.baseAddress else { return }
                if pairs > 0 {
                    operation(source, 2, source + 1, 2, target, 1, vDSP_Length(pairs))
                }
                if count > pairs {
                    target[pairs] = source[values.count - 1]
                }
            }
            initialized = count
        }
    }
}
