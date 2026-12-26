import os

/// Shared loggers. Use `Log.playback.error("…")` etc.; never `print` in shipping code.
public enum Log {
    public static let subsystem = "dev.simplemusicplayer"
    public static let playback = Logger(subsystem: subsystem, category: "playback")
    public static let library = Logger(subsystem: subsystem, category: "library")
    public static let database = Logger(subsystem: subsystem, category: "database")
    public static let ui = Logger(subsystem: subsystem, category: "ui")
    public static let downloads = Logger(subsystem: subsystem, category: "downloads")
}
