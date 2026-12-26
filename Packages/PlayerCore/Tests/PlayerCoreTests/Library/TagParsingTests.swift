import Foundation
import Testing
@testable import PlayerCore

@Suite("Tag parsing")
struct TagParsingTests {
    @Test func textNormalizesWhitespace() {
        #expect(TagParsing.text(nil) == nil)
        #expect(TagParsing.text("") == nil)
        #expect(TagParsing.text("  \n\t ") == nil)
        #expect(TagParsing.text("\0") == nil)
        #expect(TagParsing.text("  Title \0") == "Title")
    }

    @Test(arguments: [
        ("1", 1, nil), ("01", 1, nil), ("1/5", 1, 5), (" 3 / 12 ", 3, 12), ("0/0", nil, nil),
        ("", nil, nil), ("/7", nil, 7), ("A1", nil, nil), ("2/", 2, nil),
    ] as [(String, Int?, Int?)])
    func numberPairs(raw: String, number: Int?, total: Int?) {
        let parsed = TagParsing.numberPair(raw)
        #expect(parsed.number == number)
        #expect(parsed.total == total)
    }

    @Test func mp4NumberPairs() {
        let parsed = TagParsing.numberPair(mp4Data: Data([0, 0, 0, 2, 0, 4, 0, 0]))
        #expect(parsed.number == 2)
        #expect(parsed.total == 4)
        let noTotal = TagParsing.numberPair(mp4Data: Data([0, 0, 1, 0x2C, 0, 0]))
        #expect(noTotal.number == 300)
        #expect(noTotal.total == nil)
        #expect(TagParsing.numberPair(mp4Data: Data([0, 0])).number == nil)
    }

    @Test(arguments: [
        ("2019", 2019), ("2019-05-01", 2019), ("2020-01-02T00:00:00Z", 2020), ("01.05.2019", 2019),
        ("May 1998", 1998), ("19", nil), ("20190", nil), ("", nil),
    ] as [(String, Int?)])
    func years(raw: String, year: Int?) {
        #expect(TagParsing.year(raw) == year)
    }

    @Test func genreSplitting() {
        #expect(TagParsing.genres(["Jazz;Latin"]) == ["Jazz", "Latin"])
        #expect(TagParsing.genres(["Rock, Pop"]) == ["Rock", "Pop"])
        #expect(TagParsing.genres(["Rock\0Pop"]) == ["Rock", "Pop"])
        #expect(TagParsing.genres([" Jazz ; ;jazz; Latin "]) == ["Jazz", "Latin"])
        #expect(TagParsing.genres(["Hip-Hop/Rap", "R&B"]) == ["Hip-Hop/Rap", "R&B"])
        #expect(TagParsing.genres(["A", "B;A"]) == ["A", "B"])
        #expect(TagParsing.genres([]) == [])
    }

    @Test func id3NumericGenres() {
        #expect(TagParsing.genres(["(17)"], id3: true) == ["Rock"])
        #expect(TagParsing.genres(["17"], id3: true) == ["Rock"])
        #expect(TagParsing.genres(["(17)(26)"], id3: true) == ["Rock", "Ambient"])
        #expect(TagParsing.genres(["(17)Rock"], id3: true) == ["Rock"])
        #expect(TagParsing.genres(["(4)Eurodisco"], id3: true) == ["Disco", "Eurodisco"])
        #expect(TagParsing.genres(["(RX)", "(CR)"], id3: true) == ["Remix", "Cover"])
        #expect(TagParsing.genres(["((Weird))"], id3: true) == ["(Weird))"])
        #expect(TagParsing.genres(["2010"], id3: true) == ["2010"])
        // Non-ID3 formats keep numbers literally.
        #expect(TagParsing.genres(["17"]) == ["17"])
    }

    @Test func id3v1Table() {
        #expect(ID3v1Genres.name(for: 0) == "Blues")
        #expect(ID3v1Genres.name(for: 17) == "Rock")
        #expect(ID3v1Genres.name(for: 79) == "Hard Rock")
        #expect(ID3v1Genres.name(for: 80) == "Folk")
        #expect(ID3v1Genres.name(for: 191) == "Psybient")
        #expect(ID3v1Genres.name(for: 192) == nil)
        #expect(ID3v1Genres.name(for: -1) == nil)
        #expect(TagParsing.mp4PredefinedGenre(18) == "Rock")
        #expect(TagParsing.bigEndianInteger(Data([0, 18])) == 18)
    }

    @Test func corruptNumbersNeverTrap() {
        #expect(TagParsing.mp4PredefinedGenre(Int.min) == nil)
        #expect(TagParsing.mp4PredefinedGenre(0) == nil)
        #expect(TagParsing.mp4PredefinedGenre(-5) == nil)
        #expect(TagParsing.mp4PredefinedGenre(Int.max) == nil)
        // An 8-byte gnre payload with the high bit set decodes to a negative number.
        let negative = TagParsing.bigEndianInteger(Data(repeating: 0xFF, count: 8))
        #expect(negative.flatMap(TagParsing.mp4PredefinedGenre) == nil)
        #expect(TagParsing.wholeNumber(.nan, in: 0...10) == nil)
        #expect(TagParsing.wholeNumber(.infinity, in: 0...Double.greatestFiniteMagnitude) == nil)
        #expect(TagParsing.wholeNumber(1e300, in: 0...1e10) == nil)
        #expect(TagParsing.wholeNumber(4.6, in: 0...10) == 5)
    }
}
