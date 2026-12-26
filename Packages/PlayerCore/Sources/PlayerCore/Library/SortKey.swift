import Foundation

/// Case-, diacritic- and width-insensitive folding to UTF-8 bytes ("Été" → "ete").
enum TextFolding {
    static func fold(_ text: String) -> [UInt8] {
        if text.utf8.allSatisfy({ $0 < 0x80 }) {
            return Array(text.lowercased().utf8) // fast path: most tags are ASCII
        }
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return Array(folded.precomposedStringWithCanonicalMapping.utf8)
    }
}

/// A precomputed sort key with `localizedStandardCompare`-like ordering: case- and diacritic-insensitive,
/// with numbers compared by value ("Track 2" < "Track 10"). Comparing two keys is a `memcmp`, so sorting
/// tens of thousands of rows never re-folds strings. `nil` and empty strings sort first.
public struct SortKey: Comparable, Hashable, Sendable {
    let bytes: [UInt8]

    public init(_ text: String?) {
        guard let text, !text.isEmpty else {
            bytes = []
            return
        }
        bytes = Self.encodingNumbers(TextFolding.fold(text))
    }

    public static func < (lhs: SortKey, rhs: SortKey) -> Bool {
        compare(lhs, rhs) < 0
    }

    /// Three-way comparison: negative, zero or positive.
    static func compare(_ lhs: SortKey, _ rhs: SortKey) -> Int {
        lhs.bytes.withUnsafeBufferPointer { a in
            rhs.bytes.withUnsafeBufferPointer { b in
                let common = min(a.count, b.count)
                if common > 0, let pa = a.baseAddress, let pb = b.baseAddress {
                    let result = memcmp(pa, pb, common)
                    if result != 0 { return Int(result) }
                }
                return a.count - b.count
            }
        }
    }

    /// Replaces each run of ASCII digits with a length marker (0x02…0x1F, below every printable
    /// character) followed by the digits without leading zeros, so byte order equals numeric order.
    private static func encodingNumbers(_ bytes: [UInt8]) -> [UInt8] {
        guard bytes.contains(where: isDigit) else { return bytes }
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count + 4)
        var index = 0
        while index < bytes.count {
            guard isDigit(bytes[index]) else {
                result.append(bytes[index])
                index += 1
                continue
            }
            var end = index
            while end < bytes.count, isDigit(bytes[end]) { end += 1 }
            var start = index
            while start < end - 1, bytes[start] == 0x30 { start += 1 } // keep one digit for "000"
            result.append(UInt8(min(end - start, 30)) + 1)
            result.append(contentsOf: bytes[start..<end])
            index = end
        }
        return result
    }

    private static func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }
}

/// A folded, searchable form of a string.
struct SearchKey: Hashable, Sendable {
    let bytes: [UInt8]

    init(_ text: String?) {
        bytes = text.map(TextFolding.fold) ?? []
    }

    func contains(_ token: [UInt8]) -> Bool {
        guard !token.isEmpty else { return true }
        guard token.count <= bytes.count else { return false }
        return bytes.withUnsafeBufferPointer { haystack in
            token.withUnsafeBufferPointer { needle in
                memmem(haystack.baseAddress, haystack.count, needle.baseAddress, needle.count) != nil
            }
        }
    }
}

/// A search query, folded once: case- and diacritic-insensitive ("ete" finds "Été Indien"). Every
/// whitespace-separated word must appear in one of the searched fields.
public struct SearchQuery: Hashable, Sendable {
    let tokens: [[UInt8]]

    public init(_ text: String) {
        tokens = TextFolding.fold(text)
            .split { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }
            .map(Array.init)
    }

    /// An empty query matches everything.
    public var isEmpty: Bool { tokens.isEmpty }

    /// Whether `fields` together match (for ad-hoc lists such as playlist names).
    public func matches(_ fields: String?...) -> Bool {
        matches(keys: fields.map(SearchKey.init))
    }

    func matches(keys: [SearchKey]) -> Bool {
        tokens.allSatisfy { token in keys.contains { $0.contains(token) } }
    }

    func matches(_ key: SearchKey) -> Bool {
        tokens.allSatisfy(key.contains)
    }

    func matches(_ first: SearchKey, _ second: SearchKey, _ third: SearchKey? = nil) -> Bool {
        tokens.allSatisfy { first.contains($0) || second.contains($0) || third?.contains($0) == true }
    }
}
