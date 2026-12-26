import Foundation
import Testing
@testable import PlayerCore

/// The spec's time-tag tables (§9.3) and derived vectors D1–D15 (§9.6).
@Suite("Lyrics: spec grammar tables and derived vectors")
struct LyricsDerivedVectorTests {
    /// §9.3 "Accepted forms" and "Edge cases" (`[01:02:03.45]` is a deliberate deviation, see `LyricsExtensionTests`).
    @Test("time tag forms", arguments: [
        ("[00:10]", 10000),
        ("[00:10.5]", 10500),
        ("[00:10.50]", 10500),
        ("[00:10.123]", 10123),
        ("[00:10:50]", 10500),      // colon as the fraction separator
        ("[120:00]", 7_200_000),    // minutes are unbounded
        ("[00:75]", 59000),         // seconds are capped at 59
        ("[:00.00]", 0),
        ("[1.5]", 65000),
        ("[]", nil),
        ("[10]", nil),
    ] as [(String, Int?)])
    func timeTagForms(tag: String, expected: Int?) throws {
        let lyrics = try Lyrics.require(tag + "A")
        #expect(lyrics.starts == [expected])
        #expect(lyrics.texts == [expected == nil ? tag + "A" : "A"]) // invalid tags stay as literal text
    }

    @Test("D1: 4-digit fraction is a decimal fraction (deviation)")
    func d1FourDigitFraction() throws {
        // Android takes it as a raw ms count (11234); §14.4 #12 fixes it: .1234 s = 123.4 ms, truncated to 123.
        #expect(try Lyrics.require("[00:10.1234]A").starts == [10123])
    }

    @Test("D2: empty fraction")
    func d2EmptyFraction() throws {
        #expect(try Lyrics.require("[00:10.]A").starts == [10000])
    }

    @Test("D3-D5: [offset:] shifts and clamps line times", arguments: [
        ("[offset:+500]\n[00:10.00]A", 9500),   // positive: earlier
        ("[offset:-500]\n[00:10.00]A", 10500),  // negative: later
        ("[offset:2000]\n[00:01.00]A", 0),      // clamped at 0
    ])
    func d3to5Offset(text: String, expected: Int) throws {
        let lyrics = try Lyrics.require(text)
        #expect(lyrics.starts == [expected]) // the offset line itself is dropped
        #expect(lyrics.texts == ["A"])
    }

    @Test("D6: space inside a time tag makes it literal text")
    func d6SpaceInTag() throws {
        let lyrics = try Lyrics.require("[00:10.00 ]A")
        #expect(lyrics.starts == [nil])
        #expect(lyrics.texts == ["[00:10.00 ]A"])
    }

    @Test("D7: role prefixes are case-insensitive and numbered by first appearance")
    func d7Roles() throws {
        let lyrics = try Lyrics.require("[00:10.00]M: Hi\n[00:12.00]F: Yo\n[00:14.00]m: again\n[00:16.00]plain")
        #expect(lyrics.lines.map(\.roleIndex) == [1, 2, 1, 0])
        #expect(lyrics.texts == ["M: Hi", "F: Yo", "m: again", "plain"]) // the prefix stays in the text
    }

    @Test("D8: out-of-order lines are sorted by time")
    func d8OutOfOrder() throws {
        let lyrics = try Lyrics.require("[00:20.00]B\n[00:10.00]A")
        #expect(lyrics.texts == ["A", "B"])
        #expect(lyrics.starts == [10000, 20000])
        #expect(lyrics.durations == [10000, nil])
    }

    @Test("D9: unsynced lines stick to the synced line before them")
    func d9UnsyncedSticks() throws {
        let lyrics = try Lyrics.require("[00:10.00]A\nplain\n[00:05.00]C")
        #expect(lyrics.texts == ["C", "A", "plain"])
        #expect(lyrics.starts == [5000, 10000, nil])
        #expect(lyrics.durations == [5000, nil, nil])
    }

    @Test("D10: enhanced LRC word timing and UTF-16 ranges")
    func d10WordTiming() throws {
        let lyrics = try Lyrics.require("[00:01.00]<00:01.00>Hello <00:01.50>world<00:02.00>")
        try #require(lyrics.lines.count == 1)
        let line = lyrics.lines[0]
        #expect(line.startMilliseconds == 1000)
        #expect(line.durationMilliseconds == 1000)
        #expect(line.text == "Hello world")
        try #require(line.words.count == 2)
        let (hello, world) = (line.words[0], line.words[1])
        #expect(hello.text == "Hello ")
        #expect(hello.startMilliseconds == 1000)
        #expect(hello.durationMilliseconds == 500)
        #expect(hello.utf16Range == 0 ..< 6)
        #expect(hello.trimmedUTF16Range == 0 ..< 5)
        #expect(world.text == "world")
        #expect(world.startMilliseconds == 1500)
        #expect(world.durationMilliseconds == 500)
        #expect(world.utf16Range == 6 ..< 11)
        #expect(world.trimmedUTF16Range == 6 ..< 11)
    }

    @Test("D11: whitespace-only text gives no lyrics (deviation); blank lines have no words")
    func d11Blank() throws {
        // Android returns one blank line, which shows an empty lyrics page instead of "No lyrics".
        #expect(LyricsParser.parse("   ") == nil)
        #expect(LyricsParser.parse(" \n\t\r\n ") == nil)
        // A blank line inside lyrics is kept, with no words.
        let lyrics = try Lyrics.require("[00:05.00]   \nA")
        #expect(lyrics.lines.first?.words == [])
        #expect(lyrics.lines.first?.isBlank == true)
        #expect(lyrics.lines.first?.text == "")
    }

    @Test("D12: metadata line on top, anticipate the first synced line")
    func d12MetadataThenSynced() throws {
        let lyrics = try Lyrics.require("[ti:T]\n[00:05.00]A")
        #expect(lyrics.starts == [nil, 5000])
        #expect(lyrics.find(1000, 60000) == LyricsFocus(1, 0, false))
    }

    @Test("D13: multi-timestamp line followed by a mid-line timestamp")
    func d13MultiTimestampSplit() throws {
        let lyrics = try Lyrics.require("[00:10.00][00:20.00]A[00:30.00]B")
        #expect(lyrics.texts == ["A", "A", "B"])
        #expect(lyrics.starts == [10000, 20000, 30000])
        #expect(lyrics.durations == [10000, 10000, nil])
    }

    @Test("D14: line boundaries are start-inclusive, end-exclusive", arguments: [
        (5000, LyricsFocus(0, 0, false)),
        (10000, LyricsFocus(0, 0, true)),
        (20000, LyricsFocus(1, 0, true)),
        (29999, LyricsFocus(1, 0, true)),
        (30000, nil),
    ] as [(Int, LyricsFocus?)])
    func d14Boundaries(position: Int, expected: LyricsFocus?) throws {
        let lyrics = try Lyrics.require("[00:10.00]A\n[00:20.00]B")
        #expect(lyrics.find(position, 30000) == expected)
    }

    @Test("D15: fully unsynced lyrics never highlight", arguments: [-1000, 0, 500, 10000, 59999])
    func d15Unsynced(position: Int) throws {
        let lyrics = try Lyrics.require("a\nb")
        #expect(!lyrics.isSynced)
        #expect(lyrics.find(position, 60000) == nil)
    }
}
