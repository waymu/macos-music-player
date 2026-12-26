/// Low-level scanning for ``LyricsParser``. Android's parser works on Kotlin `Char`s, which are UTF-16 code units, so
/// scanning `String.utf16` reproduces its indices exactly. Every delimiter it looks for is ASCII, and ASCII code units
/// never occur inside a surrogate pair, so slicing at them never splits a character.
extension LyricsParser {
    enum Chars {
        static let lineFeed: UInt16 = 0x0A       // \n
        static let carriageReturn: UInt16 = 0x0D // \r
        static let colon: UInt16 = 0x3A          // :
        static let dot: UInt16 = 0x2E            // .
        static let openBracket: UInt16 = 0x5B    // [
        static let closeBracket: UInt16 = 0x5D   // ]
        static let lessThan: UInt16 = 0x3C       // <
        static let greaterThan: UInt16 = 0x3E    // >
        static let plus: UInt16 = 0x2B           // +
        static let minus: UInt16 = 0x2D          // -

        /// Kotlin `Char.isWhitespace()`: Unicode space/line/paragraph separators (Zs, Zl, Zp, which includes no-break
        /// spaces) plus `\t \n VT \f \r` and the ASCII separators `FS GS RS US`.
        static func isWhitespace(_ unit: UInt16) -> Bool {
            if unit < 0x80 {
                return unit == 0x20 || (0x09 ... 0x0D).contains(unit) || (0x1C ... 0x1F).contains(unit)
            }
            guard let scalar = Unicode.Scalar(unit) else { return false } // surrogate halves
            switch scalar.properties.generalCategory {
            case .spaceSeparator, .lineSeparator, .paragraphSeparator: return true
            default: return false
            }
        }

        static func isDigit(_ unit: UInt16) -> Bool { (0x30 ... 0x39).contains(unit) }

        static func isASCIIAlphanumeric(_ unit: UInt16) -> Bool {
            isDigit(unit) || (0x41 ... 0x5A).contains(unit) || (0x61 ... 0x7A).contains(unit)
        }

        /// ASCII lowercase of `unit` (other code units unchanged).
        static func asciiLowercased(_ unit: UInt16) -> UInt16 {
            (0x41 ... 0x5A).contains(unit) ? unit + 0x20 : unit
        }

        /// Kotlin `isBlank()`: empty or whitespace only.
        static func isBlank(_ units: some Sequence<UInt16>) -> Bool {
            units.allSatisfy(isWhitespace)
        }

        /// Number of trailing whitespace code units (Kotlin `length - trimEnd().length`).
        static func trailingWhitespaceCount(_ units: some BidirectionalCollection<UInt16>) -> Int {
            var count = 0
            for unit in units.reversed() {
                guard isWhitespace(unit) else { break }
                count += 1
            }
            return count
        }

        /// Kotlin `trim()`.
        static func trimmed(_ units: ArraySlice<UInt16>) -> ArraySlice<UInt16> {
            guard let first = units.firstIndex(where: { !isWhitespace($0) }),
                  let last = units.lastIndex(where: { !isWhitespace($0) })
            else { return [] }
            return units[first ... last]
        }

        static func string(_ units: some Collection<UInt16>) -> String {
            String(decoding: units, as: UTF16.self)
        }
    }

    enum TimeTag {
        /// Number groups saturate here so absurd tags can't overflow `Int` (Kotlin wraps silently instead).
        private static let valueCap = 1_000_000_000_000

        /// Parses the body of a time tag that starts at `start` (just after `[` or `<`) and ends at `close`.
        ///
        /// Port of Android `parseTimeTag` (spec §9.3): ASCII digit groups separated by `:` or `.` (interchangeable),
        /// seconds capped at 59, minutes unbounded, an empty group counts as 0, and anything else (space, `-`, a
        /// letter, a missing `close`) makes the tag invalid. Groups by separator count:
        /// - 1: `m:s`, e.g. `[00:10]`, `[1.5]` (= 1 min 5 s)
        /// - 2: `m:s.f`, e.g. `[00:10.50]`, `[00:10:50]` (colon as the fraction separator)
        /// - 3: `h:m:s.f`, e.g. `[01:02:03.45]`. **Deviation:** Android has no hours and reads this as 1:02.450.
        /// - 4 or more: invalid. **Deviation:** Android lets each extra group overwrite the fraction.
        ///
        /// The fraction is decimal: 1 digit = tenths, 2 = hundredths, 3 = ms, and digits past the third are dropped.
        /// **Deviation:** Android takes 4+ digit fractions as a raw ms count (`.1234` = 1234 ms instead of 123 ms).
        ///
        /// - Returns: the time in milliseconds and the index of `close`, or `nil` if the tag is invalid.
        static func parse(_ units: [UInt16], from start: Int, close: UInt16) -> (milliseconds: Int, closeIndex: Int)? {
            var groups = (0, 0, 0) // groups completed before the current one
            var separators = 0
            var value = 0          // current group, saturating
            var digits = 0         // digit count of the current group
            var leading = 0        // value of the current group's first (up to) three digits
            var index = start
            while index < units.count {
                let unit = units[index]
                if Chars.isDigit(unit) {
                    let digit = Int(unit - 0x30)
                    value = min(value * 10 + digit, valueCap)
                    if digits < 3 { leading = leading * 10 + digit }
                    digits += 1
                } else if unit == Chars.colon || unit == Chars.dot {
                    switch separators {
                    case 0: groups.0 = value
                    case 1: groups.1 = value
                    case 2: groups.2 = value
                    default: return nil
                    }
                    separators += 1
                    value = 0
                    digits = 0
                    leading = 0
                } else if unit == close {
                    let fraction = switch digits {
                    case 0: 0
                    case 1: leading * 100
                    case 2: leading * 10
                    default: leading
                    }
                    let milliseconds: Int
                    switch separators {
                    case 1: milliseconds = groups.0 * 60_000 + min(value, 59) * 1000
                    case 2: milliseconds = groups.0 * 60_000 + min(groups.1, 59) * 1000 + fraction
                    case 3: milliseconds = groups.0 * 3_600_000 + min(groups.1, 59) * 60_000
                        + min(groups.2, 59) * 1000 + fraction
                    default: return nil // no separator: `[]`, `[10]`
                    }
                    return (milliseconds, index)
                } else {
                    return nil
                }
                index += 1
            }
            return nil // unclosed
        }
    }

    private static let offsetPrefix = Array("[offset:".utf16)

    /// Matches a whole (trimmed) line against Android's `^\[offset:\s*([+-]?\d+)\s*\]$` (case-insensitive).
    ///
    /// - Returns: `nil` if the line is not an offset tag; otherwise the offset in ms (`0` if it overflows `Int`, as
    ///   Kotlin's `toLongOrNull() ?: 0`).
    static func offsetTag(in line: ArraySlice<UInt16>) -> Int? {
        let units = Chars.trimmed(line)
        guard units.first == Chars.openBracket, units.last == Chars.closeBracket,
              units.count > offsetPrefix.count,
              zip(units, offsetPrefix).allSatisfy({ Chars.asciiLowercased($0) == $1 })
        else { return nil }

        // Java regex `\s`: [ \t\n\x0B\f\r]
        func isRegexSpace(_ unit: UInt16) -> Bool { unit == 0x20 || (0x09 ... 0x0D).contains(unit) }
        var body = units.dropFirst(offsetPrefix.count).dropLast()
        while let first = body.first, isRegexSpace(first) { body.removeFirst() }
        while let last = body.last, isRegexSpace(last) { body.removeLast() }
        var digits = body
        if let sign = digits.first, sign == Chars.plus || sign == Chars.minus { digits.removeFirst() }
        guard !digits.isEmpty, digits.allSatisfy(Chars.isDigit) else { return nil }
        return Int(Chars.string(body)) ?? 0
    }
}
