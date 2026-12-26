import Foundation

/// Pure helpers that turn raw tag strings/bytes into normalized ``TrackMetadata`` values.
enum TagParsing {
    /// Trims whitespace (and stray NULs); returns `nil` for empty or whitespace-only text.
    static func text(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: trimSet)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Parses `"3"`, `"03"`, `"3/12"` or `" 3 / 12 "` into (number, total). Zero or unparsable parts are `nil`.
    static func numberPair(_ raw: String?) -> (number: Int?, total: Int?) {
        guard let raw = text(raw) else { return (nil, nil) }
        let parts = raw.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let number = parts.first.flatMap { positiveInt($0) }
        let total = parts.count > 1 ? positiveInt(parts[1]) : nil
        return (number, total)
    }

    /// Parses the binary MP4 `trkn`/`disk` payload: bytes 2–3 = number, 4–5 = total (big-endian).
    static func numberPair(mp4Data data: Data) -> (number: Int?, total: Int?) {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return (nil, nil) }
        func value(at offset: Int) -> Int? {
            guard bytes.count >= offset + 2 else { return nil }
            let value = Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
            return value > 0 ? value : nil
        }
        return (value(at: 2), value(at: 4))
    }

    /// Extracts the year from `"2019"`, `"2019-05-01"`, `"2020-01-02T00:00:00Z"`, `"01.05.2019"`…:
    /// the first run of exactly four digits.
    static func year(_ raw: String?) -> Int? {
        guard let raw = text(raw) else { return nil }
        var digits = ""
        for character in raw + " " {
            if character.isASCII, character.isNumber {
                digits.append(character)
            } else {
                if digits.count == 4, let year = Int(digits), year > 0 { return year }
                digits = ""
            }
        }
        return nil
    }

    /// Splits raw genre tag values into individual, trimmed, de-duplicated names (order preserved).
    ///
    /// Separators: `;`, `,` (the Android app's `", "` divider) and NUL (ID3v2.4 multi-value frames).
    /// `/` and `&` are *not* separators because they occur inside real genre names ("Hip-Hop/Rap", "R&B").
    /// With `id3` set, ID3v1 numeric references such as `"(17)"`, `"17"` or `"(17)(26)"` are resolved.
    static func genres(_ rawValues: [String], id3: Bool = false) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in rawValues {
            for part in raw.split(whereSeparator: { $0 == ";" || $0 == "," || $0 == "\0" }) {
                let names = id3 ? id3GenreNames(String(part)) : [String(part)]
                for name in names {
                    guard let name = text(name) else { continue }
                    if seen.insert(name.lowercased()).inserted { result.append(name) }
                }
            }
        }
        return result
    }

    /// Resolves ID3 genre references: `"17"` → Rock, `"(17)(26)"` → Rock, Ambient, `"(4)Eurodisco"` →
    /// Disco, Eurodisco, `"(RX)"` → Remix, `"(CR)"` → Cover. `"(("` escapes a literal parenthesis.
    static func id3GenreNames(_ raw: String) -> [String] {
        let value = raw.trimmingCharacters(in: trimSet)
        if let index = Int(value) { return [ID3v1Genres.name(for: index) ?? value] }
        var names: [String] = []
        var rest = Substring(value)
        while rest.hasPrefix("("), !rest.hasPrefix("(("), let close = rest.firstIndex(of: ")") {
            let token = rest[rest.index(after: rest.startIndex)..<close]
            switch token {
            case "RX": names.append("Remix")
            case "CR": names.append("Cover")
            default:
                if let index = Int(token), let name = ID3v1Genres.name(for: index) { names.append(name) }
            }
            rest = rest[rest.index(after: close)...]
        }
        if rest.hasPrefix("((") { rest = rest.dropFirst() }
        if !rest.isEmpty { names.append(String(rest)) }
        return names
    }

    /// Unsigned big-endian integer from up to 8 bytes (MP4 `gnre` stores a 16-bit value).
    static func bigEndianInteger(_ data: Data) -> Int? {
        guard !data.isEmpty, data.count <= 8 else { return nil }
        return data.reduce(0) { $0 << 8 | Int($1) }
    }

    /// Genre name for an MP4 `gnre` atom value (ID3v1 index + 1). Corrupt values (≤ 0, e.g. `Int.min` from an
    /// 8-byte payload with the high bit set) return `nil` instead of overflowing.
    static func mp4PredefinedGenre(_ value: Int) -> String? {
        guard value > 0 else { return nil }
        return ID3v1Genres.name(for: value - 1)
    }

    /// `value` rounded to an `Int` when it is finite and within `range`; `nil` otherwise (never traps).
    static func wholeNumber(_ value: Double, in range: ClosedRange<Double>) -> Int? {
        guard value.isFinite, range.contains(value) else { return nil }
        return Int(value.rounded())
    }

    private static let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))

    private static func positiveInt(_ text: Substring) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces).prefix { $0.isASCII && $0.isNumber }
        guard let value = Int(digits), value > 0 else { return nil }
        return value
    }
}
