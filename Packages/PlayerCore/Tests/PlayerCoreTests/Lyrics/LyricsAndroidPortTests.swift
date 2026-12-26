import Foundation
import Testing
@testable import PlayerCore

/// Port of Android's `LyricsParserTest.kt` (spec §9.6, tests 1–31), in the same order. Expected outcomes are unchanged.
@Suite("Lyrics: Android LyricsParserTest port")
struct LyricsAndroidPortTests {
    // 1
    @Test("findTimePart in gaps")
    func findTimePartInGaps() {
        let line = LyricsLine(
            words: [
                LyricsWord(text: "Word 1 ", startMilliseconds: 1000, durationMilliseconds: 1000), // 1000-2000
                LyricsWord(text: "Word 2 ", startMilliseconds: 3000, durationMilliseconds: 1000), // 3000-4000
            ],
            startMilliseconds: 1000,
            durationMilliseconds: 5000
        )
        let lyrics = Lyrics(lines: [line])
        #expect(lyrics.find(500, 10000) == LyricsFocus(0, 0, false))  // before the first word: anticipate it
        #expect(lyrics.find(1500, 10000) == LyricsFocus(0, 0, true))  // in word 1
        #expect(lyrics.find(2500, 10000) == LyricsFocus(0, 1, false)) // between words: anticipate word 2
        #expect(lyrics.find(3500, 10000) == LyricsFocus(0, 1, true))  // in word 2
        #expect(lyrics.find(4500, 10000) == nil)                      // after the last word of the last line
    }

    // 2
    @Test("findTimePart in gaps with adv2 lyrics")
    func findTimePartInGapsAdv2() throws {
        let lyrics = try Lyrics.require(AndroidLyricsFixtures.rawLyricsAdv2)
        // Lines 0-3 are metadata tags, 4 is blank, 5-12 are the first synced lines.
        try #require(lyrics.lines.count > 13)
        #expect(lyrics.lines[13].words.first?.text == "Ooh")
        #expect(lyrics.find(31000, 60000) == LyricsFocus(13, 0, false)) // between lines: anticipate "Ooh"
        #expect(lyrics.find(21000, 60000) == LyricsFocus(11, 0, false)) // after line 10 ends at 20.78
        #expect(lyrics.find(175_000, 180_000) == nil)                   // after the last line
    }

    // 3
    @Test("lyrics parser (smoke)")
    func lyricsParserSmoke() throws {
        let lyrics = try Lyrics.require(AndroidLyricsFixtures.rawLyrics)
        #expect(lyrics.lines.count == 46)
        #expect(lyrics.isSynced)
        #expect(lyrics.lines.allSatisfy { $0.isSynced })
        #expect(lyrics.lines.first?.text == "by RentAnAdviser.com")
        // Indentation before the first tag stays in the text (the Kotlin raw string has no `trimIndent()`).
        #expect(lyrics.lines[1].text == "        Manches sollte, manches nicht")
        #expect(lyrics.lines.last?.startMilliseconds == 295_200)
        #expect(lyrics.lines.last?.durationMilliseconds == nil)
    }

    // 4
    @Test("adv lyrics parser")
    func advLyricsParser() throws {
        let lyrics = try Lyrics.require(AndroidLyricsFixtures.rawLyricsAdv2)
        let line = try #require(lyrics.lines.first { $0.isSynced && $0.text.contains("Monday") })
        try #require(line.words.count == 3)
        #expect(line.words[0].text == "Monday - ")
        #expect(line.words[0].startMilliseconds == 490)
        #expect(line.words[0].durationMilliseconds == 180)
    }

    // 5
    @Test("adv lyrics parser 1: range search skips blank line")
    func advLyricsParser1RangeSearch() throws {
        let lyrics = try Lyrics.require(AndroidLyricsFixtures.rawLyricsAdv1)
        // 1:05.00 falls on the blank [01:04.50] line (index 3): skip it and anticipate the next line.
        #expect(lyrics.find(65000, 360_000) == LyricsFocus(4, 0, false))
    }

    // 6
    @Test("regular lines gap anticipation")
    func regularLinesGapAnticipation() throws {
        let lyrics = try Lyrics.require("[00:10.00]Line 1\n[00:15.00]\n[00:20.00]Line 2")
        #expect(lyrics.find(16000, 60000) == LyricsFocus(2, 0, false))
    }

    // 7
    @Test("check lines count")
    func checkLinesCount() throws {
        let text = "\n            [01:50.70]Es ist so schön, so schön\n            [01:55.80]Ein jeder kennt\n"
            + "            [02:00.80]Den perfekten Moment\n        "
        let lyrics = try Lyrics.require(text)
        #expect(lyrics.starts == [110_700, 115_800, 120_800])
    }

    // 8
    @Test("duration is less than time in time part")
    func durationLessThanTimePart() throws {
        let lyrics = try Lyrics.require("[01:00.00]Line 1\n[04:00.00]Line 2")
        let part = lyrics.find(170_000, 180_000)
        #expect(part?.lineIndex == 0)
        #expect(part?.isFocused == true)
        #expect(lyrics.find(250_000, 180_000) == nil)
    }

    // 9
    @Test("non-time tags as text")
    func nonTimeTagsAsText() throws {
        let lyrics = try Lyrics.require("[ti:Song Title]\n[00:10.00]First line [Chorus]\n[00:20.00]Second line")
        let line = try #require(lyrics.lines.first { $0.startMilliseconds == 10000 })
        #expect(line.text.contains("First line [Chorus]"))
    }

    // 10
    @Test("empty string input")
    func emptyStringInput() {
        #expect(LyricsParser.parse("") == nil) // Android: 0 lines
    }

    // 11
    @Test("plain text without any tags")
    func plainTextWithoutTags() throws {
        let lyrics = try Lyrics.require("Just some plain text without any LRC tags.")
        #expect(lyrics.starts == [nil])
    }

    // 12
    @Test("malformed brackets: unclosed")
    func malformedBracketsUnclosed() throws {
        let lyrics = try Lyrics.require("[00:10.00]Valid line\n[00:20.00Unclosed bracket")
        #expect(lyrics.starts == [10000, nil])
    }

    // 13
    @Test("tags containing non-numeric values")
    func tagsWithNonNumericValues() throws {
        #expect(try Lyrics.require("[00:xx.00]Invalid time tag").starts == [nil])
    }

    // 14
    @Test("tags with negative numbers")
    func tagsWithNegativeNumbers() throws {
        #expect(try Lyrics.require("[-01:00.00]Negative time").starts == [nil])
    }

    // 15
    @Test("tags with missing vital numbers")
    func tagsWithMissingVitalNumbers() throws {
        #expect(try Lyrics.require("[:00.00]Missing minute").starts == [0])
    }

    // 16
    @Test("parts count validation with nested tags")
    func partsCountWithNestedTags() throws {
        let lyrics = try Lyrics.require("[00:10.00]Line 1 <00:11.00>Word 2 <00:12.00>Word 3")
        try #require(lyrics.lines.count == 1)
        #expect(lyrics.lines[0].words.map(\.text) == ["Line 1 ", "Word 2 ", "Word 3"])
    }

    // 17
    @Test("findTimePart with negative position")
    func findTimePartNegativePosition() throws {
        let lyrics = try Lyrics.require("[00:10.00]Line 1")
        #expect(lyrics.find(-5000, 60000) == LyricsFocus(0, 0, false))
    }

    // 18
    @Test("findTimePart exactly on bounds")
    func findTimePartExactlyOnBounds() throws {
        let lyrics = try Lyrics.require("[00:10.00]Word 1 <00:11.00>Word 2\n[00:15.00]Next Line")
        #expect(lyrics.find(10000, 60000) == LyricsFocus(0, 0, true)) // line start
        #expect(lyrics.find(11000, 60000) == LyricsFocus(0, 1, true)) // word 2 start
        #expect(lyrics.find(15000, 60000) == LyricsFocus(1, 0, true)) // line end = next line start
    }

    // 19
    @Test("findTimePart with position past track duration")
    func findTimePartLargeDuration() throws {
        let lyrics = try Lyrics.require("[00:10.00]Line 1")
        #expect(lyrics.find(10000, 5000) == nil)
    }

    // 20
    @Test("findTimePart with unknown line duration")
    func findTimePartUnknownLineDuration() throws {
        let lyrics = try Lyrics.require("[00:10.00]Last Line")
        let part = lyrics.find(20000, 30000) // the last line lasts until the track ends
        #expect(part?.lineIndex == 0)
        #expect(part?.isFocused == true)
        #expect(lyrics.find(35000, 30000) == nil)
    }

    // 21
    @Test("completely unsynced lyrics")
    func completelyUnsyncedLyrics() throws {
        let lines = try Lyrics.require("Pure text line 1\nPure text line 2").lines
        try #require(lines.count == 2)
        #expect(lines[0].startMilliseconds == nil)
        #expect(lines[0].durationMilliseconds == nil)
        try #require(lines[0].words.count == 1)
        #expect(lines[0].trimmedText == "Pure text line 1")
        #expect(lines[0].words[0].startMilliseconds == nil)
        #expect(lines[0].words[0].durationMilliseconds == nil)
        #expect(lines[1].startMilliseconds == nil)
        #expect(lines[1].words.first?.text == "Pure text line 2")
    }

    // 22
    @Test("mixed lyrics keep their original order")
    func mixedLyrics() throws {
        let lyrics = try Lyrics.require("Intro text \n[00:10.00] First synced line\nOutro text")
        #expect(lyrics.starts == [nil, 10000, nil])
        #expect(lyrics.lines.map(\.trimmedText) == ["Intro text", "First synced line", "Outro text"])
    }

    // 23
    @Test("multiple tags per line")
    func multipleTagsPerLine() throws {
        let lyrics = try Lyrics.require("[00:10.00][01:20.00] Chorus")
        #expect(lyrics.starts == [10000, 80000])
        #expect(lyrics.lines.map(\.trimmedText) == ["Chorus", "Chorus"])
        #expect(lyrics.lines.first?.text == lyrics.lines.last?.text)
    }

    // 24
    @Test("malformed and metadata tags ignore logic")
    func malformedAndMetadataTags() throws {
        let text = "[ar:Artist Name]\n[ti:Track Title]\n[invalid] This is just text\n[00:15.00] Valid second line"
        let line = try #require(try Lyrics.require(text).lines.first { $0.startMilliseconds == 15000 })
        #expect(line.trimmedText == "Valid second line")
    }

    // 25
    @Test("inline timestamps on a single line produce a single line, not a duplicate")
    func inlineTimestampsSingleLine() throws {
        let lyrics = try Lyrics.require("[01:00.00]So close no matter how far[01:04.50]")
        try #require(lyrics.lines.count == 1)
        #expect(lyrics.lines[0].text == "So close no matter how far")
        #expect(lyrics.lines[0].startMilliseconds == 60000)
        #expect(lyrics.lines[0].durationMilliseconds == 4500)
    }

    // 26
    @Test("inline timestamps combined with normal lines")
    func inlineTimestampsWithNormalLines() throws {
        let text = "[00:00.00]By RentAnAdviser.com\n[01:00.00]So close no matter how far[01:04.50]\n"
            + "[01:05.10]Couldn't be much more from the heart"
        let lyrics = try Lyrics.require(text)
        try #require(lyrics.lines.count == 3)
        #expect(lyrics.lines[1].startMilliseconds == 60000)
        #expect(lyrics.lines[1].durationMilliseconds == 4500)
        #expect(lyrics.lines[1].text == "So close no matter how far")
    }

    // 27
    @Test("findTimePart doesn't return a line with unknown duration for an inline end marker")
    func findTimePartInlineEndMarker() throws {
        let lyrics = try Lyrics.require("[01:00.00]So close no matter how far[01:04.50]")
        let part = try #require(lyrics.find(62000, 300_000))
        #expect(part.isFocused)
        #expect(part.lineIndex == 0)
        #expect(lyrics.lines[part.lineIndex].durationMilliseconds == 4500)
    }

    // 28
    @Test("mid-line timestamp splits into separate lines with their own text")
    func midLineTimestampSplits() throws {
        let lyrics = try Lyrics.require("[00:00.66]My lover's got humour[00:03.51]She's the giggle at a funeral")
        #expect(lyrics.starts == [660, 3510])
        #expect(lyrics.texts == ["My lover's got humour", "She's the giggle at a funeral"])
        #expect(lyrics.lines.first?.durationMilliseconds == 2850) // 3510 - 660
    }

    // 29
    @Test("mid-line timestamps with three segments")
    func midLineThreeSegments() throws {
        let lyrics = try Lyrics.require("[00:00.00]First[00:05.00]Second[00:10.00]Third")
        #expect(lyrics.starts == [0, 5000, 10000])
        #expect(lyrics.texts == ["First", "Second", "Third"])
        #expect(Array(lyrics.durations.prefix(2)) == [5000, 5000])
    }

    // 30
    @Test("trailing end marker still works after the mid-line fix")
    func trailingEndMarker() throws {
        let lyrics = try Lyrics.require("[01:00.00]Some text[01:04.50]")
        try #require(lyrics.lines.count == 1)
        #expect(lyrics.lines[0].startMilliseconds == 60000)
        #expect(lyrics.lines[0].durationMilliseconds == 4500)
        #expect(lyrics.lines[0].text == "Some text")
    }

    // 31
    @Test("mid-line split within full lyrics context")
    func midLineSplitInContext() throws {
        let text = "[00:00.00]Intro\n[00:00.66]My lover's got humour[00:03.51]She's the giggle at a funeral\n"
            + "[00:10.00]Next verse"
        let lyrics = try Lyrics.require(text)
        #expect(lyrics.lines.count == 4)
        for (current, next) in zip(lyrics.texts, lyrics.texts.dropFirst()) {
            #expect(current != next)
        }
    }
}
