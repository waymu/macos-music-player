import Foundation
import Testing
@testable import PlayerCore

extension Lyrics {
    /// Parses `text`, failing the test if it yields no lyrics.
    static func require(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> Lyrics {
        try #require(LyricsParser.parse(text), sourceLocation: sourceLocation)
    }

    /// Android's `findTimePart(position, trackDuration)` with millisecond arguments, through the public seconds API.
    func find(_ position: Int, _ duration: Int) -> LyricsFocus? {
        focus(at: TimeInterval(position) / 1000, duration: TimeInterval(duration) / 1000)
    }

    /// Start times of all lines (`nil` = unsynced).
    var starts: [Int?] { lines.map(\.startMilliseconds) }
    /// Durations of all lines (`nil` = unknown).
    var durations: [Int?] { lines.map(\.durationMilliseconds) }
    /// Texts of all lines.
    var texts: [String] { lines.map(\.text) }
}

extension LyricsFocus {
    /// `(line, word, focused)`, as the spec's tables write it.
    init(_ lineIndex: Int, _ wordIndex: Int, _ isFocused: Bool) {
        self.init(lineIndex: lineIndex, wordIndex: wordIndex, isFocused: isFocused)
    }
}

extension LyricsLine {
    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Lyrics embedded by `scripts/make-fixtures.sh` (the `SYNCED` and `PLAIN` variables, with `$'…'` escapes expanded).
enum FixtureLyrics {
    /// On "Aurora Fields/Northern Lights (2019)/01 Morning Light.mp3" (25 s long).
    static let synced = "[ti:Morning Light]\n[ar:Aurora Fields]\n[00:00.50]First light over the water\n"
        + "[00:04.00]Colors waking one by one\n[00:08.00]Hold the quiet, hold the morning\n"
        + "[00:12.00][00:20.00]Here comes the sun\n[00:16.00]Every shadow softly fading"
    /// On "Glass Harbor/Tidal/02 Paper Boats.m4a".
    static let plain = "Paper boats on a silver river\nCarry wishes out to sea\nIf the tide comes back tomorrow\n"
        + "Bring them home to me"
}
