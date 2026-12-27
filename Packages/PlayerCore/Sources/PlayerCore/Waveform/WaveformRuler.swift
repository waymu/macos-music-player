import Foundation

/// The time ruler above the waveform: how far apart its ticks are at a zoom, and how its labels read
/// (docs/design/loop-waveform-editor.md §3.3).
///
/// Steps come from a fixed table of round times (0.1 s … 1 h), so labels always land on times a person would pick,
/// and the finest step whose labels are at least a minimum distance apart wins, so they never crowd. The finest row
/// (0.1 s) is spaced 69 pt apart at the deepest zoom (``WaveformViewport/defaultMaximumPointsPerSecond``).
public enum WaveformRuler {
    /// How a ruler label shows a time. Labels are as precise as the step needs and no more.
    public enum LabelFormat: Hashable, Sendable {
        /// `m:ss.s`: steps under a second.
        case tenths
        /// `m:ss`: steps of a second or more.
        case seconds
    }

    /// The ticks for one zoom: a row of the table.
    public struct Step: Hashable, Sendable {
        /// Seconds between labelled (major) ticks.
        public let major: TimeInterval
        /// Seconds between unlabelled (minor) ticks, or `nil` when they'd be closer than ``minimumMinorSpacing``
        /// and aren't drawn.
        public let minor: TimeInterval?
        /// How the major ticks' labels read (see ``label(for:format:duration:locale:)``).
        public let format: LabelFormat
    }

    /// Minimum distance between labels in the Loops panel's strip, in points.
    public static let panelLabelSpacing: Double = 48
    /// Minimum distance between labels in the Edit Loops window, in points (its labels are larger).
    public static let windowLabelSpacing: Double = 56
    /// Minor ticks closer together than this, in points, aren't drawn: they'd read as a grey bar.
    public static let minimumMinorSpacing: Double = 6

    /// The §3.3 table, finest first: major step, minor step, label format.
    static let table: [(major: TimeInterval, minor: TimeInterval, format: LabelFormat)] = [
        (0.1, 0.02, .tenths), (0.2, 0.05, .tenths), (0.5, 0.1, .tenths),
        (1, 0.25, .seconds), (2, 0.5, .seconds), (5, 1, .seconds),
        (10, 2, .seconds), (15, 5, .seconds), (30, 10, .seconds),
        (60, 15, .seconds), (120, 30, .seconds), (300, 60, .seconds),
        (600, 120, .seconds), (900, 300, .seconds), (1_800, 600, .seconds),
        (3_600, 900, .seconds),
    ]

    /// The finest step whose major ticks are at least `minimumSpacing` points apart at `pointsPerSecond`
    /// (``panelLabelSpacing`` or ``windowLabelSpacing``).
    ///
    /// Past the coarsest row (1 h, only for files many hours long in a narrow view) it stays at that row, even
    /// though its labels are then closer than the minimum; the view skips labels that don't fit. With no zoom
    /// (`pointsPerSecond` ≤ 0 or NaN: nothing to show) it's the coarsest row too, which draws the fewest ticks.
    /// A negative or NaN spacing counts as 0.
    public static func step(pointsPerSecond: Double, minimumSpacing: Double) -> Step {
        let spacing = minimumSpacing.isNaN ? 0 : max(0, minimumSpacing)
        let coarsest = table[table.count - 1]
        guard pointsPerSecond > 0 else { return Step(major: coarsest.major, minor: nil, format: coarsest.format) }
        // The tolerance keeps exact boundaries (56 pt / 0.1 s = 560 pt/s) on the finer row despite rounding.
        let row = table.first { $0.major * pointsPerSecond >= spacing * (1 - 1e-9) } ?? coarsest
        let minor = row.minor * pointsPerSecond >= minimumMinorSpacing * (1 - 1e-9) ? row.minor : nil
        return Step(major: row.major, minor: minor, format: row.format)
    }

    /// The label of a tick at `time` in a track of `duration` seconds: `m:ss` or `m:ss.s`, with an hour field
    /// (`h:mm:ss`) throughout a track of an hour or more, so all of its labels read alike ("0:30:00", "1:00:00").
    /// Rounded to the format's precision: tick times are multiples of the step, give or take floating-point error.
    /// Uses the locale's decimal separator, like the loop editor's fields. Negative and non-finite times read as 0.
    public static func label(for time: TimeInterval, format: LabelFormat, duration: TimeInterval, locale: Locale = .current) -> String {
        let scale = format == .tenths ? 10 : 1
        let clamped = time.isFinite ? min(max(0, time), 1e12) : 0 // capped: the conversion never traps
        let units = Int((clamped * Double(scale)).rounded())
        let total = units / scale
        let (hours, minutes, seconds) = (total / 3_600, total / 60 % 60, total % 60)
        // An hour field from the track's length, or from the time itself ("1:00:00", never "60:00").
        var text = (duration.isFinite && duration >= 3_600) || total >= 3_600
            ? "\(hours):\(twoDigits(minutes)):\(twoDigits(seconds))"
            : "\(total / 60):\(twoDigits(seconds))"
        if format == .tenths {
            text += "\(locale.decimalSeparator ?? ".")\(units % scale)"
        }
        return text
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
