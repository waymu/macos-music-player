import Foundation

/// A four-character MP4 atom type. Characters map to single bytes (Mac Roman/Latin-1), so `"©nam"` is `A9 6E 61 6D`.
struct FourCC: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    let value: UInt32

    init(value: UInt32) {
        self.value = value
    }

    init(_ string: String) {
        value = string.unicodeScalars.prefix(4).reduce(0) { $0 << 8 | ($1.value & 0xFF) }
    }

    init(stringLiteral: String) {
        self.init(stringLiteral)
    }

    var data: Data { ByteEncoding.uint32BE(value) }
    var description: String { data.latin1String }
}

/// An MP4 box held in memory. Only the container types we need to edit are parsed into children; every other
/// box is a leaf whose payload is kept byte-for-byte.
struct MP4Box: Sendable, Equatable {
    var type: FourCC
    /// A leaf's content, or the bytes a container has before its children (a full box's version and flags).
    var payload: Data
    /// `nil` for leaves.
    var children: [MP4Box]?
    /// Bytes after a container's last child (e.g. a QuickTime `udta` terminator), preserved.
    var trailer = Data()

    /// Containers on the paths `moov/udta/meta/ilst` and `moov/trak/mdia/minf/stbl`.
    static let containerTypes: Set<FourCC> = ["moov", "trak", "mdia", "minf", "stbl", "udta", "meta", "ilst"]

    init(type: FourCC, payload: Data, children: [MP4Box]? = nil) {
        self.type = type
        self.payload = payload
        self.children = children
    }

    /// Parses a box's content (the bytes after its header).
    init(type: FourCC, content: Data, containers: Set<FourCC> = Self.containerTypes) throws {
        self.type = type
        guard containers.contains(type) else {
            payload = content
            return
        }
        // ISO `meta` is a full box (4 bytes of version/flags before its children); QuickTime's isn't.
        let prefixLength = type == "meta" && content.count >= 4 && ByteEncoding.uint32Value(content.prefix(4)) == 0 ? 4 : 0
        payload = content.prefix(prefixLength)
        (children, trailer) = try Self.parseChildren(content.dropFirst(prefixLength), containers: containers)
    }

    /// Splits `data` into boxes; trailing bytes that can't form a box are returned separately.
    static func parseChildren(_ data: Data, containers: Set<FourCC> = Self.containerTypes) throws -> ([MP4Box], Data) {
        var reader = ByteReader(data)
        var children: [MP4Box] = []
        while reader.remaining >= 8 {
            let start = reader.offset
            var size = Int(try reader.uint32BE())
            let type = FourCC(value: try reader.uint32BE())
            var headerSize = 8
            if size == 1 {
                size = Int(clamping: try reader.uint64BE())
                headerSize = 16
            } else if size == 0 {
                // "To the end" is only meaningful at the top level; keep the rest verbatim.
                let rest = data.subdata(in: data.startIndex + start..<data.endIndex)
                return (children, rest)
            }
            guard size >= headerSize, size <= data.count - start else { // no `start + size` overflow
                throw TagFormatError.corrupt("Invalid size of MP4 atom “\(type)”.")
            }
            let content = try reader.bytes(size - headerSize)
            // A container we can't parse is kept as an opaque leaf; editing code refuses to descend into it.
            children.append((try? MP4Box(type: type, content: content, containers: containers)) ?? MP4Box(type: type, payload: content))
        }
        return (children, reader.rest())
    }

    func serialized() -> Data {
        var content = payload
        if let children {
            for child in children { content.append(child.serialized()) }
            content.append(trailer)
        }
        let size = 8 + content.count
        var data = Data()
        if size <= Int(UInt32.max) {
            data.append(ByteEncoding.uint32BE(UInt32(size)))
            data.append(type.data)
        } else {
            data.append(ByteEncoding.uint32BE(1))
            data.append(type.data)
            data.append(ByteEncoding.uint64BE(UInt64(size + 8)))
        }
        data.append(content)
        return data
    }

    /// Calls `body` with the first child container of `type`, creating it with `make` if missing (appended).
    /// Throws if that child exists but couldn't be parsed as a container.
    mutating func withContainer(_ type: FourCC, make: () -> MP4Box, _ body: (inout MP4Box) throws -> Void) throws {
        guard var list = children else { throw TagFormatError.corrupt("Unexpected MP4 atom “\(self.type)”.") }
        let index: Int
        if let existing = list.firstIndex(where: { $0.type == type }) {
            index = existing
        } else {
            list.append(make())
            index = list.count - 1
        }
        guard list[index].children != nil else { throw TagFormatError.corrupt("Unreadable MP4 atom “\(type)”.") }
        try body(&list[index])
        children = list
    }

    /// Calls `body` for every descendant reached through `path` (e.g. `["trak", "mdia"]`), without creating any.
    /// Throws if a box on the path couldn't be parsed as a container.
    mutating func forEachDescendant(path: ArraySlice<FourCC>, _ body: (inout MP4Box) throws -> Void) throws {
        guard let next = path.first else {
            try body(&self)
            return
        }
        guard var list = children else { throw TagFormatError.corrupt("Unreadable MP4 atom “\(type)”.") }
        for index in list.indices where list[index].type == next {
            try list[index].forEachDescendant(path: path.dropFirst(), body)
        }
        children = list
    }
}

/// A box at the top level of an MP4 file.
struct MP4TopLevelAtom: Sendable, Equatable {
    var type: FourCC
    /// Range in the file, header included.
    var range: Range<Int64>
    var headerSize: Int

    /// Lists the top-level atoms; throws if any atom runs past the end of the file (a truncated file).
    static func list(in source: SourceFile) throws -> (atoms: [MP4TopLevelAtom], trailingStart: Int64) {
        var atoms: [MP4TopLevelAtom] = []
        var offset: Int64 = 0
        while source.size - offset >= 8 {
            var reader = ByteReader(try source.read(offset..<offset + 8))
            var size = Int64(try reader.uint32BE())
            let type = FourCC(value: try reader.uint32BE())
            var headerSize = 8
            if size == 1 {
                guard source.size - offset >= 16 else { throw TagFormatError.corrupt("The MP4 file is truncated.") }
                var wide = ByteReader(try source.read(offset + 8..<offset + 16))
                size = Int64(clamping: try wide.uint64BE())
                headerSize = 16
            } else if size == 0 {
                size = source.size - offset
            }
            guard size >= headerSize, size <= source.size - offset else { // no `offset + size` overflow
                throw TagFormatError.corrupt("The MP4 file is truncated.")
            }
            atoms.append(MP4TopLevelAtom(type: type, range: offset..<offset + size, headerSize: headerSize))
            offset += size
        }
        return (atoms, offset)
    }
}
