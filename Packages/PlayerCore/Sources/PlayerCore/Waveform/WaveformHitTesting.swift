import Foundation

/// The part of a loop section under a point in the waveform view.
public struct LoopHit: Hashable, Sendable {
    public enum Part: Hashable, Sendable {
        /// The start ("A") edge: drag to change the start.
        case start
        /// The end ("B") edge: drag to change the end.
        case end
        /// Between the edges: drag to move the whole section.
        case body
    }

    public var sectionID: LoopSection.ID
    public var part: Part

    public init(sectionID: LoopSection.ID, part: Part) {
        self.sectionID = sectionID
        self.part = part
    }
}

extension WaveformViewport {
    /// Default edge tolerance for ``hitTest(x:sections:selected:edgeTolerance:)``, in points.
    public static let defaultEdgeTolerance: Double = 4

    /// The section part at `x`, or `nil` over empty waveform (where a drag creates a new section).
    ///
    /// An edge is hit within `edgeTolerance` points of it; inside a section the edge zone shrinks to a third of the
    /// section's width, so even a narrow section keeps a body to drag. When several parts qualify:
    /// - edges win over bodies;
    /// - among edges, the nearest wins; on a tie (sections that touch), the selected section's, then the edge of
    ///   the section containing `x`, then the narrower section's;
    /// - among bodies (overlapping sections), the narrower section wins (draw narrower sections on top to
    ///   match), then the selected one, then the later one.
    public func hitTest(
        x: Double, sections: [LoopSection], selected: LoopSection.ID? = nil, edgeTolerance: Double = defaultEdgeTolerance
    ) -> LoopHit? {
        guard x.isFinite, pointsPerSecond > 0 else { return nil }
        let tolerance = edgeTolerance.isFinite ? max(0, edgeTolerance) : 0
        var bestEdge: (hit: LoopHit, rank: EdgeRank)?
        var bestBody: (hit: LoopHit, rank: BodyRank)?
        for section in sections {
            let (startX, endX) = (self.x(for: min(section.start, section.end)), self.x(for: max(section.start, section.end)))
            guard startX.isFinite, endX.isFinite else { continue }
            let width = endX - startX
            let inner = min(tolerance, width / 3)
            let contains = x >= startX && x <= endX
            let isSelected = section.id == selected
            for (part, edgeX) in [(LoopHit.Part.start, startX), (.end, endX)] {
                let reaches = part == .start ? (x >= startX - tolerance && x <= startX + inner) : (x >= endX - inner && x <= endX + tolerance)
                guard reaches else { continue }
                let rank = EdgeRank(distance: abs(x - edgeX), isSelected: isSelected, contains: contains, width: width)
                if bestEdge.map({ rank < $0.rank }) ?? true {
                    bestEdge = (LoopHit(sectionID: section.id, part: part), rank)
                }
            }
            if contains {
                let rank = BodyRank(width: width, isSelected: isSelected, start: startX)
                if bestBody.map({ rank < $0.rank }) ?? true {
                    bestBody = (LoopHit(sectionID: section.id, part: .body), rank)
                }
            }
        }
        return bestEdge?.hit ?? bestBody?.hit
    }
}

/// Orders edge candidates: lower is better.
private struct EdgeRank: Comparable {
    var distance: Double
    var isSelected: Bool
    var contains: Bool
    var width: Double

    static func < (lhs: EdgeRank, rhs: EdgeRank) -> Bool {
        if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
        if lhs.isSelected != rhs.isSelected { return lhs.isSelected }
        if lhs.contains != rhs.contains { return lhs.contains }
        return lhs.width < rhs.width
    }
}

/// Orders body candidates: lower is better.
private struct BodyRank: Comparable {
    var width: Double
    var isSelected: Bool
    var start: Double

    static func < (lhs: BodyRank, rhs: BodyRank) -> Bool {
        if lhs.width != rhs.width { return lhs.width < rhs.width }
        if lhs.isSelected != rhs.isSelected { return lhs.isSelected }
        return lhs.start > rhs.start
    }
}

extension LoopSection {
    /// A copy with `part` dragged by `delta` seconds, for live feedback while dragging. Pass the total distance
    /// from where the drag began, applied to the section as it was then, so clamping never accumulates.
    ///
    /// An edge stops ``minimumLength`` short of the other edge and at the track's ends; the body moves as a whole
    /// and stops at the ends. `duration` ≤ 0 means unknown: only 0 limits.
    public func dragging(_ part: LoopHit.Part, by delta: TimeInterval, duration: TimeInterval) -> LoopSection {
        guard delta.isFinite else { return self }
        let limit = duration.isFinite && duration > 0 ? duration : .infinity
        var copy = self
        switch part {
        case .start:
            copy.start = max(0, min(start + delta, end - Self.minimumLength))
        case .end:
            copy.end = min(limit, max(end + delta, start + Self.minimumLength))
        case .body:
            let shift = max(-start, min(delta, limit - end))
            copy.start = start + shift
            copy.end = end + shift
        }
        return copy
    }
}
