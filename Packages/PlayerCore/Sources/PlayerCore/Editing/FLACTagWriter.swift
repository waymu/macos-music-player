import Foundation

/// FLAC: rewrites the metadata blocks and copies the audio frames verbatim.
///
/// `STREAMINFO` stays first; other blocks (`SEEKTABLE`, `APPLICATION`, `CUESHEET`, other pictures, …) keep their
/// order and bytes. The `VORBIS_COMMENT` block is edited in place (created after `STREAMINFO` if missing); a new
/// front cover goes where the first picture was. Padding is merged into one final `PADDING` block sized so the
/// audio stays at its old offset when the metadata fits, otherwise ``TagPadding/defaultSize``. A leading ID3v2
/// tag (non-standard, but seen in the wild) is copied unchanged.
struct FLACTagWriter: TagFormatWriter {
    struct Block: Sendable, Equatable {
        var type: UInt8
        var body: Data
    }

    enum BlockType {
        static let streamInfo: UInt8 = 0
        static let padding: UInt8 = 1
        static let vorbisComment: UInt8 = 4
        static let picture: UInt8 = 6
    }

    static let maxBlockSize = (1 << 24) - 1

    func plan(for edit: NormalizedEdit, source: SourceFile) throws -> [FileSegment] {
        let prefix = Int64(try ID3v2Tag.totalSize(header: try source.readPrefix(at: 0, count: ID3v2Tag.headerSize)) ?? 0)
        guard try source.readPrefix(at: prefix, count: 4).hasBytes(Array("fLaC".utf8)) else {
            throw TagFormatError.corrupt("Missing FLAC stream marker.")
        }
        let (blocks, audioStart) = try Self.readBlocks(source, from: prefix + 4)
        let newBlocks = try Self.apply(edit, to: blocks.filter { $0.type != BlockType.padding })
        let metadata = try Self.serialize(newBlocks, availableSpace: Int(audioStart - prefix - 4))
        var segments: [FileSegment] = []
        if prefix > 0 { segments.append(.copy(0..<prefix)) }
        segments.append(.bytes(Data("fLaC".utf8) + metadata))
        if audioStart < source.size { segments.append(.copy(audioStart..<source.size)) }
        return segments
    }

    /// The metadata blocks and the offset of the first audio frame.
    static func readBlocks(_ source: SourceFile, from start: Int64) throws -> (blocks: [Block], audioStart: Int64) {
        var blocks: [Block] = []
        var offset = start
        var isLast = false
        while !isLast {
            let header = [UInt8](try source.read(offset..<offset + 4))
            isLast = header[0] & 0x80 != 0
            let type = header[0] & 0x7F
            guard type != 127 else { throw TagFormatError.corrupt("Invalid FLAC metadata block.") }
            let length = Int64(header[1]) << 16 | Int64(header[2]) << 8 | Int64(header[3])
            blocks.append(Block(type: type, body: try source.read(offset + 4..<offset + 4 + length)))
            offset += 4 + length
        }
        guard let first = blocks.first, first.type == BlockType.streamInfo, first.body.count == 34,
              blocks.dropFirst().allSatisfy({ $0.type != BlockType.streamInfo })
        else { throw TagFormatError.corrupt("Invalid FLAC STREAMINFO block.") }
        // The metadata must end exactly where the first frame (sync code 0xFFF8/0xFFF9) starts.
        let sync = [UInt8](try source.readPrefix(at: offset, count: 2))
        guard sync.isEmpty || (sync.count == 2 && sync[0] == 0xFF && sync[1] & 0xFE == 0xF8) else {
            throw TagFormatError.corrupt("FLAC audio frames don’t start after the metadata.")
        }
        return (blocks, offset)
    }

    static func apply(_ edit: NormalizedEdit, to blocks: [Block]) throws -> [Block] {
        var blocks = blocks
        if let index = blocks.firstIndex(where: { $0.type == BlockType.vorbisComment }) {
            var comment = try VorbisComment(parsing: blocks[index].body)
            comment.apply(edit)
            blocks[index].body = comment.serialized()
        } else {
            var comment = VorbisComment()
            comment.apply(edit)
            if !comment.entries.isEmpty {
                blocks.insert(Block(type: BlockType.vorbisComment, body: comment.serialized()), at: 1)
            }
        }
        switch edit.artwork {
        case .keep:
            break
        case .remove:
            blocks.removeAll { $0.type == BlockType.picture }
        case let .replace(image):
            let isFrontCover: (Block) -> Bool = { $0.type == BlockType.picture && FLACPicture.type(of: $0.body) == 3 }
            let insertionIndex = blocks.firstIndex { $0.type == BlockType.picture } ?? blocks.count
            let newBlock = Block(type: BlockType.picture, body: FLACPicture.frontCover(image))
            blocks = blocks[..<insertionIndex].filter { !isFrontCover($0) } + [newBlock]
                + blocks[insertionIndex...].filter { !isFrontCover($0) }
        }
        return blocks
    }

    /// Serializes blocks (without the `fLaC` marker), appending a `PADDING` block per ``TagPadding``.
    static func serialize(_ blocks: [Block], availableSpace: Int) throws -> Data {
        var blocks = blocks
        let contentSize = blocks.reduce(0) { $0 + 4 + $1.body.count }
        let leftover = availableSpace - contentSize
        if leftover != 0 {
            // A PADDING block needs a 4-byte header, so leftovers of 1–3 bytes can't be reused.
            let paddingBody = (4...TagPadding.maxReusedSize + 4).contains(leftover) ? leftover - 4 : TagPadding.defaultSize
            blocks.append(Block(type: BlockType.padding, body: Data(count: paddingBody)))
        }
        var data = Data()
        for (index, block) in blocks.enumerated() {
            guard block.body.count <= maxBlockSize else {
                throw TagWriterError.failed(block.type == BlockType.picture
                    ? "The artwork is too large for a FLAC file (16 MB maximum)."
                    : "The tags are too large for a FLAC file.")
            }
            data.append(block.type | (index == blocks.count - 1 ? 0x80 : 0))
            data.append(ByteEncoding.uint24BE(block.body.count))
            data.append(block.body)
        }
        return data
    }
}
