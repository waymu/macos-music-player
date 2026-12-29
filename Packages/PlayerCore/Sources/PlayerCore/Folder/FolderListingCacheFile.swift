import Foundation

/// The on-disk format of a sidebar folder's saved read (``FolderListing/scan(_:cache:progressEvery:progress:)``): its
/// list first, small, to show at launch; then every folder and audio file the read went through, for the next read to
/// compare with. Little-endian; a string is its UTF-8 byte count (UInt16), then its bytes.
///
/// | Offset | Size | Field |
/// |---|---|---|
/// | 0 | 4 | magic `ABLF` |
/// | 4 | 4 | format version (``version``) |
/// | 8 | 4 | the list's byte count *n* (UInt32) |
/// | 12 | 8 | FNV-1a hash of the list (UInt64) |
/// | 20 | 8 | FNV-1a hash of the items (UInt64) |
/// | 28 | *n* | the list, in list order: per audio file, its path below the folder (string) and size (Int64) |
/// | 28 + *n* | rest | the items, depth-first in list order: per folder or audio file, its name (string), 1 for a folder or 0 (UInt8), the number of items from it to the end of what it holds (UInt32), and a folder's modification date in nanoseconds since 1970 (Int64; ``unknownDate``: read it again) |
///
/// The Documents-like fixture (~40,000 folders read, 900 audio files) takes about 1.3 MB.
enum FolderListingCacheFile {
    static let version: UInt32 = 1
    /// A folder's date when it has to be read again next time (unreadable, hidden, or changed just before the read).
    static let unknownDate = Int64.min
    private static let magic = Array("ABLF".utf8)
    private static let headerSize = 28

    struct File: Equatable {
        var path: String
        var size: Int64
    }

    struct Item: Equatable {
        var name: String
        var isFolder: Bool
        /// Items from this one to the end of what it holds: 1 for a file or an empty folder.
        var count: UInt32
        var date: Int64
    }

    static func encode(files: [File], items: [Item]) -> Data {
        var list: [UInt8] = []
        for file in files {
            append(file.path, to: &list)
            append(file.size, to: &list)
        }
        var tree: [UInt8] = []
        tree.reserveCapacity(items.count * 32)
        for item in items {
            append(item.name, to: &tree)
            tree.append(item.isFolder ? 1 : 0)
            append(item.count, to: &tree)
            append(item.date, to: &tree)
        }
        var header = magic
        append(version, to: &header)
        append(UInt32(list.count), to: &header)
        append(hash(list), to: &header)
        append(hash(tree), to: &header)
        return Data(header + list + tree)
    }

    /// The saved list, or nil if `data` isn't an intact file of this format version.
    static func files(in data: Data) -> [File]? {
        data.withUnsafeBytes { bytes in
            guard let (list, _) = sections(of: bytes) else { return nil }
            var reader = Reader(bytes: list)
            var files: [File] = []
            while !reader.isAtEnd {
                guard let path = reader.string(), let size = reader.integer(Int64.self) else { return nil }
                files.append(File(path: path, size: size))
            }
            return files
        }
    }

    /// The saved items, or nil if `data` isn't an intact file of this format version.
    static func items(in data: Data) -> [Item]? {
        data.withUnsafeBytes { bytes in
            guard let (_, tree) = sections(of: bytes) else { return nil }
            var reader = Reader(bytes: tree)
            var items: [Item] = []
            while !reader.isAtEnd {
                guard let name = reader.string(), let isFolder = reader.integer(UInt8.self), let count = reader.integer(UInt32.self),
                      let date = reader.integer(Int64.self)
                else { return nil }
                items.append(Item(name: name, isFolder: isFolder == 1, count: count, date: date))
            }
            // What the walk relies on: the first item is the folder holding all the others, and each holds a whole run.
            guard items.first.map({ $0.isFolder && Int($0.count) == items.count }) == true,
                  items.indices.allSatisfy({ items[$0].count >= 1 && $0 + Int(items[$0].count) <= items.count })
            else { return nil }
            return items
        }
    }

    /// The list and the items, if the header is this format's and both hashes match.
    private static func sections(of bytes: UnsafeRawBufferPointer) -> (UnsafeRawBufferPointer, UnsafeRawBufferPointer)? {
        guard bytes.count >= headerSize, bytes.prefix(4).elementsEqual(magic) else { return nil }
        var header = Reader(bytes: UnsafeRawBufferPointer(rebasing: bytes[4 ..< headerSize]))
        guard header.integer(UInt32.self) == version, let listSize = header.integer(UInt32.self).map(Int.init),
              let listHash = header.integer(UInt64.self), let treeHash = header.integer(UInt64.self),
              listSize <= bytes.count - headerSize
        else { return nil }
        let list = UnsafeRawBufferPointer(rebasing: bytes[headerSize ..< headerSize + listSize])
        let tree = UnsafeRawBufferPointer(rebasing: bytes[(headerSize + listSize)...])
        guard hash(list) == listHash, hash(tree) == treeHash else { return nil }
        return (list, tree)
    }

    private static func append(_ value: some FixedWidthInteger, to bytes: inout [UInt8]) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    /// Names are at most 255 bytes and paths 1,024 (`PATH_MAX`), so the count fits.
    private static func append(_ string: String, to bytes: inout [UInt8]) {
        let utf8 = string.utf8
        append(UInt16(utf8.count), to: &bytes)
        bytes.append(contentsOf: utf8)
    }

    /// 64-bit FNV-1a: cheap, and catches damage that leaves the sizes intact.
    private static func hash(_ bytes: some Sequence<UInt8>) -> UInt64 {
        bytes.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }

    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        private var offset = 0

        init(bytes: UnsafeRawBufferPointer) {
            self.bytes = bytes
        }

        var isAtEnd: Bool { offset == bytes.count }

        mutating func integer<T: FixedWidthInteger>(_: T.Type) -> T? {
            guard bytes.count - offset >= MemoryLayout<T>.size else { return nil }
            defer { offset += MemoryLayout<T>.size }
            return T(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: T.self))
        }

        mutating func string() -> String? {
            guard let count = integer(UInt16.self).map(Int.init), bytes.count - offset >= count else { return nil }
            defer { offset += count }
            return String(decoding: UnsafeRawBufferPointer(rebasing: bytes[offset ..< offset + count]), as: UTF8.self)
        }
    }
}
