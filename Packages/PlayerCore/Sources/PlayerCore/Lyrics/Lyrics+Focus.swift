import Foundation

extension Lyrics {
    /// The part to highlight at a playback position (port of Android `findTimePart`, spec §9.4).
    ///
    /// - The current line is the last synced line starting at or before `position`; its end is its duration, or the
    ///   track end if unknown. Ranges are start-inclusive and end-exclusive.
    /// - Inside the line: the word containing `position` (focused), or the next word when between words (unfocused).
    /// - Before the first synced line, after a line ends, or on a blank line: the next non-blank line, unfocused
    ///   (the "anticipation" state), or `nil` if there is none.
    /// - `nil` when there are no synced lines or `position >= duration`.
    ///
    /// Both lookups are binary searches, O(log n). **Deviation:** Android binary-searches all lines, which assumes
    /// they are sorted by start time; that breaks when unsynced lines sit between synced ones or start times repeat.
    /// This searches only the synced lines and takes the last of equal start times (the earlier ones have duration
    /// 0). It also skips a blank first line when anticipating, where Android returns line 0 unconditionally.
    ///
    /// - Parameters:
    ///   - position: Playback position in seconds.
    ///   - duration: Track duration in seconds.
    public func focus(at position: TimeInterval, duration: TimeInterval) -> LyricsFocus? {
        guard let position = Self.milliseconds(position), let duration = Self.milliseconds(duration) else { return nil }
        return focus(atMilliseconds: position, durationMilliseconds: duration)
    }

    /// Index of the line to highlight or scroll to at a playback position: ``focus(at:duration:)``'s line.
    public func lineIndex(at position: TimeInterval, duration: TimeInterval) -> Int? {
        focus(at: position, duration: duration)?.lineIndex
    }

    func focus(atMilliseconds position: Int, durationMilliseconds duration: Int) -> LyricsFocus? {
        guard position < duration else { return nil }
        // Upper bound: the first synced line starting after `position`.
        let after = syncedLineIndices.partitionIndex { (lines[$0].startMilliseconds ?? .min) > position }
        guard after > 0 else {
            // Before the first synced line (or none at all, which gives nil).
            return syncedLineIndices.first.flatMap(anticipatedLine(from:))
        }
        let lineIndex = syncedLineIndices[after - 1]
        let line = lines[lineIndex]
        guard let start = line.startMilliseconds else { return nil } // unreachable: synced line
        let lineDuration = line.durationMilliseconds ?? max(0, duration.saturatingSubtract(start))
        if position >= start.saturatingAdd(lineDuration) || line.isBlank {
            return anticipatedLine(from: lineIndex + 1)
        }

        // Unsynced words compare as -1, as on Android (only possible in hand-built lines).
        let words = line.words
        let nextWord = words.partitionIndex { ($0.startMilliseconds ?? -1) > position }
        guard nextWord > 0 else { return LyricsFocus(lineIndex: lineIndex, wordIndex: 0, isFocused: false) }
        let previous = words[nextWord - 1]
        let previousStart = previous.startMilliseconds ?? -1
        let inPrevious = previousStart == position || previous.durationMilliseconds.map {
            position < previousStart.saturatingAdd($0)
        } ?? true
        if nextWord < words.count {
            return inPrevious
                ? LyricsFocus(lineIndex: lineIndex, wordIndex: nextWord - 1, isFocused: true)
                : LyricsFocus(lineIndex: lineIndex, wordIndex: nextWord, isFocused: false)
        }
        // After the last word's start: past its end on the last line means the lyrics are over.
        if !inPrevious && lineIndex == lines.count - 1 { return nil }
        return LyricsFocus(lineIndex: lineIndex, wordIndex: words.count - 1, isFocused: inPrevious)
    }

    /// The first non-blank line at or after `index`, unfocused.
    private func anticipatedLine(from index: Int) -> LyricsFocus? {
        let position = nonBlankLineIndices.partitionIndex { $0 >= index }
        guard position < nonBlankLineIndices.count else { return nil }
        return LyricsFocus(lineIndex: nonBlankLineIndices[position], wordIndex: 0, isFocused: false)
    }

    /// Seconds → whole milliseconds (rounded), clamped so huge or infinite values can't trap. `nil` for NaN.
    private static func milliseconds(_ seconds: TimeInterval) -> Int? {
        guard !seconds.isNaN else { return nil }
        let limit = 9e15 // ~285,000 years; exactly representable and far from Int's bounds
        return Int(min(max((seconds * 1000).rounded(), -limit), limit))
    }
}

private extension Array {
    /// Index of the first element for which `isAfter` is true, given that it is false for a prefix and true for the
    /// rest (`count` if never true). Binary search, O(log n).
    func partitionIndex(where isAfter: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let mid = low + (high - low) / 2
            if isAfter(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}

private extension Int {
    func saturatingAdd(_ other: Int) -> Int {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? (other > 0 ? .max : .min) : sum
    }

    func saturatingSubtract(_ other: Int) -> Int {
        let (difference, overflow) = subtractingReportingOverflow(other)
        return overflow ? (other < 0 ? .max : .min) : difference
    }
}
