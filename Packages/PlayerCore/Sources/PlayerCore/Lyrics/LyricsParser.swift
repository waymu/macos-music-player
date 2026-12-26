/// Parses embedded lyrics text into ``Lyrics``. Port of Android's `LyricsParser` (spec §9.3), as a total
/// hand-written scanner: it never fails, and text it can't interpret stays as literal text.
///
/// Supported syntax:
/// - Plain text: every line is unsynced.
/// - LRC line times: `[mm:ss]`, `[mm:ss.f]` to `[mm:ss.ffff]`, `[mm:ss:ff]` and `[h:mm:ss.ff]`. A line can have
///   several (`[00:12.00][00:20.00]Chorus` gives one line per time). A time tag mid-line starts a new line, and a
///   time tag ending a line (`[t1]text[t2]`) sets that line's end.
/// - Enhanced LRC word times: `<mm:ss.ff>word`. A trailing `<t>` sets the line's end.
/// - `[offset:±ms]` (the first one counts; positive shows lyrics earlier). Offset lines are dropped.
/// - Singer roles: a leading `NAME:` prefix (ASCII letters/digits) gives the line a ``LyricsLine/roleIndex``.
///
/// Like Android, ID tags such as `[ti:…]`, `[ar:…]`, `[al:…]`, `[by:…]` and `[length:…]` are **not** interpreted:
/// they are kept as unsynced text lines, which sort to the top. The ported Android tests depend on this (they index
/// lines after the metadata), so it is kept for parity.
public enum LyricsParser {
    /// Parses lyrics text.
    ///
    /// - Returns: `nil` when there is nothing to show: blank (empty or whitespace-only) text, or text made only of
    ///   `[offset:]` lines. **Deviation:** Android returns one blank line for whitespace-only text.
    public static func parse(_ text: String) -> Lyrics? {
        let body = Chars.trimmed(Array(text.utf16)[...])
        guard !body.isEmpty else { return nil }
        let rawLines = splitLines(body)
        var builder = LineBuilder(offset: rawLines.lazy.compactMap(offsetTag(in:)).first ?? 0)
        for rawLine in rawLines where offsetTag(in: rawLine) == nil {
            builder.process(Array(rawLine))
        }
        let lines = finalize(builder.lines)
        return lines.isEmpty ? nil : Lyrics(lines: lines)
    }

    /// Splits on `\r?\n` (a lone `\r` does not split).
    private static func splitLines(_ units: ArraySlice<UInt16>) -> [ArraySlice<UInt16>] {
        units.split(separator: Chars.lineFeed, omittingEmptySubsequences: false).map { line in
            line.last == Chars.carriageReturn ? line.dropLast() : line
        }
    }

    /// Sorts the lines by time and computes line and word durations (Android `finalizeLines`).
    private static func finalize(_ drafts: [DraftLine]) -> [LyricsLine] {
        // Sort key: the latest synced start at or before the line, so unsynced lines stick to the synced line above
        // them and leading unsynced lines (key -1) stay at the top. Ties keep the original order.
        var lastSynced = -1
        let keys = drafts.map { draft in
            if let start = draft.start { lastSynced = start }
            return lastSynced
        }
        let order = drafts.indices.sorted { (keys[$0], $0) < (keys[$1], $1) }

        var lines: [LyricsLine] = []
        lines.reserveCapacity(drafts.count)
        var nextSynced: Int?
        for draft in order.reversed().map({ drafts[$0] }) {
            // An explicit end marker beats the distance to the next synced line. All times are >= 0, so the
            // differences below can't overflow, and `start + duration` is one of the two times.
            let durationFromNext: Int? = if let next = nextSynced, let start = draft.start { max(0, next - start) } else { nil }
            let duration = draft.duration ?? durationFromNext
            let end: Int? = if let start = draft.start, let duration { start + duration } else { nil }
            let words = draft.words.indices.map { index in
                let word = draft.words[index]
                let next = index + 1 < draft.words.count ? draft.words[index + 1].start : end
                let wordDuration: Int? = if let next, let start = word.start { max(0, next - start) } else { nil }
                return LyricsWord(text: word.text, startMilliseconds: word.start, durationMilliseconds: wordDuration)
            }
            if let start = draft.start { nextSynced = start }
            lines.append(LyricsLine(words: words, startMilliseconds: draft.start, durationMilliseconds: duration,
                                    roleIndex: draft.role))
        }
        return lines.reversed()
    }
}

extension LyricsParser {
    struct DraftWord {
        var text: String
        var start: Int?
    }

    struct DraftLine {
        var words: [DraftWord]
        var start: Int?
        var duration: Int?
        var role: Int
    }

    /// Turns raw lines into unsorted draft lines (Android `processLines` / `createLyricsLines`).
    struct LineBuilder {
        /// Global `[offset:]` in ms, subtracted from every time tag.
        let offset: Int
        private(set) var lines: [DraftLine] = []
        /// Role name (uppercased) → role index, shared across the whole text.
        private var roles: [String: Int] = [:]

        init(offset: Int) {
            self.offset = offset
        }

        mutating func process(_ raw: [UInt16]) {
            let role = roleIndex(of: raw)
            var starts: [Int] = []
            var text: [UInt16] = []
            var hasNonWhitespace = false
            var flushed = false
            var index = 0
            while index < raw.count {
                if raw[index] == Chars.openBracket,
                   let tag = TimeTag.parse(raw, from: index + 1, close: Chars.closeBracket) {
                    let time = adjusted(tag.milliseconds)
                    if hasNonWhitespace && !starts.isEmpty {
                        // A time tag after some text starts a new line and ends the current one.
                        emit(starts: starts, text: text, trailingEnd: time, role: role)
                        starts = []
                        text = []
                        hasNonWhitespace = false
                        flushed = true
                    }
                    starts.append(time)
                    index = tag.closeIndex + 1
                    continue
                }
                text.append(raw[index])
                if !Chars.isWhitespace(raw[index]) { hasNonWhitespace = true }
                index += 1
            }

            if starts.isEmpty {
                emit(starts: [nil], text: text, trailingEnd: nil, role: role) // unsynced (or blank) line
            } else if !Chars.isBlank(text) || !flushed {
                emit(starts: starts, text: text, trailingEnd: nil, role: role)
            } else {
                // `[t1]text[t2]`: the last tag only marks where the previous segment ends.
                let end = starts.removeLast()
                if !starts.isEmpty { emit(starts: starts, text: [], trailingEnd: end, role: role) }
            }
        }

        /// `max(0, time - offset)`, saturating instead of overflowing on absurd offsets.
        private func adjusted(_ time: Int) -> Int {
            let (difference, overflow) = time.subtractingReportingOverflow(offset)
            return overflow ? (offset < 0 ? .max : 0) : max(0, difference)
        }

        /// Splits `text` into `<time>` words and appends one line per start time (multi-timestamp lines).
        private mutating func emit(starts: [Int?], text: [UInt16], trailingEnd: Int?, role: Int) {
            var parts: [DraftWord] = []
            var lastWordTime: Int?
            var trailingTag: Int? // a `<t>` followed only by whitespace: the line's end
            var current: [UInt16] = []
            var index = 0
            while index < text.count {
                if text[index] == Chars.lessThan,
                   let tag = TimeTag.parse(text, from: index + 1, close: Chars.greaterThan) {
                    if !current.isEmpty { parts.append(DraftWord(text: Chars.string(current), start: lastWordTime)) }
                    current = []
                    lastWordTime = adjusted(tag.milliseconds)
                    trailingTag = lastWordTime
                    index = tag.closeIndex + 1
                    continue
                }
                current.append(text[index])
                if !Chars.isWhitespace(text[index]) { trailingTag = nil }
                index += 1
            }
            if !Chars.isBlank(current) { // a trailing blank part is dropped
                parts.append(DraftWord(text: Chars.string(current), start: lastWordTime))
                trailingTag = nil
            }

            // Quirk (kept): a line made only of word tags has no parts and keeps its literal text as one word.
            let wholeText = parts.isEmpty && !Chars.isBlank(text) ? Chars.string(text) : nil
            for (index, start) in starts.enumerated() {
                let words = if let wholeText {
                    [DraftWord(text: wholeText, start: start)]
                } else {
                    // Quirk (kept): word times are absolute, so every copy of a multi-timestamp line shares them.
                    parts.map { DraftWord(text: $0.text, start: $0.start ?? start) }
                }
                let end = index == starts.count - 1 ? (trailingEnd ?? trailingTag) : trailingTag
                let duration: Int? = if let start, let end { max(0, end - start) } else { nil }
                lines.append(DraftLine(words: words, start: start, duration: duration, role: role))
            }
        }

        /// Role of a line: strip valid `[time]` tags, trim leading whitespace, then match `^([A-Za-z0-9]+):`.
        /// New names (case-insensitive) get the next index. Quirk (kept): unsynced `Chorus: …` lines get a role too.
        private mutating func roleIndex(of raw: [UInt16]) -> Int {
            var name: [UInt16] = []
            var index = 0
            while index < raw.count {
                let unit = raw[index]
                if unit == Chars.openBracket,
                   let tag = TimeTag.parse(raw, from: index + 1, close: Chars.closeBracket) {
                    index = tag.closeIndex + 1
                    continue
                }
                if name.isEmpty && Chars.isWhitespace(unit) {
                    index += 1
                    continue
                }
                if Chars.isASCIIAlphanumeric(unit) {
                    name.append(unit)
                    index += 1
                    continue
                }
                guard unit == Chars.colon, !name.isEmpty else { return 0 }
                let key = Chars.string(name).uppercased()
                if let role = roles[key] { return role }
                let role = roles.count + 1
                roles[key] = role
                return role
            }
            return 0
        }
    }
}
