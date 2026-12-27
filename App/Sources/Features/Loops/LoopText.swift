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
    /// Step of ⌥-click / ⇧↑↓ on Start and End.
    static let largeTimeStep: TimeInterval = 1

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

    /// Parses a typed time: "42", "1:05", "1:05.25", "1:02:03.4", with "." or the locale's decimal
    /// separator. Returns `nil` for anything else (negative, letters, "1:75").
    static func parseTime(_ text: String, locale: Locale = .current) -> TimeInterval? {
        let normalized = normalizeDecimal(text.trimmingCharacters(in: .whitespaces), locale: locale)
        let parts = normalized.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(parts.count), let last = parts.last, let seconds = decimal(last) else { return nil }
        var wholeParts: [Int] = []
        for part in parts.dropLast() {
            // At most 6 digits per part, so the arithmetic below can't overflow.
            guard !part.isEmpty, part.count <= 6, part.allSatisfy(\.isASCIIDigit), let value = Int(part) else { return nil }
            wholeParts.append(value)
        }
        if !wholeParts.isEmpty, seconds >= 60 { return nil }
        if wholeParts.count == 2, wholeParts[1] >= 60 { return nil }
        let minutes = wholeParts.reduce(0) { $0 * 60 + $1 }
        return TimeInterval(minutes * 60) + seconds
    }

    // MARK: Plays and pauses

    /// "Once", "3 times", "Forever".
    static func plays(_ count: Int?) -> String {
        guard let count else { return String(localized: "Forever", comment: "Loop plays until the user moves on") }
        if count == 1 { return String(localized: "Once", comment: "Loop plays one time") }
        return String(localized: "\(count) times", comment: "Loop play count (plural; one = Once)")
    }

    /// "1 sec", "1.5 sec".
    static func pause(_ seconds: TimeInterval) -> String {
        let value = rounded(seconds)
        let fraction: Duration.UnitsFormatStyle.FractionalPartDisplayStrategy = value == value.rounded() ? .hide : .show(length: 1)
        return Duration.milliseconds(Int64((value * 1000).rounded()))
            .formatted(.units(allowed: [.seconds], width: .abbreviated, fractionalPart: fraction))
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

    /// A typed name trimmed and cut to 60 characters; `nil` (back to "Loop N") when empty.
    static func sanitizedName(_ text: String) -> String? {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNameLength))
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Editor rules

    /// Allowed starts: from 0:00 to half a second before the end.
    static func startRange(of section: LoopSection) -> ClosedRange<TimeInterval> {
        0...max(0, section.end - LoopSection.minimumLength)
    }

    /// Allowed ends: from half a second after the start to the song's end.
    static func endRange(of section: LoopSection, duration: TimeInterval) -> ClosedRange<TimeInterval> {
        let lower = section.start + LoopSection.minimumLength
        return lower...max(lower, duration > 0 ? duration : section.end)
    }

    /// "Start must be before 1:05.5".
    static func startTooLate(end: TimeInterval) -> String {
        String(localized: "Start must be before \(preciseTime(end))", comment: "Invalid typed loop start")
    }

    /// "End must be after 0:42.3".
    static func endTooEarly(start: TimeInterval) -> String {
        String(localized: "End must be after \(preciseTime(start))", comment: "Invalid typed loop end")
    }

    /// A loop that starts at or after the song's end (§8); kept, dimmed, and skipped in playback.
    static func isPastEnd(_ section: LoopSection, duration: TimeInterval) -> Bool {
        duration > 0 && section.start >= duration
    }

    // MARK: Accessibility and confirmations

    /// "Chorus, 0:42 to 1:05, 3 times, 1 second pause"; with `precise`, tenths ("0:42.3 to 1:05.5", the waveform's loops).
    static func spokenRow(name: String, section: LoopSection, precise: Bool = false) -> String {
        let pause = section.pauseBetweenRepeats > 0
            ? String(localized: "\(spokenPause(section.pauseBetweenRepeats)) pause", comment: "VoiceOver: pause between plays")
            : String(localized: "no pause", comment: "VoiceOver: no pause between plays")
        let (start, end) = precise ? (preciseTime(section.start), preciseTime(section.end)) : (time(section.start), time(section.end))
        return String(
            localized: "\(name), \(start) to \(end), \(plays(section.repeatCount)), \(pause)",
            comment: "VoiceOver label of a loop row"
        )
    }

    /// The Loops header's subtitle for a song without loops.
    static let noLoops = String(localized: "No loops", comment: "Loops panel header: the song has no loops")

    /// "1 loop", "3 loops".
    static func loopCount(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) loop](inflect: true)").characters)
    }

    /// Timeline value: "3 loops, playing Chorus" or "3 loops".
    static func timelineValue(count: Int, playingName: String?) -> String {
        guard let playingName else { return loopCount(count) }
        return String(localized: "\(loopCount(count)), playing \(playingName)", comment: "VoiceOver value of the loops timeline")
    }

    static func deleteAllTitle(songTitle: String) -> String {
        String(localized: "Delete all loops in “\(songTitle)”?", comment: "Delete All Loops alert title")
    }

    static func deleteAllMessage(count: Int) -> String {
        String(localized: "This deletes \(loopCount(count)).", comment: "Delete All Loops alert text")
    }

    static func announcementAdded(_ section: LoopSection) -> String {
        String(localized: "Loop added, \(time(section.start)) to \(time(section.end))", comment: "VoiceOver announcement")
    }

    static func announcementStartMarked(_ start: TimeInterval) -> String {
        String(localized: "Start marked at \(time(start))", comment: "VoiceOver announcement")
    }

    /// "Started at 0:42.3 — click Set End when the part ends."
    static func markingHint(start: TimeInterval) -> String {
        String(localized: "Started at \(preciseTime(start)) — click Set End when the part ends.", comment: "Hint while a loop start is marked")
    }

    static let tooShortHint = String(localized: "Too short — a loop needs at least half a second.", comment: "Set End made a loop under 0.5 s")

    /// The panel title's help tag: what loops are for and how to make one (the empty state keeps to one line).
    static let howTo = String(
        localized: """
        Pick parts of a song to hear again, like a chorus, a guitar solo, or a sentence in a language lesson. \
        Click Set Start when the part begins and Set End when it ends, or drag across the waveform and click Add Loop. \
        Each part plays as many times as you like, then the next part plays.
        """,
        comment: "Help tag on the Loops panel's title"
    )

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
