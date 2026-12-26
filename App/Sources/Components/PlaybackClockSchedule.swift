import SwiftUI

/// A timeline for views that follow the playback position: a tick every `interval` while playing, none while paused,
/// and at most one a second when SwiftUI asks for low-frequency updates (window in the background).
///
/// Every tick re-renders the window (about 25 ms on mbp2 in Release), so playback CPU follows how often the clocks
/// tick: 4 seek-bar ticks a second cost ~12%, one a second ~2%. Views tick no faster than they need, on a shared grid
/// (multiples of the interval since the reference date) so clocks with compatible intervals share render passes.
struct PlaybackClockSchedule: TimelineSchedule {
    var interval: TimeInterval
    var paused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        guard !paused else { return AnySequence([startDate]) }
        let step = mode == .lowFrequency ? max(interval, 1) : interval
        // Ticks fall on multiples of `step` since the reference date, so clocks with compatible intervals (0.5 s, 1 s)
        // tick together and share one render pass: each pass re-renders the window (~25 ms on mbp2).
        var next = Date(timeIntervalSinceReferenceDate: (startDate.timeIntervalSinceReferenceDate / step).rounded(.up) * step)
        if next <= startDate { next.addTimeInterval(step) }
        let aligned = next
        return AnySequence(sequence(first: startDate) { $0 < aligned ? aligned : $0.addingTimeInterval(step) })
    }
}

extension TimelineSchedule where Self == PlaybackClockSchedule {
    /// Ticks every `interval` seconds while playing (see ``PlaybackClockSchedule``).
    static func playback(every interval: TimeInterval, paused: Bool) -> PlaybackClockSchedule {
        PlaybackClockSchedule(interval: interval, paused: paused)
    }
}
