import Foundation

/// Smooths the playhead between the engine's position updates (docs/design/loop-waveform-editor.md §7.4).
///
/// The engine's position advances once per render buffer (about every 10 ms); at the deepest zoom that's a 7 pt jump.
/// Between two readings the playhead is extrapolated from the host clock and the playback rate, at most 50 ms past the
/// last reading, and it never steps back by a few milliseconds when the next reading lands. A real jump back (a loop
/// wrap, a seek) or a stop (pause, a loop's pause: the caller passes `isAdvancing: false`) shows the reading at once, and
/// so do readings that stop coming for longer than the extrapolation limit.
struct PlayheadClock {
    /// Longest extrapolation past the last reading.
    static let maximumExtrapolation: TimeInterval = 0.05
    /// A reading this far behind the shown time is a jump (wrap, seek), not jitter.
    static let jumpThreshold: TimeInterval = 0.1

    private var reading: TimeInterval?
    private var readingHostTime: TimeInterval = 0
    private var shown: TimeInterval?

    /// The time to draw at host time `now` (seconds), given the engine's current `reading`.
    /// - Parameter isAdvancing: playing and not in a loop's pause.
    mutating func time(reading newReading: TimeInterval, at now: TimeInterval, isAdvancing: Bool, rate: Double) -> TimeInterval {
        if newReading != reading {
            reading = newReading
            readingHostTime = now
        }
        var time = newReading
        let sinceReading = now - readingHostTime
        if isAdvancing, rate > 0, sinceReading <= Self.maximumExtrapolation {
            time += max(0, sinceReading) * rate
            // Hold still rather than step back a little when a reading lands behind the extrapolation.
            if let shown, shown > time, shown - time < Self.jumpThreshold { time = shown }
        }
        shown = time
        return time
    }

    /// Forgets the history, e.g. after a seek or a song change.
    mutating func reset() {
        self = PlayheadClock()
    }
}
