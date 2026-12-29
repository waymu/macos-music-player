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
/// | 28 + *n* | rest | the items, depth-first in list order: per folder or audio file, its name (string), 1 for a folder or 0 (UInt8), its size: the number of items from it to the end of what it holds (UInt32), and a folder's modification date in nanoseconds since 1970 (Int64; ``unknownDate``: read it again) |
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

    /// The items, kept as they're stored (one buffer, not a string per folder: a read goes through tens of thousands of
    /// folders), with where each one starts.
    struct Items {
        private(set) var bytes: [UInt8] = []
        private var starts: [Int] = []

        var count: Int { starts.count }

        func name(_ index: Int) -> String {
            let start = starts[index]
            return bytes.withUnsafeBytes { String(decoding: UnsafeRawBufferPointer(rebasing: $0[start + 2 ..< start + 2 + nameCount(at: start)]), as: UTF8.self) }
        }

        func isFolder(_ index: Int) -> Bool { bytes[fields(index)] == 1 }
        /// The items from this one to the end of what it holds: 1 for a file or an empty folder.
        func size(_ index: Int) -> Int { Int(read(UInt32.self, at: fields(index) + 1)) }
        func date(_ index: Int) -> Int64 { read(Int64.self, at: fields(index) + 5) }

        /// Adds an item holding nothing yet; returns its place.
        mutating func append(_ name: String, isFolder: Bool, date: Int64) -> Int {
            starts.append(bytes.count)
            FolderListingCacheFile.append(name, to: &bytes)
            bytes.append(isFolder ? 1 : 0)
            FolderListingCacheFile.append(UInt32(1), to: &bytes)
            FolderListingCacheFile.append(date, to: &bytes)
            return starts.count - 1
        }

        mutating func setSize(_ size: Int, at index: Int) { write(UInt32(size), at: fields(index) + 1) }
        mutating func setDate(_ date: Int64, at index: Int) { write(date, at: fields(index) + 5) }

        /// The items in `bytes`, if they're whole and each holds a run of those after it, the first holding them all.
        init?(_ bytes: [UInt8]) {
            self.bytes = bytes
            var offset = 0
            while offset < bytes.count {
                guard bytes.count - offset >= 2, bytes.count - offset >= 2 + nameCount(at: offset) + 13 else { return nil }
                starts.append(offset)
                offset += 2 + nameCount(at: offset) + 13
            }
            guard count > 0, isFolder(0), size(0) == count, starts.indices.allSatisfy({ size($0) >= 1 && $0 + size($0) <= count })
            else { return nil }
        }

        init() {}

        private func nameCount(at start: Int) -> Int { Int(UInt16(bytes[start]) | UInt16(bytes[start + 1]) << 8) }
        private func fields(_ index: Int) -> Int { starts[index] + 2 + nameCount(at: starts[index]) }

        private func read<T: FixedWidthInteger>(_: T.Type, at offset: Int) -> T {
            bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
        }

        private mutating func write(_ value: some FixedWidthInteger, at offset: Int) {
            withUnsafeBytes(of: value.littleEndian) { bytes.replaceSubrange(offset ..< offset + $0.count, with: $0) }
        }
    }

    static func encode(files: [File], items: Items) -> Data {
        var list: [UInt8] = []
        for file in files {
            append(file.path, to: &list)
            append(file.size, to: &list)
        }
        var data = Data(magic)
        var header: [UInt8] = []
        append(version, to: &header)
        append(UInt32(list.count), to: &header)
        append(hash(list), to: &header)
        append(hash(items.bytes), to: &header)
        data.append(contentsOf: header)
        data.append(contentsOf: list)
        data.append(contentsOf: items.bytes)
        return data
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
    static func items(in data: Data) -> Items? {
        data.withUnsafeBytes { bytes in sections(of: bytes).flatMap { Items(Array($0.1)) } }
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
