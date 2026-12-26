import Foundation
import Testing
@testable import PlayerCore

/// Our deliberate deviations from Android (§14.4 #12), extras the spec defines but no Android test covers, robustness,
/// and the fixture library's lyrics.
@Suite("Lyrics: extensions, robustness and fixtures")
struct LyricsExtensionTests {
    // MARK: Time tags

    @Test("hours: [h:mm:ss.ff] (deviation: Android has no hours)", arguments: [
        ("[01:02:03.45]", 3_723_450), // Android: 62450
        ("[1:00:00.00]", 3_600_000),
        ("[0:01:30.5]", 90500),
        ("[0:75:80.00]", 3_599_000),  // minutes and seconds capped at 59 when hours are present
        ("[1:00:00]", 60000),         // two separators stay m:ss:ff (colon as the fraction separator)
    ])
    func hours(tag: String, expected: Int) throws {
        #expect(try Lyrics.require(tag + "A").starts == [expected])
    }

    @Test("more than four number groups is not a time tag (deviation)")
    func tooManyGroups() throws {
        let lyrics = try Lyrics.require("[00:01:02:03.45]A")
        #expect(lyrics.starts == [nil])
        #expect(lyrics.texts == ["[00:01:02:03.45]A"])
    }

    @Test("fractions of 1-4+ digits are decimal (deviation for 4+)", arguments: [
        ("[00:10.1]", 10100),
        ("[00:10.12]", 10120),
        ("[00:10.123]", 10123),
        ("[00:10.1234]", 10123),
        ("[00:10.9999]", 10999),
        ("[00:10.123456789]", 10123),
        ("[00:10.05]", 10050),
        ("[00:10:5]", 10500),
    ])
    func fractions(tag: String, expected: Int) throws {
        #expect(try Lyrics.require(tag + "A").starts == [expected])
    }

    @Test("word tags use the same time grammar")
    func wordTagGrammar() throws {
        let lyrics = try Lyrics.require("[00:01.00]<00:01.0005>a <00:02.1234>b <0:00:03.5>c")
        #expect(lyrics.lines.first?.words.map(\.startMilliseconds) == [1000, 2123, 3500])
    }

    @Test("absurd numbers don't overflow")
    func absurdNumbers() throws {
        let lyrics = try Lyrics.require(
            "[99999999999999999999999:59.999]A\n[99999999999:99999999999:99999999999.99999999999]B\n"
                + "[00:01.00]<99999999999999999999:00>C"
        )
        #expect(lyrics.lines.count == 3)
        #expect(lyrics.isSynced)
        _ = lyrics.find(1000, 60000)
    }

    // MARK: Current part lookup (deviation: correct binary search)

    @Test("unsynced lines between synced ones don't break the lookup")
    func unsyncedBetweenSynced() throws {
        let lyrics = try Lyrics.require("[00:10.00]A\nx\ny\nz\n[00:20.00]B")
        #expect(lyrics.starts == [10000, nil, nil, nil, 20000])
        #expect(lyrics.find(15000, 60000) == LyricsFocus(0, 0, true)) // Android: (4, 0, false)
        #expect(lyrics.find(20000, 60000) == LyricsFocus(4, 0, true))
        #expect(lyrics.find(5000, 60000) == LyricsFocus(0, 0, false))
    }

    @Test("duplicate timestamps resolve to the later line")
    func duplicateTimestamps() throws {
        let lyrics = try Lyrics.require("[00:10.00]A\n[00:10.00]B")
        #expect(lyrics.durations == [0, nil]) // the earlier duplicate gets duration 0
        #expect(lyrics.find(10000, 60000) == LyricsFocus(1, 0, true)) // Android: (1, 0, false)
    }

    @Test("adv1 starts with duplicate [00:00.00] lines (one blank)")
    func adv1Start() throws {
        let lyrics = try Lyrics.require(AndroidLyricsFixtures.rawLyricsAdv1)
        #expect(lyrics.find(0, 360_000) == LyricsFocus(2, 0, false))
        #expect(lyrics.find(60000, 360_000) == LyricsFocus(2, 0, true))
        #expect(lyrics.find(64500, 360_000) == LyricsFocus(4, 0, false)) // blank line at 1:04.50
    }

    @Test("anticipation before the first line skips a blank first line (deviation)")
    func blankFirstLine() throws {
        let lyrics = try Lyrics.require("[00:10.00]\n[00:20.00]A")
        #expect(lyrics.find(5000, 60000) == LyricsFocus(1, 0, false)) // Android: (0, 0, false)
        #expect(lyrics.find(-5000, 60000) == LyricsFocus(1, 0, false))
    }

    @Test("enhanced lyrics: words and gaps within a line")
    func wordsWithinLine() throws {
        let lyrics = try Lyrics.require(AndroidLyricsFixtures.rawLyricsAdv2)
        // [00:13.24]<00:13.24>When <00:13.44>you're <00:13.60>down ... <00:14.95>luck<00:15.24>
        let index = try #require(lyrics.lines.firstIndex { $0.startMilliseconds == 13240 })
        #expect(lyrics.find(13240, 180_000) == LyricsFocus(index, 0, true))
        #expect(lyrics.find(13500, 180_000) == LyricsFocus(index, 1, true))
        #expect(lyrics.find(15000, 180_000) == LyricsFocus(index, 5, true)) // "luck"
        #expect(lyrics.find(15240, 180_000) == LyricsFocus(index + 1, 0, false)) // line ended at the trailing tag
    }

    @Test("lineIndex(at:duration:) and seconds-based API")
    func lineIndexAPI() throws {
        let lyrics = try Lyrics.require("[00:10.00]A\n[00:20.00]B")
        #expect(lyrics.lineIndex(at: 25, duration: 30) == 1)
        #expect(lyrics.lineIndex(at: 9.9994, duration: 30) == 0) // rounds to the nearest ms: anticipates line 0
        #expect(lyrics.focus(at: 9.9996, duration: 30) == LyricsFocus(0, 0, true)) // rounds up to 10000 ms
        #expect(lyrics.lineIndex(at: 30, duration: 30) == nil)
        #expect(lyrics.focus(at: .nan, duration: 30) == nil)
        #expect(lyrics.focus(at: 25, duration: .infinity) == LyricsFocus(1, 0, true))
        #expect(lyrics.lines[1].startTime == 20)
    }

    @Test("lookup stays correct on long lyrics")
    func longLyrics() throws {
        let count = 5000
        let text = (0 ..< count).map { index in
            let tenths = index * 3 // a line every 300 ms
            return String(format: "[%02d:%02d.%d]Line %d", tenths / 600, tenths / 10 % 60, tenths % 10, index)
        }.joined(separator: "\n")
        let lyrics = try Lyrics.require(text)
        try #require(lyrics.lines.count == count)
        let duration = count * 300
        for index in stride(from: 0, to: count, by: 7) {
            #expect(lyrics.find(index * 300, duration) == LyricsFocus(index, 0, true))
            #expect(lyrics.find(index * 300 + 299, duration) == LyricsFocus(index, 0, true))
        }
    }

    // MARK: Offset

    @Test("[offset:] is case-insensitive, allows spaces, and only the first counts")
    func offsetVariants() throws {
        let lyrics = try Lyrics.require("[OFFSET: -250 ]\n[00:10.00]A\n[offset:900]\n[00:20.00]B")
        #expect(lyrics.starts == [10250, 20250]) // both offset lines are dropped
    }

    @Test("[offset:] must be an integer on its own line")
    func offsetLiteral() throws {
        #expect(try Lyrics.require("[offset:1.5]\n[00:10.00]A").texts == ["[offset:1.5]", "A"])
        #expect(try Lyrics.require("[offset:500] x\n[00:10.00]A").starts == [nil, 10000])
    }

    @Test("[offset:] applies to word tags")
    func offsetWords() throws {
        let lyrics = try Lyrics.require("[offset:500]\n[00:10.00]<00:10.00>a <00:11.00>b<00:12.00>")
        #expect(lyrics.starts == [9500])
        #expect(lyrics.durations == [2000])
        #expect(lyrics.lines.first?.words.map(\.startMilliseconds) == [9500, 10500])
    }

    @Test("out-of-range offsets don't crash")
    func offsetOverflow() throws {
        // Overflowing Int: treated as 0 (Kotlin `toLongOrNull() ?: 0`), and the line is still dropped.
        #expect(try Lyrics.require("[offset:99999999999999999999]\n[00:10.00]A").starts == [10000])
        // Int.min: the shifted time saturates instead of overflowing.
        #expect(try Lyrics.require("[offset:-9223372036854775808]\n[00:10.00]A").starts == [Int.max])
        #expect(LyricsParser.parse("[offset:100]") == nil) // nothing left to show
    }

    // MARK: Lines, text and roles

    @Test("CRLF splits lines; a lone CR does not")
    func lineEndings() throws {
        let crlf = try Lyrics.require("[00:01.00]A\r\n[00:02.00]B\r\n")
        #expect(crlf.texts == ["A", "B"])
        let cr = try Lyrics.require("[00:01.00]A\r[00:02.00]B")
        #expect(cr.texts == ["A\r", "B"]) // one raw line, split by the mid-line timestamp
        #expect(cr.lines.first?.words.first?.trimmedUTF16Range == 0 ..< 1)
    }

    @Test("UTF-16 ranges with non-BMP and accented characters")
    func utf16Ranges() throws {
        let lyrics = try Lyrics.require("[00:01.00]<00:01.00>🎵 la <00:02.00>café")
        let words = try #require(lyrics.lines.first?.words)
        #expect(words.map(\.utf16Range) == [0 ..< 6, 6 ..< 10])
        #expect(words.map(\.trimmedUTF16Range) == [0 ..< 5, 6 ..< 10])
        let text = try #require(lyrics.lines.first?.text)
        let range = words[1].trimmedUTF16Range
        let lower = String.Index(utf16Offset: range.lowerBound, in: text)
        let upper = String.Index(utf16Offset: range.upperBound, in: text)
        #expect(text[lower ..< upper] == "café")
    }

    @Test("hand-built lines compute their text and word ranges")
    func handBuiltLine() {
        let line = LyricsLine(
            words: [
                LyricsWord(text: "Hi  ", startMilliseconds: 0, durationMilliseconds: nil),
                LyricsWord(text: "there", startMilliseconds: 500, durationMilliseconds: nil),
            ],
            startMilliseconds: 0, durationMilliseconds: nil
        )
        #expect(line.text == "Hi  there")
        #expect(line.words.map(\.utf16Range) == [0 ..< 4, 4 ..< 9])
        #expect(line.words.map(\.trimmedUTF16Range) == [0 ..< 2, 4 ..< 9])
    }

    @Test("text before the first time tag merges into the line")
    func textBeforeTag() throws {
        #expect(try Lyrics.require("Hi [00:10]there").texts == ["Hi there"])
    }

    @Test("a line of only word tags keeps the literal text (quirk kept)")
    func onlyWordTags() throws {
        let lyrics = try Lyrics.require("[00:10]<00:11>")
        #expect(lyrics.texts == ["<00:11>"])
        #expect(lyrics.durations == [1000])
    }

    @Test("roles: leading whitespace, tags inside the name, and unsynced prefixes (quirk kept)")
    func roleQuirks() throws {
        let lyrics = try Lyrics.require("[00:01.00]  f: x\nM[00:02.00]: y\nChorus: la\n[00:03.00]M : no\nhttp://x")
        #expect(lyrics.lines.map(\.roleIndex) == [1, 2, 3, 0, 4])
    }

    // MARK: Robustness

    @Test("random input keeps the model's invariants")
    func fuzz() {
        var random = LyricsFuzzRandom(seed: 42)
        let alphabet = Array("[]<>:.:.0123456789 \t-+ab\n\n\r[offset:".utf16)
        for _ in 0 ..< 3000 {
            let length = Int(random.next() % 60)
            let units = (0 ..< length).map { _ in alphabet[Int(random.next() % UInt64(alphabet.count))] }
            let text = String(decoding: units, as: UTF16.self)
            guard let lyrics = LyricsParser.parse(text) else { continue }
            #expect(!lyrics.lines.isEmpty)
            let synced = lyrics.lines.compactMap(\.startMilliseconds)
            #expect(synced == synced.sorted(), "\(text.debugDescription)")
            for line in lyrics.lines {
                #expect(line.durationMilliseconds.map { $0 >= 0 } ?? true)
                #expect(line.words.last?.utf16Range.upperBound ?? 0 == line.text.utf16.count)
                #expect(zip(line.words, line.words.dropFirst()).allSatisfy { $0.utf16Range.upperBound == $1.utf16Range.lowerBound })
            }
            for position in [-1000, 0, 750, 5000, 65000] {
                if let focus = lyrics.find(position, 70000) {
                    #expect(lyrics.lines.indices.contains(focus.lineIndex))
                    #expect(lyrics.lines[focus.lineIndex].words.indices.contains(focus.wordIndex))
                }
            }
        }
    }

    // MARK: Fixture library (scripts/make-fixtures.sh)

    @Test("fixture synced lyrics: metadata on top, two-timestamp line duplicated")
    func fixtureSynced() throws {
        let lyrics = try Lyrics.require(FixtureLyrics.synced)
        #expect(lyrics.isSynced)
        #expect(lyrics.texts == [
            "[ti:Morning Light]", "[ar:Aurora Fields]", // metadata tags are kept as unsynced text, as on Android
            "First light over the water", "Colors waking one by one", "Hold the quiet, hold the morning",
            "Here comes the sun", "Every shadow softly fading", "Here comes the sun",
        ])
        #expect(lyrics.starts == [nil, nil, 500, 4000, 8000, 12000, 16000, 20000])
        #expect(lyrics.durations == [nil, nil, 3500, 4000, 4000, 4000, 4000, nil])
        #expect(lyrics.lines.allSatisfy { $0.roleIndex == 0 })

        let duration = 25000 // the fixture track is 25 s long
        #expect(lyrics.find(0, duration) == LyricsFocus(2, 0, false))
        #expect(lyrics.find(500, duration) == LyricsFocus(2, 0, true))
        #expect(lyrics.find(13000, duration) == LyricsFocus(5, 0, true))
        #expect(lyrics.find(19999, duration) == LyricsFocus(6, 0, true))
        #expect(lyrics.find(21000, duration) == LyricsFocus(7, 0, true))
        #expect(lyrics.find(24999, duration) == LyricsFocus(7, 0, true))
        #expect(lyrics.find(25000, duration) == nil)
    }

    @Test("fixture plain lyrics: unsynced, never highlighted")
    func fixturePlain() throws {
        let lyrics = try Lyrics.require(FixtureLyrics.plain)
        #expect(!lyrics.isSynced)
        #expect(lyrics.texts == [
            "Paper boats on a silver river", "Carry wishes out to sea", "If the tide comes back tomorrow",
            "Bring them home to me",
        ])
        #expect(lyrics.starts == [nil, nil, nil, nil])
        #expect(lyrics.lines.allSatisfy { $0.words.count == 1 && $0.roleIndex == 0 })
        #expect(lyrics.find(1000, 60000) == nil)
    }
}

/// SplitMix64, for a reproducible fuzz test.
private struct LyricsFuzzRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
