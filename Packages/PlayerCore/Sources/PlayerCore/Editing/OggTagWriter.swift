import Foundation

/// Ogg Opus (`.opus`) and Ogg Vorbis (`.ogg`, `.oga`): rewrites the comment header and copies the audio pages.
///
/// The first page (`OpusHead` / Vorbis identification header) is copied as is. The comment packet (and, for Vorbis,
/// the setup packet that shares its pages) is edited through ``VorbisComment`` and laid out on fresh header pages;
/// audio pages are copied verbatim. If the new header needs a different number of pages, every following page
/// is renumbered (sequence number and CRC; its audio bytes are still copied verbatim). Chained or multiplexed
/// streams are refused. Artwork is a base64 `METADATA_BLOCK_PICTURE` comment, as other players write it.
struct OggTagWriter: TagFormatWriter {
    enum Codec {
        case opus, vorbis

        /// Packets before the first audio packet.
        var headerPacketCount: Int { self == .opus ? 2 : 3 }
        /// The comment packet's magic prefix.
        var commentMagic: Data { self == .opus ? Data("OpusTags".utf8) : Data([3] + Array("vorbis".utf8)) }
    }

    /// One page as found in the file.
    struct Page: Equatable {
        var offset: Int64
        var headerType: UInt8
        var serial: UInt32
        var sequence: UInt32
        var lacing: [UInt8]
        var headerLength: Int { 27 + lacing.count }
        var bodyLength: Int { lacing.reduce(0) { $0 + Int($1) } }
        var end: Int64 { offset + Int64(headerLength + bodyLength) }
    }

    func plan(for edit: NormalizedEdit, source: SourceFile) throws -> [FileSegment] {
        // Read whole header packets.
        var pages: [Page] = []
        var packets: [Data] = []
        var packet = Data()
        var offset: Int64 = 0
        var codec: Codec?
        repeat {
            let page = try Self.readPage(source, at: offset)
            guard pages.isEmpty || page.serial == pages[0].serial else {
                throw TagWriterError.failed("Files with several Ogg streams can’t be edited.")
            }
            pages.append(page)
            var bodyOffset = page.offset + Int64(page.headerLength)
            for lace in page.lacing {
                packet.append(try source.read(bodyOffset..<bodyOffset + Int64(lace)))
                bodyOffset += Int64(lace)
                if lace < 255 {
                    packets.append(packet)
                    packet = Data()
                    if codec == nil { codec = try Self.codec(ofFirstPacket: packets[0]) }
                }
            }
            offset = page.end
        } while packets.count < (codec?.headerPacketCount ?? 1) && offset < source.size
        guard let codec, packets.count == codec.headerPacketCount, packet.isEmpty, pages.count >= 2,
              pages[0].lacing.count == 1, pages[0].lacing[0] < 255
        else { throw TagFormatError.corrupt("Unexpected Ogg header layout.") }
        let headerEnd = offset

        // Edit the comment packet.
        let comment = packets[1]
        guard comment.starts(with: codec.commentMagic) else { throw TagFormatError.corrupt("Missing Ogg comment header.") }
        var tags = try VorbisComment(parsing: comment.dropFirst(codec.commentMagic.count))
        tags.apply(edit)
        if case let .replace(image) = edit.artwork {
            tags.entries.append(.init(key: VorbisComment.pictureKey, value: FLACPicture.frontCover(image).base64EncodedString()))
        }
        var headerPackets = [codec.commentMagic + tags.serialized()]
        if codec == .vorbis { headerPackets.append(packets[2]) }

        let serial = pages[0].serial
        let newPages = Self.paginate(headerPackets, serial: serial, firstSequence: pages[0].sequence &+ 1)
        var segments: [FileSegment] = [.copy(0..<pages[0].end), .bytes(newPages.reduce(Data(), +))]
        let delta = Int64(newPages.count) - Int64(pages.count - 1)
        if delta == 0 {
            if headerEnd < source.size { segments.append(.copy(headerEnd..<source.size)) }
        } else {
            segments += try Self.renumberedPages(source, from: headerEnd, serial: serial, by: delta)
        }
        return segments
    }

    // MARK: Pages

    static func readPage(_ source: SourceFile, at offset: Int64) throws -> Page {
        let fixed = [UInt8](try source.read(offset..<offset + 27))
        guard fixed.starts(with: Array("OggS".utf8)), fixed[4] == 0 else { throw TagFormatError.corrupt("Invalid Ogg page.") }
        let lacing = [UInt8](try source.read(offset + 27..<offset + 27 + Int64(fixed[26])))
        let page = Page(
            offset: offset, headerType: fixed[5], serial: ByteEncoding.uint32LEValue(fixed[14..<18]),
            sequence: ByteEncoding.uint32LEValue(fixed[18..<22]), lacing: lacing
        )
        guard page.end <= source.size else { throw TagFormatError.corrupt("The Ogg file is truncated.") }
        return page
    }

    static func codec(ofFirstPacket packet: Data) throws -> Codec {
        if packet.starts(with: Data("OpusHead".utf8)) { return .opus }
        if packet.starts(with: Data([1] + Array("vorbis".utf8))) { return .vorbis }
        throw TagWriterError.failed("Only Ogg Opus and Ogg Vorbis files can be edited.")
    }

    /// Lays `packets` out on pages (at most 255 lacing values each). The last packet ends the last page, as the
    /// Opus and Vorbis specs require of the header pages. Header pages have granule position 0, or −1 on a page
    /// where no packet ends.
    static func paginate(_ packets: [Data], serial: UInt32, firstSequence: UInt32) -> [Data] {
        var pages: [Data] = []
        var lacing: [UInt8] = []
        var body = Data()
        var sequence = firstSequence
        var startsWithContinuation = false
        var endsAPacket = false

        func emit(nextIsContinuation: Bool) {
            pages.append(makePage(
                headerType: startsWithContinuation ? 0x01 : 0x00, granule: endsAPacket ? 0 : .max,
                serial: serial, sequence: sequence, lacing: lacing, body: body
            ))
            sequence &+= 1
            lacing = []
            body = Data()
            endsAPacket = false
            startsWithContinuation = nextIsContinuation
        }

        for packet in packets {
            var index = packet.startIndex
            while true {
                let count = min(255, packet.endIndex - index)
                lacing.append(UInt8(count))
                body.append(packet[index..<index + count])
                index += count
                let packetEnded = count < 255
                if packetEnded { endsAPacket = true }
                if lacing.count == 255 { emit(nextIsContinuation: !packetEnded) }
                if packetEnded { break }
            }
        }
        if !lacing.isEmpty { emit(nextIsContinuation: false) }
        return pages
    }

    static func makePage(headerType: UInt8, granule: UInt64, serial: UInt32, sequence: UInt32, lacing: [UInt8], body: Data) -> Data {
        var page = Data("OggS".utf8)
        page.append(0) // version
        page.append(headerType)
        page.append(contentsOf: (0..<8).map { UInt8(truncatingIfNeeded: granule >> (8 * $0)) })
        page.append(ByteEncoding.uint32LE(serial))
        page.append(ByteEncoding.uint32LE(sequence))
        page.append(ByteEncoding.uint32LE(0)) // CRC, filled in below
        page.append(UInt8(lacing.count))
        page.append(contentsOf: lacing)
        page.append(body)
        page.replaceSubrange(22..<26, with: ByteEncoding.uint32LE(OggCRC.checksum(page)))
        return page
    }

    /// The audio pages from `offset` with their sequence numbers moved by `delta` (new header and CRC bytes; the
    /// page bodies are verbatim copies). Bytes after the last page are copied as they are.
    static func renumberedPages(_ source: SourceFile, from offset: Int64, serial: UInt32, by delta: Int64) throws -> [FileSegment] {
        var segments: [FileSegment] = []
        var offset = offset
        while offset < source.size {
            guard try source.readPrefix(at: offset, count: 4) == Data("OggS".utf8) else {
                segments.append(.copy(offset..<source.size))
                break
            }
            let page = try readPage(source, at: offset)
            guard page.serial == serial else { throw TagWriterError.failed("Files with several Ogg streams can’t be edited.") }
            let bodyRange = page.offset + Int64(page.headerLength)..<page.end
            var header = try source.read(page.offset..<bodyRange.lowerBound)
            header.replaceSubrange(18..<22, with: ByteEncoding.uint32LE(UInt32(truncatingIfNeeded: Int64(page.sequence) + delta)))
            header.replaceSubrange(22..<26, with: ByteEncoding.uint32LE(0))
            let crc = OggCRC.checksum(try source.read(bodyRange), startingWith: OggCRC.checksum(header))
            header.replaceSubrange(22..<26, with: ByteEncoding.uint32LE(crc))
            segments.append(.bytes(header))
            if !bodyRange.isEmpty { segments.append(.copy(bodyRange)) }
            offset = page.end
        }
        return segments
    }
}

/// The Ogg page checksum: CRC-32 with polynomial 0x04C11DB7, MSB first, initial value 0, no final XOR.
enum OggCRC {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index) << 24
        for _ in 0..<8 { value = value & 0x8000_0000 != 0 ? (value << 1) ^ 0x04C1_1DB7 : value << 1 }
        return value
    }

    static func checksum(_ data: Data, startingWith crc: UInt32 = 0) -> UInt32 {
        data.reduce(crc) { crc, byte in (crc << 8) ^ table[Int((crc >> 24) ^ UInt32(byte))] }
    }
}
