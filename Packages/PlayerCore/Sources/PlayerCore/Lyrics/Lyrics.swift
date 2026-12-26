import Foundation

/// Lyrics parsed from a track's embedded lyrics tag by ``LyricsParser``: plain text, LRC (`[mm:ss.xx]` line times)
/// or enhanced LRC (`<mm:ss.xx>` word times). Port of Android's `LyricsText` (spec §9.2).
///
/// Synced and unsynced lines can be mixed; "synced" is decided per line. Lines are in display order, sorted by time:
/// unsynced lines before the first synced line stay at the top in their original order, and every other unsynced line
/// sticks to the synced line before it. Use ``focus(at:duration:)`` to find the part to highlight during playback.
public struct Lyrics: Sendable, Hashable {
    /// All lines in display order. Blank lines are kept (lines with no words) and render as empty rows.
    public let lines: [LyricsLine]
    /// Indices of the synced lines. Their start times are non-decreasing, which makes the current-line lookup O(log n).
    let syncedLineIndices: [Int]
    /// Indices of the lines with at least one non-blank word: the lines that can be "anticipated".
    let nonBlankLineIndices: [Int]

    /// Creates lyrics from lines that are already in display order.
    ///
    /// - Precondition: the start times of the synced lines are non-decreasing in array order (as ``LyricsParser``
    ///   produces them); the current-line lookup depends on it.
    public init(lines: [LyricsLine]) {
        var synced: [Int] = []
        var nonBlank: [Int] = []
        for (index, line) in lines.enumerated() {
            if line.startMilliseconds != nil { synced.append(index) }
            if !line.isBlank { nonBlank.append(index) }
        }
        assert(
            zip(synced, synced.dropFirst()).allSatisfy {
                (lines[$0].startMilliseconds ?? 0) <= (lines[$1].startMilliseconds ?? 0)
            },
            "Synced lyrics lines must be sorted by start time"
        )
        self.lines = lines
        self.syncedLineIndices = synced
        self.nonBlankLineIndices = nonBlank
    }

    /// Whether any line has a start time, so a current line can be highlighted (Android `isHighlightAvailable`).
    public var isSynced: Bool { !syncedLineIndices.isEmpty }
}

/// One displayed line of ``Lyrics``.
public struct LyricsLine: Sendable, Hashable {
    /// The line's words. Empty for a blank line. A plain (non-enhanced) line is a single word holding the whole text.
    public let words: [LyricsWord]
    /// The words concatenated with no separator. Not trimmed: a singer prefix such as `"M: "` stays in the text.
    public let text: String
    /// Start time in milliseconds, or `nil` for an unsynced line.
    public let startMilliseconds: Int?
    /// Duration in milliseconds, or `nil` if unknown. It comes from an end marker (`[t1]text[t2]` or a trailing
    /// `<t>`), else from the next synced line's start; the last synced line usually has none.
    public let durationMilliseconds: Int?
    /// Singer role: `0` for none, otherwise the 1-based order in which the role prefix (e.g. `"M:"`, matched
    /// case-insensitively) first appeared in the lyrics. The UI tints the highlight by role.
    public let roleIndex: Int

    /// Creates a line. The words' UTF-16 ranges are (re)computed for their position in this line.
    public init(words: [LyricsWord], startMilliseconds: Int?, durationMilliseconds: Int?, roleIndex: Int = 0) {
        var placed = words
        var offset = 0
        for index in placed.indices {
            let utf16 = placed[index].text.utf16
            let end = offset + utf16.count
            placed[index].utf16Range = offset ..< end
            placed[index].trimmedUTF16Range = offset ..< end - LyricsParser.Chars.trailingWhitespaceCount(utf16)
            offset = end
        }
        self.words = placed
        self.text = words.map(\.text).joined()
        self.startMilliseconds = startMilliseconds
        self.durationMilliseconds = durationMilliseconds
        self.roleIndex = roleIndex
    }

    /// Whether the line has a start time.
    public var isSynced: Bool { startMilliseconds != nil }

    /// Start time in seconds (for seeking), or `nil` for an unsynced line.
    public var startTime: TimeInterval? { startMilliseconds.map { TimeInterval($0) / 1000 } }

    /// Whether every word is blank (or there are none). Blank lines are never highlighted.
    public var isBlank: Bool { words.allSatisfy(\.isBlank) }
}

/// A run of text inside a ``LyricsLine`` with its own timing (enhanced LRC `<mm:ss.xx>word`).
public struct LyricsWord: Sendable, Hashable {
    /// The word's text, not trimmed (it usually carries its trailing space).
    public let text: String
    /// Start time in milliseconds (absolute track time), or `nil` for an unsynced word.
    public let startMilliseconds: Int?
    /// Duration in milliseconds (until the next word, or the line's end for the last word), or `nil` if unknown.
    public let durationMilliseconds: Int?
    /// UTF-16 offsets of the word in ``LyricsLine/text`` (Android `charStartIndex ..< charEndIndex`).
    public fileprivate(set) var utf16Range: Range<Int>
    /// ``utf16Range`` without trailing whitespace: the span the highlight covers (Android
    /// `charStartIndex ..< trimmedCharEndIndex`).
    public fileprivate(set) var trimmedUTF16Range: Range<Int>

    /// Creates a word. Its UTF-16 ranges are relative to the word itself until it is placed in a ``LyricsLine``.
    public init(text: String, startMilliseconds: Int?, durationMilliseconds: Int?) {
        self.text = text
        self.startMilliseconds = startMilliseconds
        self.durationMilliseconds = durationMilliseconds
        let utf16 = text.utf16
        self.utf16Range = 0 ..< utf16.count
        self.trimmedUTF16Range = 0 ..< utf16.count - LyricsParser.Chars.trailingWhitespaceCount(utf16)
    }

    /// Start time in seconds (for seeking), or `nil` for an unsynced word.
    public var startTime: TimeInterval? { startMilliseconds.map { TimeInterval($0) / 1000 } }

    /// Whether the text is empty or whitespace only.
    public var isBlank: Bool { LyricsParser.Chars.isBlank(text.utf16) }
}

/// The part of the lyrics to highlight at a playback position (Android `FocusLyricsPart`).
public struct LyricsFocus: Sendable, Hashable {
    /// Index into ``Lyrics/lines``.
    public var lineIndex: Int
    /// Index into that line's ``LyricsLine/words``.
    public var wordIndex: Int
    /// `true` when the position is inside the word (strong highlight); `false` when the word or line is only coming
    /// up next (the "anticipation" state, weak highlight).
    public var isFocused: Bool

    public init(lineIndex: Int, wordIndex: Int, isFocused: Bool) {
        self.lineIndex = lineIndex
        self.wordIndex = wordIndex
        self.isFocused = isFocused
    }
}
