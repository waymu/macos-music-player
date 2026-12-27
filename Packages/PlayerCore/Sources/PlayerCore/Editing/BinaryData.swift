import Foundation

/// A structural problem found while parsing or rebuilding a tag container.
enum TagFormatError: Error, Equatable {
    /// The file is damaged or not what its extension claims.
    case corrupt(String)
    /// The file is valid but uses a variant this writer deliberately doesn't edit (e.g. ID3v2.2, fragmented MP4).
    case unsupported(String)
}

/// Bounds-checked sequential reader over a `Data` value (offsets are relative to `data.startIndex`).
struct ByteReader {
    let data: Data
    private(set) var offset = 0

    init(_ data: Data) {
        self.data = data
    }

    var remaining: Int { data.count - offset }
    var isAtEnd: Bool { remaining <= 0 }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, count <= remaining else { throw TagFormatError.corrupt("Unexpected end of tag data.") }
        let start = data.startIndex + offset
        offset += count
        return data.subdata(in: start..<start + count)
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= remaining else { throw TagFormatError.corrupt("Unexpected end of tag data.") }
        offset += count
    }

    mutating func uint8() throws -> UInt8 {
        try bytes(1)[0]
    }

    mutating func uint32BE() throws -> UInt32 {
        try bytes(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    mutating func uint64BE() throws -> UInt64 {
        try bytes(8).reduce(0) { $0 << 8 | UInt64($1) }
    }

    mutating func uint32LE() throws -> UInt32 {
        try bytes(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// The rest of the data.
    mutating func rest() -> Data {
        let start = data.startIndex + offset
        offset = data.count
        return data.subdata(in: start..<data.endIndex)
    }
}

/// Integer encoders used by the tag serializers.
enum ByteEncoding {
    static func uint16BE(_ value: Int) -> Data {
        Data([UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    static func uint24BE(_ value: Int) -> Data {
        Data([UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    static func uint32BE(_ value: UInt32) -> Data {
        Data([UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16),
              UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    static func uint64BE(_ value: UInt64) -> Data {
        Data((0..<8).reversed().map { UInt8(truncatingIfNeeded: value >> (UInt64($0) * 8)) })
    }

    static func uint32LE(_ value: UInt32) -> Data {
        Data(uint32BE(value).reversed())
    }

    /// ID3v2 "synchsafe" integer: 4 bytes of 7 bits each (max 2^28 - 1).
    static func syncsafe(_ value: Int) -> Data {
        Data([UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F), UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)])
    }

    /// Decodes a synchsafe integer; `nil` if any byte has its high bit set.
    static func syncsafeValue(_ bytes: Data) -> Int? {
        guard bytes.count == 4, bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        return bytes.reduce(0) { $0 << 7 | Int($1) }
    }

    static func uint32Value(_ bytes: Data) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// A little-endian 32-bit value from 4 bytes.
    static func uint32LEValue(_ bytes: some Collection<UInt8>) -> UInt32 {
        bytes.reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }
}

extension Data {
    /// `true` if the bytes at `offset` (relative) equal `prefix`.
    func hasBytes(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
        guard offset >= 0, count >= offset + prefix.count else { return false }
        return zip(self[(startIndex + offset)...], prefix).allSatisfy { $0 == $1 }
    }

    /// The ASCII/Latin-1 string of these bytes.
    var latin1String: String {
        String(decoding: self.map { UInt16($0) }, as: UTF16.self)
    }
}
