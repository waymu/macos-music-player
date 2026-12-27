import AppKit
import PlayerCore

/// Builds the waveform's filled envelope path for the visible part of a song
/// (docs/design/loop-waveform-editor.md §3.2): one min/max per device-pixel column, maxima left to right, then minima
/// right to left, from the pyramid level the viewport picks. Pure geometry, so it's unit tested.
enum WaveformEnvelopePath {
    /// The envelope of `peaks` as `viewport` shows it, in a lane whose time area starts at `originX` (x = 0 of the
    /// viewport) and spans `height` points centred on `midY`.
    /// - Parameters:
    ///   - displayScale: pixels per point; one column per pixel.
    ///   - normalization: the value drawn at full height (the song's absolute peak, so quiet recordings fill the lane).
    /// - Returns: the path, and the x where the decoded part ends (the rest shows the loading placeholder).
    static func make(
        peaks: WaveformPeaks, viewport: WaveformViewport, originX: CGFloat, midY: CGFloat, height: CGFloat,
        displayScale: CGFloat, normalization: Float
    ) -> (path: CGPath, decodedEndX: CGFloat) {
        let path = CGMutablePath()
        let decodedEndX = originX + CGFloat(min(viewport.x(for: peaks.duration), viewport.width))
        guard peaks.sampleRate > 0, viewport.width > 0, viewport.pointsPerSecond > 0, height > 0 else { return (path, originX) }
        let scale = max(displayScale, 1)
        let levelIndex = viewport.level(in: peaks, displayScale: Double(scale))
        let level = peaks.levels[levelIndex]
        let secondsPerBucket = Double(level.framesPerBucket) / peaks.sampleRate
        let halfHeight = height / 2
        let unit = normalization > 0 ? CGFloat(1 / normalization) : 1
        let minimumThickness = 1 / scale
        let columns = Int((CGFloat(viewport.width) * scale).rounded(.up))

        var tops: [CGPoint] = []
        var bottoms: [CGPoint] = []
        tops.reserveCapacity(columns)
        bottoms.reserveCapacity(columns)
        for column in 0..<columns {
            let x0 = Double(column) / Double(scale)
            let first = Int((viewport.time(at: x0) / secondsPerBucket).rounded(.down))
            let next = Int((viewport.time(at: x0 + 1 / Double(scale)) / secondsPerBucket).rounded(.up))
            guard first < level.count else { break } // past the decoded part
            let peak = level.peak(in: max(0, first)..<max(first + 1, next))
            var top = midY - CGFloat(peak.max) * unit * halfHeight
            var bottom = midY - CGFloat(peak.min) * unit * halfHeight
            if bottom - top < minimumThickness { // silence still reads as a line
                let centre = (top + bottom) / 2
                top = centre - minimumThickness / 2
                bottom = centre + minimumThickness / 2
            }
            let x = originX + CGFloat(x0) + 0.5 / scale
            tops.append(CGPoint(x: x, y: max(midY - halfHeight, top)))
            bottoms.append(CGPoint(x: x, y: min(midY + halfHeight, bottom)))
        }
        guard let firstTop = tops.first else { return (path, decodedEndX) }
        // One subpath (`addLines(between:)` would start a new one).
        path.move(to: firstTop)
        for point in tops.dropFirst() { path.addLine(to: point) }
        for point in bottoms.reversed() { path.addLine(to: point) }
        path.closeSubpath()
        return (path, decodedEndX)
    }

    /// The value drawn at full height: the largest absolute sample (from the coarsest level), 1 for silence.
    static func normalization(of peaks: WaveformPeaks) -> Float {
        guard let top = peaks.levels.last, top.count > 0 else { return 1 }
        let peak = top.peak(in: 0..<top.count)
        let largest = max(abs(peak.min), abs(peak.max))
        return largest > 0 ? largest : 1
    }
}
