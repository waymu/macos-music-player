import Foundation

/// Display formatting.
public enum Formatting {
    /// A file length or position: `m:ss`, or `h:mm:ss` from one hour (truncated). Negative and non-finite values show
    /// as `0:00`.
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = safeSeconds(seconds)
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        let ss = secs < 10 ? "0\(secs)" : "\(secs)"
        guard hours > 0 else { return "\(minutes):\(ss)" }
        return "\(hours):\(minutes < 10 ? "0\(minutes)" : "\(minutes)"):\(ss)"
    }

    /// Whole seconds for display: negative and non-finite values are 0, absurd ones are capped (never traps).
    private static func safeSeconds(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, 1e12))
    }

    /// "1 file", "8 files".
    public static func fileCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) file](inflect: true)").characters)
    }

    /// "1 loop", "3 loops".
    public static func loopCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) loop](inflect: true)").characters)
    }
}
