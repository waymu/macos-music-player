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
        let total = seconds.isFinite ? max(0, Int(seconds)) : 0
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        let ss = secs < 10 ? "0\(secs)" : "\(secs)"
        guard hours > 0 else { return "\(minutes):\(ss)" }
        return "\(hours):\(minutes < 10 ? "0\(minutes)" : "\(minutes)"):\(ss)"
    }

    /// A long total, abbreviated: "1 hr, 12 min", "45 min", "30 sec".
    public static func totalDuration(_ seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded())) : 0
        let units: Set<Duration.UnitsFormatStyle.Unit> = total < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(total).formatted(.units(allowed: units, width: .abbreviated))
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
}
