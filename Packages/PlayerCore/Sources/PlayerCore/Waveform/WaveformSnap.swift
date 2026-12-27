import Foundation

/// The time step a dragged loop edge (or draft) moves in, by zoom (docs/design/loop-waveform-editor.md §4.4).
///
/// Zoomed out, a point covers a lot of time, so edges snap to tenths, which the editor's fields show exactly;
/// zoomed in, to hundredths; zoomed in further, a point is under 5 ms and the pointer itself is the step.
public enum WaveformSnap {
    /// Below this zoom (points per second), edges move in 0.1 s steps (what the loop timeline did before).
    public static let tenthsBelowPointsPerSecond: Double = 20
    /// Above this zoom (points per second), there's no step.
    public static let noStepAbovePointsPerSecond: Double = 200

    /// The drag step at `pointsPerSecond`: 0.1 s below 20 pt/s, 0.01 s from 20 to 200 pt/s, and `nil` (none) above
    /// 200 pt/s. With no zoom (≤ 0 or NaN) it's 0.1 s.
    public static func dragStep(pointsPerSecond: Double) -> TimeInterval? {
        guard pointsPerSecond >= tenthsBelowPointsPerSecond else { return 0.1 }
        return pointsPerSecond <= noStepAbovePointsPerSecond ? 0.01 : nil
    }

    /// `time` rounded to the nearest multiple of `step`, or unchanged when there's no step (`nil`, ≤ 0, non-finite)
    /// or `time` isn't finite.
    ///
    /// Steps that divide a second evenly (0.1, 0.01) give the double nearest to the decimal, e.g. 0.3, not
    /// 0.30000000000000004, so a snapped edge prints and compares as the user expects.
    public static func snapped(_ time: TimeInterval, step: TimeInterval?) -> TimeInterval {
        guard let step, step.isFinite, step > 0, time.isFinite else { return time }
        let perSecond = (1 / step).rounded()
        let snapped = perSecond >= 1 && abs(perSecond * step - 1) < 1e-9
            ? (time * perSecond).rounded() / perSecond
            : (time / step).rounded() * step
        return snapped.isFinite ? snapped : time
    }
}
