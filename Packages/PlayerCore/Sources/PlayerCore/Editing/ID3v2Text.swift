import Foundation

/// ID3v2 text encodings: decoding existing frames and encoding new ones.
///
/// New text is written as UTF-8 (encoding 3) in ID3v2.4 tags. ID3v2.3 has no UTF-8, so it gets
/// ISO-8859-1 (encoding 0) when every character fits, otherwise UTF-16 with a BOM (encoding 1).
enum ID3v2Text {
    static func encode(_ text: String, version: UInt8) -> (encoding: UInt8, bytes: Data) {
        if version >= 4 { return (3, Data(text.utf8)) }
        if text.unicodeScalars.allSatisfy({ $0.value < 0x100 }) {
            return (0, Data(text.unicodeScalars.map { UInt8($0.value) }))
        }
        return (1, utf16WithBOM(text))
    }

    /// Encodes `text` in a given encoding (used for descriptions, which must match the frame's encoding).
    static func encode(_ text: String, encoding: UInt8) -> Data {
        switch encoding {
        case 1: utf16WithBOM(text)
        case 2: Data(text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })
        case 3: Data(text.utf8)
        default: Data(text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
        }
    }

    static func terminator(for encoding: UInt8) -> Data {
        encoding == 1 || encoding == 2 ? Data([0, 0]) : Data([0])
    }

    /// Decodes text, dropping a BOM and trailing NULs.
    static func decode(_ data: Data, encoding: UInt8) -> String {
        let bytes = [UInt8](data)
        let text: String
        switch encoding {
        case 1, 2:
            var bigEndian = encoding == 2
            var start = 0
            if bytes.count >= 2, encoding == 1 {
                if bytes[0] == 0xFE, bytes[1] == 0xFF { bigEndian = true; start = 2 }
                if bytes[0] == 0xFF, bytes[1] == 0xFE { bigEndian = false; start = 2 }
            }
            var units: [UInt16] = []
            var index = start
            while index + 1 < bytes.count {
                units.append(bigEndian ? UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
                                       : UInt16(bytes[index + 1]) << 8 | UInt16(bytes[index]))
                index += 2
            }
            text = String(decoding: units, as: UTF16.self)
        case 3:
            text = String(decoding: bytes, as: UTF8.self)
        default:
            text = Data(bytes).latin1String
        }
        return String(text.reversed().drop { $0 == "\0" }.reversed())
    }

    /// Splits at the first terminator for `encoding`: (decoded text before it, bytes after it).
    static func splitTerminated(_ data: Data, encoding: UInt8) -> (text: String, rest: Data) {
        let bytes = [UInt8](data)
        let wide = encoding == 1 || encoding == 2
        var index = 0
        while index < bytes.count {
            if wide {
                if index + 1 < bytes.count, bytes[index] == 0, bytes[index + 1] == 0 {
                    return (decode(Data(bytes[..<index]), encoding: encoding), Data(bytes[(index + 2)...]))
                }
                index += 2
            } else {
                if bytes[index] == 0 {
                    return (decode(Data(bytes[..<index]), encoding: encoding), Data(bytes[(index + 1)...]))
                }
                index += 1
            }
        }
        return (decode(data, encoding: encoding), Data())
    }

    private static func utf16WithBOM(_ text: String) -> Data {
        Data([0xFF, 0xFE] + text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
    }
}

// MARK: - Frame inspection and construction

extension ID3v2Frame {
    /// The frame's content without grouping/data-length prefixes; `nil` if it is compressed or encrypted.
    func content(version: UInt8) -> Data? {
        var skip = 0
        if version == 4 {
            if flags & 0x000C != 0 { return nil } // compression, encryption
            if flags & 0x0040 != 0 { skip += 1 }  // grouping identity
            if flags & 0x0001 != 0 { skip += 4 }  // data length indicator
        } else {
            if flags & 0x00C0 != 0 { return nil } // compression, encryption
            if flags & 0x0020 != 0 { skip += 1 }  // grouping identity
        }
        guard body.count >= skip else { return nil }
        return body.dropFirst(skip)
    }

    /// The value of a text frame (`T***`).
    func textValue(version: UInt8) -> String? {
        guard id.hasPrefix("T"), let content = content(version: version), let encoding = content.first else { return nil }
        return ID3v2Text.decode(content.dropFirst(), encoding: encoding)
    }

    /// The description of a `TXXX` frame.
    func userTextDescription(version: UInt8) -> String? {
        guard id == "TXXX", let content = content(version: version), let encoding = content.first else { return nil }
        return ID3v2Text.splitTerminated(content.dropFirst(), encoding: encoding).text
    }

    /// The (language, description) of a `COMM` or `USLT` frame.
    func languageAndDescription(version: UInt8) -> (language: Data, description: String)? {
        guard id == "COMM" || id == "USLT", let content = content(version: version), content.count >= 4,
              let encoding = content.first
        else { return nil }
        let language = content.dropFirst().prefix(3)
        return (Data(language), ID3v2Text.splitTerminated(content.dropFirst(4), encoding: encoding).text)
    }

    /// The picture type byte of an `APIC` frame (3 = front cover).
    func pictureType(version: UInt8) -> UInt8? {
        guard id == "APIC", let content = content(version: version), content.count >= 2 else { return nil }
        let mimeAndRest = ID3v2Text.splitTerminated(content.dropFirst(), encoding: 0).rest
        return mimeAndRest.first
    }

    /// A text information frame.
    static func text(_ id: String, _ value: String, version: UInt8) -> ID3v2Frame {
        let (encoding, bytes) = ID3v2Text.encode(value, version: version)
        return ID3v2Frame(id: id, flags: 0, body: Data([encoding]) + bytes)
    }

    /// A `COMM` or `USLT` frame with an empty description.
    static func languageText(_ id: String, language: Data, _ value: String, version: UInt8) -> ID3v2Frame {
        let (encoding, bytes) = ID3v2Text.encode(value, version: version)
        var body = Data([encoding])
        body.append(language)
        body.append(ID3v2Text.encode("", encoding: encoding))
        body.append(ID3v2Text.terminator(for: encoding))
        body.append(bytes)
        return ID3v2Frame(id: id, flags: 0, body: body)
    }

    /// A front-cover `APIC` frame with an empty description.
    static func frontCover(_ image: ArtworkImage) -> ID3v2Frame {
        var body = Data([0])
        body.append(contentsOf: Array(image.kind.mimeType.utf8))
        body.append(contentsOf: [0, 3, 0]) // MIME terminator, picture type, empty Latin-1 description
        body.append(image.data)
        return ID3v2Frame(id: "APIC", flags: 0, body: body)
    }
}
