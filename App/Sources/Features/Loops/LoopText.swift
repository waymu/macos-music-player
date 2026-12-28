import Foundation
import PlayerCore

/// Pure text, parsing and number rules of the Loops UI (docs/design/ab-repeat.md §3, §5, §7).
///
/// No SwiftUI and no player access: every function maps plain values to plain values, so the rules can
/// be unit-tested. Copy is final English from the spec and goes through the String Catalog.
enum LoopText {
    /// Longest loop name (spec §6).
    static let maximumNameLength = 60
    /// Step of the − / + buttons on Start and End, and the drag snap.
    static let timeStep: TimeInterval = 0.1

    // MARK: Times

    /// A row time, "0:42" or "1:02:03" (whole seconds, truncated like the rest of the app).
    static func time(_ seconds: TimeInterval) -> String {
        Formatting.duration(seconds)
    }

    /// An editor time to a tenth of a second: "0:42.3", "1:02:03.4" (rounded to the nearest tenth).
    static func preciseTime(_ seconds: TimeInterval, locale: Locale = .current) -> String {
        let tenths = seconds.isFinite ? max(0, Int((seconds * 10).rounded())) : 0
        let total = tenths / 10
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        let separator = locale.decimalSeparator ?? "."
        let fraction = "\(separator)\(tenths % 10)"
        guard hours > 0 else { return "\(minutes):\(twoDigits(secs))\(fraction)" }
        return "\(hours):\(twoDigits(minutes)):\(twoDigits(secs))\(fraction)"
    }

    /// "0:42 – 1:05" (row).
    static func range(_ section: LoopSection) -> String {
        String(localized: "\(time(section.start)) – \(time(section.end))", comment: "Loop row: start – end")
    }

    /// "0:42.3 – 1:05.5" (floating label while dragging on the timeline).
    static func preciseRange(_ start: TimeInterval, _ end: TimeInterval, locale: Locale = .current) -> String {
        String(localized: "\(preciseTime(start, locale: locale)) – \(preciseTime(end, locale: locale))", comment: "Timeline drag label: start – end")
    }

    // MARK: Plays and pauses

    /// "Once", "3 times", "Forever".
    static func plays(_ count: Int?) -> String {
        guard let count else { return String(localized: "Forever", comment: "Loop plays until the user moves on") }
        if count == 1 { return String(localized: "Once", comment: "Loop plays one time") }
        return String(localized: "\(count) times", comment: "Loop play count (plural; one = Once)")
    }

    /// "1 s", "1.5 s" (v2-simple.md copy).
    static func pause(_ seconds: TimeInterval) -> String {
        String(localized: "\(rounded(seconds).formatted(.number.precision(.fractionLength(0...1)))) s", comment: "A pause: \"1 s\", \"0.5 s\"")
    }

    /// "1 second", "1.5 seconds" (VoiceOver).
    static func spokenPause(_ seconds: TimeInterval) -> String {
        let value = rounded(seconds)
        let fraction: Duration.UnitsFormatStyle.FractionalPartDisplayStrategy = value == value.rounded() ? .hide : .show(length: 1)
        return Duration.milliseconds(Int64((value * 1000).rounded()))
            .formatted(.units(allowed: [.seconds], width: .wide, fractionalPart: fraction))
    }

    /// Row summary: "3 times · 1 sec pause", "Once · no pause", "Forever · 2 sec pause".
    static func summary(_ section: LoopSection) -> String {
        let plays = plays(section.repeatCount)
        guard section.pauseBetweenRepeats > 0 else {
            return String(localized: "\(plays) · no pause", comment: "Loop row summary without a pause")
        }
        return String(localized: "\(plays) · \(pause(section.pauseBetweenRepeats)) pause", comment: "Loop row summary: plays · pause")
    }

    /// Parses a typed pause in seconds ("1.5", "1,5", "2 sec"); `nil` unless within 0…60.
    static func parsePause(_ text: String, locale: Locale = .current) -> TimeInterval? {
        var value = normalizeDecimal(text.trimmingCharacters(in: .whitespaces), locale: locale)
        while let last = value.last, !last.isASCIIDigit { value.removeLast() }
        guard let seconds = decimal(value.trimmingCharacters(in: .whitespaces)), LoopSection.pauseRange.contains(seconds) else { return nil }
        return rounded(seconds)
    }

    /// Parses a typed play count; `nil` unless a whole number within 1…99.
    static func parsePlays(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.allSatisfy(\.isASCIIDigit), let count = Int(trimmed),
              LoopSection.repeatCountRange.contains(count) else { return nil }
        return count
    }

    /// − / + on a pause go to the previous / next whole second, within 0…60.
    static func nudgedPause(_ seconds: TimeInterval, up: Bool) -> TimeInterval {
        let next = up ? (seconds + 1e-9).rounded(.down) + 1 : (seconds - 1e-9).rounded(.up) - 1
        return min(max(next, LoopSection.pauseRange.lowerBound), LoopSection.pauseRange.upperBound)
    }

    /// Whole seconds of a countdown, rounded up ("in 1 sec" for 0.2 s); `nil` when nothing is left.
    static func countdownSeconds(_ remaining: TimeInterval?) -> Int? {
        guard let remaining, remaining > 0.001 else { return nil }
        return Int(remaining.rounded(.up))
    }

    /// Snaps a time to the 0.1 s grid used by drags.
    static func snapped(_ seconds: TimeInterval) -> TimeInterval {
        (seconds / timeStep).rounded() * timeStep
    }

    // MARK: Names

    /// "Loop 3": the name of an unnamed loop at 1-based `position` in time order.
    static func defaultName(position: Int) -> String {
        String(localized: "Loop \(position)", comment: "Name of an unnamed loop; N is its position in time order")
    }

    static func name(of section: LoopSection, position: Int) -> String {
        section.name ?? defaultName(position: position)
    }

    // MARK: Editor rules

    /// A loop that starts at or after the song's end (§8); kept, dimmed, and skipped in playback.
    static func isPastEnd(_ section: LoopSection, duration: TimeInterval) -> Bool {
        duration > 0 && section.start >= duration
    }

    // MARK: Accessibility and confirmations

    /// "1 loop", "3 loops".
    static func loopCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) loop](inflect: true)").characters)
    }

    static func announcementStartMarked(_ start: TimeInterval) -> String {
        String(localized: "Start marked at \(time(start))", comment: "VoiceOver announcement")
    }

    // MARK: Helpers

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    private static func rounded(_ seconds: TimeInterval) -> TimeInterval {
        (seconds * 10).rounded() / 10
    }

    /// Replaces the locale's decimal separator with ".".
    private static func normalizeDecimal(_ text: String, locale: Locale) -> String {
        guard let separator = locale.decimalSeparator, separator != "." else { return text }
        return text.replacingOccurrences(of: separator, with: ".")
    }

    /// A plain non-negative decimal ("42", "5.25", ".5"); no signs, exponents or grouping.
    private static func decimal(_ text: String) -> Double? {
        guard !text.isEmpty, text.filter({ $0 == "." }).count <= 1,
              text.allSatisfy({ $0.isASCIIDigit || $0 == "." }), text != "." else { return nil }
        return Double(text.hasPrefix(".") ? "0" + text : text)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
