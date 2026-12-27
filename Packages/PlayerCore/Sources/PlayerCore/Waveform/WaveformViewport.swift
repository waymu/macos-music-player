import Foundation

/// The visible part of a track's waveform: which time is at which x, and how zoomed in. Pure value math for the
/// waveform view (points, not pixels; x = 0 is the view's left edge).
///
/// Zoom is in points per second, from ``minimumPointsPerSecond`` (the whole track fills ``width``) to
/// ``maximumPointsPerSecond``. Scrolling and zooming are clamped so the view never shows past either end.
public struct WaveformViewport: Hashable, Sendable {
    /// Default ``maximumPointsPerSecond``: about 4 points per 256-frame level-0 bucket at 44.1 kHz (1.45 ms per
    /// point). The view shows no detail finer than level 0, so zooming further would only stretch it.
    public static let defaultMaximumPointsPerSecond: Double = 690
    /// How wide a level-0 bucket gets at the deepest zoom, in points (``maximumPointsPerSecond(sampleRate:bucketSize:)``).
    public static let maximumPointsPerBucket: Double = 4

    /// The zoom limit for a waveform's level 0: ``maximumPointsPerBucket`` points per bucket, e.g. 689 pt/s for
    /// 256-frame buckets at 44.1 kHz, 750 pt/s at 48 kHz, and half that for a long track's doubled buckets. Pass it
    /// to ``init(duration:width:maximumPointsPerSecond:)``. Invalid input (a rate or bucket size ≤ 0, NaN) gives
    /// ``defaultMaximumPointsPerSecond``.
    public static func maximumPointsPerSecond(sampleRate: Double, bucketSize: Int) -> Double {
        let limit = sampleRate / Double(bucketSize) * maximumPointsPerBucket
        return bucketSize > 0 && limit.isFinite && limit > 0 ? limit : defaultMaximumPointsPerSecond
    }

    /// Length of the track in seconds.
    public let duration: TimeInterval
    /// Width of the view in points.
    public private(set) var width: Double
    /// Zoom: points per second of audio.
    public private(set) var pointsPerSecond: Double
    /// The time at x = 0.
    public private(set) var startTime: TimeInterval
    /// The zoom limit, in points per second (a track shorter than the view still fits, zoomed in further).
    public let maximumPointsPerSecond: Double

    /// A viewport showing the whole track. Invalid values (negative, NaN) count as 0.
    public init(duration: TimeInterval, width: Double, maximumPointsPerSecond: Double = defaultMaximumPointsPerSecond) {
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.width = width.isFinite ? max(0, width) : 0
        self.maximumPointsPerSecond = maximumPointsPerSecond.isFinite && maximumPointsPerSecond > 0
            ? maximumPointsPerSecond : Self.defaultMaximumPointsPerSecond
        pointsPerSecond = 0
        startTime = 0
        zoomToFit()
    }

    /// Zoomed out all the way: the whole track fills the width (0 when there's nothing to show).
    public var minimumPointsPerSecond: Double { duration > 0 ? width / duration : 0 }

    /// Seconds visible across the width.
    public var visibleDuration: TimeInterval { pointsPerSecond > 0 ? width / pointsPerSecond : duration }

    /// The time at x = ``width``.
    public var endTime: TimeInterval { startTime + visibleDuration }

    /// Whether the whole track is visible.
    public var isZoomedToFit: Bool { pointsPerSecond <= minimumPointsPerSecond * (1 + 1e-9) }

    // MARK: Mapping

    /// The x of `time` (outside `0...width` when it isn't visible).
    public func x(for time: TimeInterval) -> Double {
        (time - startTime) * pointsPerSecond
    }

    /// The time at `x`; the inverse of ``x(for:)``, not clamped to the track (clamp it to seek).
    public func time(at x: Double) -> TimeInterval {
        pointsPerSecond > 0 ? startTime + x / pointsPerSecond : startTime
    }

    // MARK: Zooming and scrolling

    /// Multiplies the zoom by `factor` (> 1 zooms in) keeping the time under `anchorX` there, e.g. under the
    /// pointer while pinching. At an end of the track the view stops instead, and the anchor moves.
    public mutating func zoom(by factor: Double, around anchorX: Double) {
        guard factor.isFinite, factor > 0 else { return }
        zoom(toPointsPerSecond: pointsPerSecond * factor, around: anchorX)
    }

    /// Sets the zoom (clamped to the limits), keeping the time under `anchorX` there like ``zoom(by:around:)``.
    public mutating func zoom(toPointsPerSecond target: Double, around anchorX: Double) {
        guard target.isFinite, anchorX.isFinite, duration > 0, width > 0 else { return }
        let anchorTime = time(at: anchorX)
        pointsPerSecond = clampedZoom(target)
        startTime = anchorTime - anchorX / pointsPerSecond
        clampStartTime()
    }

    /// Shows the whole track.
    public mutating func zoomToFit() {
        pointsPerSecond = minimumPointsPerSecond
        startTime = 0
    }

    /// Zooms so `range` fills the width with `margin` (a fraction of the range) on each side, e.g. to show the
    /// selected loop.
    public mutating func zoom(toShow range: ClosedRange<TimeInterval>, margin: Double = 0.1) {
        guard range.lowerBound.isFinite, range.upperBound.isFinite, margin.isFinite, duration > 0, width > 0 else { return }
        let shown = (range.upperBound - range.lowerBound) * (1 + 2 * max(0, margin))
        pointsPerSecond = clampedZoom(shown > 0 ? width / shown : maximumPointsPerSecond)
        center(on: (range.lowerBound + range.upperBound) / 2)
    }

    /// Scrolls by `deltaX` points (positive shows later audio), stopping at the ends.
    public mutating func scroll(by deltaX: Double) {
        guard deltaX.isFinite, pointsPerSecond > 0 else { return }
        startTime += deltaX / pointsPerSecond
        clampStartTime()
    }

    /// Scrolls so `time` is at x = 0 (or as close as the ends allow).
    public mutating func scroll(toStartTime time: TimeInterval) {
        guard time.isFinite else { return }
        startTime = time
        clampStartTime()
    }

    /// Scrolls so `time` is in the middle of the view (or as close as the ends allow), e.g. to follow the playhead.
    public mutating func center(on time: TimeInterval) {
        scroll(toStartTime: time - visibleDuration / 2)
    }

    /// Adapts to a new view width: a fitted view stays fitted; otherwise the zoom and start time are kept (clamped).
    public mutating func resize(width newWidth: Double) {
        let wasFitted = isZoomedToFit
        width = newWidth.isFinite ? max(0, newWidth) : 0
        if wasFitted {
            zoomToFit()
        } else {
            pointsPerSecond = clampedZoom(pointsPerSecond)
            clampStartTime()
        }
    }

    /// How far the content moves when a trackpad pan pushes `overscroll` points past an end of the track, in a view
    /// `dimension` points wide: `0.55·d·x / (d + 0.55·x)` on |x|, keeping the sign (the iOS scroll-view curve).
    ///
    /// The viewport itself stays clamped; the view applies this as a translation and springs it back to 0 when the
    /// gesture ends. It follows the finger 1 : 0.55 at first, then ever less, and never reaches `dimension`. Non-finite
    /// input or a dimension ≤ 0 gives 0 (no rubber band).
    public static func rubberBand(_ overscroll: Double, dimension: Double) -> Double {
        guard overscroll.isFinite, dimension.isFinite, dimension > 0 else { return 0 }
        // The same curve as d·c / (1 + c) with c = 0.55·|x| / d, which can't overflow for huge |x|.
        let stretch = 0.55 * abs(overscroll) / dimension
        let offset = stretch.isFinite ? dimension * stretch / (1 + stretch) : dimension
        return overscroll < 0 ? -offset : offset
    }

    private func clampedZoom(_ pointsPerSecond: Double) -> Double {
        min(max(pointsPerSecond, minimumPointsPerSecond), max(minimumPointsPerSecond, maximumPointsPerSecond))
    }

    private mutating func clampStartTime() {
        startTime = min(max(startTime, 0), max(0, duration - visibleDuration))
    }

    // MARK: Peaks

    /// The index of the level of `peaks` to draw: the coarsest whose buckets are at most one pixel wide, or the
    /// finest when zoomed in further. `displayScale` is pixels per point (2 on Retina displays).
    public func level(in peaks: WaveformPeaks, displayScale: Double = 1) -> Int {
        let scale = displayScale.isFinite && displayScale > 0 ? displayScale : 1
        let pixelsPerSecond = pointsPerSecond * scale
        guard pixelsPerSecond > 0, peaks.sampleRate > 0 else { return peaks.levels.count - 1 }
        let framesPerPixel = peaks.sampleRate / pixelsPerSecond
        var level = 0
        while level + 1 < peaks.levels.count, Double(peaks.levels[level + 1].framesPerBucket) <= framesPerPixel {
            level += 1
        }
        return level
    }

    /// The buckets of level `level` of `peaks` that are at least partly visible (clamped to the level).
    public func visibleBuckets(in peaks: WaveformPeaks, level: Int) -> Range<Int> {
        guard peaks.levels.indices.contains(level), peaks.sampleRate > 0 else { return 0..<0 }
        let bucketSeconds = Double(peaks.levels[level].framesPerBucket) / peaks.sampleRate
        let count = Double(peaks.levels[level].count)
        let first = min(max((startTime / bucketSeconds).rounded(.down), 0), count)
        let last = min(max((endTime / bucketSeconds).rounded(.up), first), count)
        return Int(first)..<Int(last)
    }
}
