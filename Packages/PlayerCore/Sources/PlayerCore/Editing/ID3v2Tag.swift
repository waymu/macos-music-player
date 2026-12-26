import Foundation

/// One ID3v2.3/2.4 frame. `body` is stored without unsynchronisation; other frame flags are kept as stored.
struct ID3v2Frame: Sendable, Equatable {
    var id: String
    var flags: UInt16
    var body: Data
}

/// An ID3v2.3 or ID3v2.4 tag at the start of an MP3 file.
///
/// Parsing undoes (tag- and frame-level) unsynchronisation and skips the extended header; serializing writes
/// the same major version without unsynchronisation, extended header or footer, so untouched frames keep
/// their exact bodies and flags. ID3v2.2 tags are rejected (``TagFormatError/unsupported(_:)``).
struct ID3v2Tag: Sendable, Equatable {
    var version: UInt8
    var frames: [ID3v2Frame]
    /// Bytes the tag occupied in the original file (header, body, footer); 0 for a new tag.
    var originalSize: Int

    static let headerSize = 10
    /// The largest tag body a synchsafe size can describe.
    static let maxBodySize = (1 << 28) - 1

    init(version: UInt8 = 4, frames: [ID3v2Frame] = [], originalSize: Int = 0) {
        self.version = version
        self.frames = frames
        self.originalSize = originalSize
    }

    // MARK: Reading

    /// Total size (incl. header and footer) of the ID3v2 tag that starts `header`, or `nil` if there is none.
    static func totalSize(header: Data) throws -> Int? {
        guard header.count >= headerSize, header.hasBytes(Array("ID3".utf8)) else { return nil }
        let bytes = [UInt8](header.prefix(headerSize))
        guard bytes[3] != 0xFF, bytes[4] != 0xFF,
              let bodySize = ByteEncoding.syncsafeValue(Data(bytes[6..<10]))
        else { throw TagFormatError.corrupt("Invalid ID3 tag header.") }
        let hasFooter = bytes[3] >= 4 && bytes[5] & 0x10 != 0
        return headerSize + bodySize + (hasFooter ? headerSize : 0)
    }

    /// Reads the tag at the start of `source`; `nil` if the file has none.
    static func read(from source: SourceFile) throws -> ID3v2Tag? {
        let header = try source.readPrefix(at: 0, count: headerSize)
        guard let total = try totalSize(header: header) else { return nil }
        let version = header[header.startIndex + 3]
        guard version >= 3 else { throw TagFormatError.unsupported("ID3v2.\(version) tag") }
        guard version == 3 || version == 4 else { throw TagFormatError.unsupported("ID3v2.\(version) tag") }
        let bodySize = ByteEncoding.syncsafeValue(header.subdata(in: header.startIndex + 6..<header.startIndex + 10)) ?? 0
        guard Int64(total) <= source.size else { throw TagFormatError.corrupt("The ID3 tag is truncated.") }
        let body = try source.read(Int64(headerSize)..<Int64(headerSize + bodySize))
        return try ID3v2Tag(version: version, flags: header[header.startIndex + 5], body: body, totalSize: total)
    }

    init(version: UInt8, flags: UInt8, body rawBody: Data, totalSize: Int) throws {
        let tagUnsync = flags & 0x80 != 0
        var body = rawBody
        // ID3v2.3 unsynchronises the whole tag body; ID3v2.4 does it per frame.
        if version == 3, tagUnsync { body = Self.removingUnsynchronisation(body) }
        var reader = ByteReader(body)
        if flags & 0x40 != 0 {
            let sizeBytes = try reader.bytes(4)
            if version == 3 {
                try reader.skip(Int(ByteEncoding.uint32Value(sizeBytes)))
            } else {
                guard let size = ByteEncoding.syncsafeValue(sizeBytes), size >= 6 else {
                    throw TagFormatError.corrupt("Invalid ID3 extended header.")
                }
                try reader.skip(size - 4)
            }
        }
        let framesData = reader.rest()
        let parsed = Self.parseFrames(framesData, version: version, tagUnsync: tagUnsync, syncsafeSizes: version == 4)
            // Some old writers (e.g. early iTunes) stored plain 32-bit frame sizes in ID3v2.4 tags.
            ?? (version == 4 ? Self.parseFrames(framesData, version: version, tagUnsync: tagUnsync, syncsafeSizes: false) : nil)
        guard let parsed else { throw TagFormatError.corrupt("Invalid ID3 frame layout.") }
        self.init(version: version, frames: parsed, originalSize: totalSize)
    }

    /// Frames up to the padding; `nil` unless the layout is consistent all the way to the end.
    private static func parseFrames(_ data: Data, version: UInt8, tagUnsync: Bool, syncsafeSizes: Bool) -> [ID3v2Frame]? {
        let bytes = [UInt8](data)
        var frames: [ID3v2Frame] = []
        var offset = 0
        while offset + headerSize <= bytes.count {
            if bytes[offset] == 0 { return frames } // padding
            let idBytes = bytes[offset..<offset + 4]
            guard idBytes.allSatisfy({ (0x41...0x5A).contains($0) || (0x30...0x39).contains($0) }) else { return nil }
            let sizeBytes = Data(bytes[offset + 4..<offset + 8])
            let size = syncsafeSizes ? ByteEncoding.syncsafeValue(sizeBytes) : Int(ByteEncoding.uint32Value(sizeBytes))
            guard let size, offset + headerSize + size <= bytes.count else { return nil }
            var flags = UInt16(bytes[offset + 8]) << 8 | UInt16(bytes[offset + 9])
            var body = Data(bytes[offset + headerSize..<offset + headerSize + size])
            if version == 4, tagUnsync || flags & 0x0002 != 0 {
                body = removingUnsynchronisation(body)
                flags &= ~0x0002
            }
            frames.append(ID3v2Frame(id: String(decoding: idBytes, as: UTF8.self), flags: flags, body: body))
            offset += headerSize + size
        }
        // Fewer than 10 bytes left: only padding is allowed.
        return bytes[offset...].allSatisfy { $0 == 0 } ? frames : nil
    }

    /// Reverses unsynchronisation: every `FF 00` becomes `FF`.
    static func removingUnsynchronisation(_ data: Data) -> Data {
        var result = Data(capacity: data.count)
        var previousWasFF = false
        for byte in data {
            if previousWasFF, byte == 0 {
                previousWasFF = false
                continue
            }
            result.append(byte)
            previousWasFF = byte == 0xFF
        }
        return result
    }

    // MARK: Writing

    /// The serialized tag. When it fits in `originalSize`, it is padded to exactly that size so the audio
    /// stays at the same offset; otherwise it gets ``TagPadding/defaultSize`` bytes of padding.
    func serialized() throws -> Data {
        var framesData = Data()
        for frame in frames {
            guard frame.id.utf8.count == 4 else { throw TagFormatError.corrupt("Invalid ID3 frame ID.") }
            framesData.append(contentsOf: Array(frame.id.utf8))
            if version == 4 {
                guard frame.body.count <= Self.maxBodySize else { throw TagWriterError.failed("A tag value is too large.") }
                framesData.append(ByteEncoding.syncsafe(frame.body.count))
            } else {
                framesData.append(ByteEncoding.uint32BE(UInt32(frame.body.count)))
            }
            framesData.append(contentsOf: [UInt8(frame.flags >> 8), UInt8(frame.flags & 0xFF)])
            framesData.append(frame.body)
        }
        let padding = TagPadding.amount(newSize: Self.headerSize + framesData.count, availableSpace: originalSize)
        let bodySize = framesData.count + padding
        guard bodySize <= Self.maxBodySize else { throw TagWriterError.failed("The tags are too large for an MP3 file.") }
        var tag = Data(Array("ID3".utf8) + [version, 0, 0])
        tag.append(ByteEncoding.syncsafe(bodySize))
        tag.append(framesData)
        tag.append(Data(count: padding))
        return tag
    }
}

/// Padding policy shared by the MP3 and FLAC writers.
enum TagPadding {
    /// Padding added when the new tags don't fit in the old space.
    static let defaultSize = 2048
    /// Larger leftovers (e.g. after removing a big picture) are not kept as padding.
    static let maxReusedSize = 256 * 1024

    /// Keeps the audio at its old offset when the new tags fit with a reasonable leftover; else the default.
    static func amount(newSize: Int, availableSpace: Int, minimum: Int = 0) -> Int {
        let leftover = availableSpace - newSize
        return (minimum...maxReusedSize).contains(leftover) ? leftover : defaultSize
    }
}
