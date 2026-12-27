import Foundation

/// Display formatting shared by the library views (UI spec B0 point 5, Android §13).
public enum Formatting {
    /// Placeholder for a missing artist (Android "Unknown author").
    public static let unknownArtist = String(localized: "Unknown Artist")

    /// The artist name, or ``unknownArtist`` when it is missing or empty.
    public static func artistName(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return unknownArtist }
        return name
    }

    /// A track or position time: `m:ss`, or `h:mm:ss` from one hour (truncated, like Android).
    /// Negative and non-finite values show as `0:00`.
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = safeSeconds(seconds)
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        let ss = secs < 10 ? "0\(secs)" : "\(secs)"
        guard hours > 0 else { return "\(minutes):\(ss)" }
        return "\(hours):\(minutes < 10 ? "0\(minutes)" : "\(minutes)"):\(ss)"
    }

    /// A long total, abbreviated: "1 hr, 12 min", "45 min", "30 sec".
    public static func totalDuration(_ seconds: TimeInterval) -> String {
        let total = safeSeconds(seconds.rounded())
        let units: Set<Duration.UnitsFormatStyle.Unit> = total < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(total).formatted(.units(allowed: units, width: .abbreviated))
    }

    /// Whole seconds for display: negative and non-finite values are 0, absurd ones are capped (never traps).
    private static func safeSeconds(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, 1e12))
    }

    /// "1 song", "5,234 songs".
    public static func songCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) song](inflect: true)").characters)
    }

    /// "1 album", "421 albums".
    public static func albumCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) album](inflect: true)").characters)
    }

    /// "1 artist", "312 artists".
    public static func artistCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) artist](inflect: true)").characters)
    }

    /// "1 queue", "4 queues".
    public static func queueCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) queue](inflect: true)").characters)
    }

    /// "1 genre", "38 genres".
    public static func genreCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) genre](inflect: true)").characters)
    }

    /// A file size, e.g. "4.2 MB".
    public static func fileSize(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    /// Joins the non-empty parts with " · ", e.g. `subtitle("12 songs", nil, "48 min")` → "12 songs · 48 min".
    public static func subtitle(_ parts: String?...) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Artist row subtitle: "12 songs · 3 albums", each part only if non-zero (Android §3.4).
    public static func artistSummary(_ artist: Artist) -> String {
        subtitle(
            artist.trackCount > 0 ? songCount(artist.trackCount) : nil,
            artist.albumCount > 0 ? albumCount(artist.albumCount) : nil
        )
    }

    /// Song count and total time, e.g. "38 songs · 2 hr, 14 min" (the time only if non-zero).
    public static func songsSummary(count: Int, duration: TimeInterval) -> String {
        subtitle(songCount(count), duration >= 1 ? totalDuration(duration) : nil)
    }

    /// A queue's subtitle: "11 songs · 48 min", ending in "· Edited" when the user changed it, so playing its
    /// list again makes a new queue (docs/design/queues.md).
    public static func queueSummary(count: Int, duration: TimeInterval, isEdited: Bool) -> String {
        subtitle(songsSummary(count: count, duration: duration), isEdited ? String(localized: "Edited") : nil)
    }
}
