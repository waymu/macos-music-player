import os

/// Shared loggers. Use `Log.playback.error("…")` etc.; never `print` in shipping code.
///
/// Diagnose a user's issue from the unified log alone (see docs/HANDOFF.md › Diagnosing):
/// `log show --last 1h --info --debug --predicate 'subsystem == "dev.simplemusicplayer"'`.
/// Privacy: errors, counts, durations and file *names* are `.public`; full paths stay private.
/// Never log from real-time audio callbacks or per-frame code.
public enum Log {
    public static let subsystem = "dev.simplemusicplayer"
    /// Launch phases, termination, Open With.
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let playback = Logger(subsystem: subsystem, category: "playback")
    public static let library = Logger(subsystem: subsystem, category: "library")
    public static let database = Logger(subsystem: subsystem, category: "database")
    public static let ui = Logger(subsystem: subsystem, category: "ui")
    public static let downloads = Logger(subsystem: subsystem, category: "downloads")
    /// Tag writes (Get Info, batch edits).
    public static let tags = Logger(subsystem: subsystem, category: "tags")
    /// Waveform analysis, the waveform cache and on-demand sample reads.
    public static let waveform = Logger(subsystem: subsystem, category: "waveform")
    /// The update notifier: check start, result, errors.
    public static let updates = Logger(subsystem: subsystem, category: "updates")
    /// Intervals for launch, scans, index builds and searches (Instruments › Points of Interest).
    public static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)
}
