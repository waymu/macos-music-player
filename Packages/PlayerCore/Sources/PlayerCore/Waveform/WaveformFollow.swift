import Foundation

/// Where the waveform view goes while it follows the playhead (docs/design/loop-waveform-editor.md §4.6).
///
/// It pages instead of scrolling continuously: scrolling every frame would redraw the waveform every frame. The
/// view calls ``startTime(playhead:activeLoop:viewport:)`` on display-link ticks while Follow is on and animates to
/// the result. The rules, in order:
/// 1. If the active loop takes at most ``loopFitFraction`` of the visible width, the whole loop stays in view, so
///    the view holds still through its repeats (the common practice case). When part of it is out of view, the
///    view pages so the loop starts at ``pagePosition``: a jump to a loop (Next Loop) lands the playhead at its
///    start in the same place either way.
/// 2. Otherwise the playhead stays within ``playheadRange`` of the width; when it leaves (playing past 90%, a
///    seek, a loop wrap), the view pages so the playhead sits at ``pagePosition``.
/// 3. A fitted view never moves.
public enum WaveformFollow {
    /// The widest active loop, as a fraction of the visible width, that rule 1 keeps whole in view.
    public static let loopFitFraction = 0.9
    /// Where the playhead may be, as fractions of the width, before rule 2 pages.
    public static let playheadRange: ClosedRange<Double> = 0.05...0.9
    /// Where a page puts the playhead (or the kept loop's start), as a fraction of the width.
    public static let pagePosition = 0.1

    /// The start time to page to, or `nil` to stay. The result is clamped like the viewport (never past either end
    /// of the track) and is never a no-op: a move of under half a point is `nil`.
    ///
    /// - Parameters:
    ///   - playhead: The playback position, in seconds (outside the track, it counts as at the nearer end).
    ///   - activeLoop: The loop playing now (`PlayerController.activeLoopSectionID`), including its lead-in.
    ///     While it's active the playhead belongs to it: a playhead past its end (the display extrapolating just
    ///     before the wrap, or the silence after the last play) counts as at its end, so the view never twitches
    ///     at the wrap. A playhead leading in from before its start is kept in view with it, as long as both fit
    ///     in ``loopFitFraction`` of the width; from further away, rule 2 applies until they do.
    ///   - viewport: The view's current viewport.
    public static func startTime(playhead: TimeInterval, activeLoop: LoopSection?, viewport: WaveformViewport) -> TimeInterval? {
        guard playhead.isFinite, viewport.width > 0, viewport.pointsPerSecond > 0, viewport.duration > 0, !viewport.isZoomedToFit else { return nil }
        let playhead = min(max(playhead, 0), viewport.duration)
        let visible = viewport.visibleDuration
        let target: TimeInterval
        if let kept = keptRange(of: activeLoop, playhead: playhead, visible: visible, duration: viewport.duration) {
            guard kept.lowerBound < viewport.startTime || kept.upperBound > viewport.endTime else { return nil }
            target = kept.lowerBound - pagePosition * visible
        } else {
            guard !playheadRange.contains((playhead - viewport.startTime) / visible) else { return nil }
            target = playhead - pagePosition * visible
        }
        var paged = viewport
        paged.scroll(toStartTime: target)
        return abs(paged.startTime - viewport.startTime) * viewport.pointsPerSecond < 0.5 ? nil : paged.startTime
    }

    /// What rule 1 keeps in view: the active loop (within the track), from the playhead if it's leading in; `nil`
    /// when rule 1 doesn't apply (no loop, a loop too wide, or a lead-in from too far away).
    private static func keptRange(
        of loop: LoopSection?, playhead: TimeInterval, visible: TimeInterval, duration: TimeInterval
    ) -> ClosedRange<TimeInterval>? {
        guard let loop, loop.start.isFinite, loop.end.isFinite else { return nil }
        let start = max(0, min(loop.start, loop.end))
        let end = min(duration, max(loop.start, loop.end))
        let lower = min(start, playhead)
        guard end > start, end - lower <= loopFitFraction * visible else { return nil }
        return lower...end
    }
}
