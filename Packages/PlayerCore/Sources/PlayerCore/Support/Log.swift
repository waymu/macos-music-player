import os

/// Shared loggers. Use `Log.playback.error("…")` etc.; never `print` in shipping code.
///
/// Diagnose a user's issue from the unified log alone (README › Troubleshooting):
/// `log show --last 1h --info --debug --predicate 'subsystem == "io.github.waymu.abloopplayer"'`.
/// Privacy: errors, counts, durations and file *names* are `.public`; full paths stay private.
/// Never log from real-time audio callbacks or per-frame code.
public enum Log {
    public static let subsystem = "io.github.waymu.abloopplayer"
    /// Launch phases, termination, the saved state.
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let playback = Logger(subsystem: subsystem, category: "playback")
    /// Opening and reading folders, bookmarks.
    public static let folders = Logger(subsystem: subsystem, category: "folders")
    public static let ui = Logger(subsystem: subsystem, category: "ui")
    /// Waveform analysis, the waveform cache and on-demand sample reads.
    public static let waveform = Logger(subsystem: subsystem, category: "waveform")
    /// The update notifier: check start, result, errors.
    public static let updates = Logger(subsystem: subsystem, category: "updates")
    /// Intervals for launch and folder reads (Instruments › Points of Interest).
    public static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)
}
