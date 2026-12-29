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
    /// folders), with where each one starts. A new read's are its own; the saved ones are read in place in the file,
    /// which stays mapped, not copied.
    struct Items {
        private(set) var bytes: Data
        /// Where the items start in `bytes`.
        private let base: Int
        private var starts: [UInt32] = []

        var count: Int { starts.count }
        /// The items' size in bytes.
        var byteCount: Int { bytes.count - base }

        func name(_ index: Int) -> String {
            let start = base + Int(starts[index])
            return bytes.withUnsafeBytes { String(decoding: UnsafeRawBufferPointer(rebasing: $0[start + 2 ..< start + 2 + nameCount(at: start - base)]), as: UTF8.self) }
        }

        func isFolder(_ index: Int) -> Bool { read(UInt8.self, at: fields(index)) == 1 }
        /// The items from this one to the end of what it holds: 1 for a file or an empty folder.
        func size(_ index: Int) -> Int { Int(read(UInt32.self, at: fields(index) + 1)) }
        func date(_ index: Int) -> Int64 { read(Int64.self, at: fields(index) + 5) }

        /// Adds an item holding nothing yet; returns its place.
        mutating func append(_ name: String, isFolder: Bool, date: Int64) -> Int {
            starts.append(UInt32(bytes.count))
            let utf8 = name.utf8
            withUnsafeBytes(of: UInt16(utf8.count).littleEndian) { bytes.append(contentsOf: $0) }
            bytes.append(contentsOf: utf8)
            bytes.append(isFolder ? 1 : 0)
            withUnsafeBytes(of: UInt32(1).littleEndian) { bytes.append(contentsOf: $0) }
            withUnsafeBytes(of: date.littleEndian) { bytes.append(contentsOf: $0) }
            return starts.count - 1
        }

        mutating func setSize(_ size: Int, at index: Int) { write(UInt32(size), at: fields(index) + 1) }
        mutating func setDate(_ date: Int64, at index: Int) { write(date, at: fields(index) + 5) }

        /// A new read's, with room for `byteCount` bytes and `count` items (the last read's size: no regrowing).
        init(byteCount: Int = 0, count: Int = 0) {
            bytes = Data(capacity: byteCount)
            base = 0
            starts.reserveCapacity(count)
        }

        /// The items in `data` from `base` on, if they're whole and each holds a run of those after it, the first holding
        /// them all.
        init?(_ data: Data, from base: Int) {
            bytes = data
            self.base = base
            let end = data.count - base
            var offset = 0
            while offset < end {
                guard end - offset >= 15, end - offset >= 15 + nameCount(at: offset) else { return nil }
                starts.append(UInt32(offset))
                offset += 15 + nameCount(at: offset)
            }
            guard count > 0, isFolder(0), size(0) == count, starts.indices.allSatisfy({ size($0) >= 1 && $0 + size($0) <= count })
            else { return nil }
        }

        /// The byte count of the name of the item at `start` (from `base`).
        private func nameCount(at start: Int) -> Int { Int(read(UInt16.self, at: start)) }
        private func fields(_ index: Int) -> Int { Int(starts[index]) + 2 + nameCount(at: Int(starts[index])) }

        /// The value at `offset` from `base`.
        private func read<T: FixedWidthInteger>(_: T.Type, at offset: Int) -> T {
            bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: base + offset, as: T.self)) }
        }

        private mutating func write(_ value: some FixedWidthInteger, at offset: Int) {
            let at = base + offset
            withUnsafeBytes(of: value.littleEndian) { bytes.replaceSubrange(at ..< at + $0.count, with: $0) }
        }
    }

    static func encode(files: [File], items: Items) -> Data {
        let list = listBytes(files)
        var header = magic
        append(version, to: &header)
        append(UInt32(list.count), to: &header)
        append(hash(list), to: &header)
        append(hash(items.bytes), to: &header)
        var data = Data(capacity: header.count + list.count + items.byteCount)
        data.append(contentsOf: header)
        data.append(contentsOf: list)
        data.append(items.bytes)
        return data
    }

    /// Whether `data` is an intact file holding exactly these files and items: a read that found nothing changed isn't
    /// written again (nor encoded).
    static func holds(files: [File], items: Items, in data: Data) -> Bool {
        let list = listBytes(files)
        return data.withUnsafeBytes { bytes in
            guard let (saved, tree) = sections(of: bytes) else { return false }
            return items.bytes.withUnsafeBytes { UnsafeRawBufferPointer(rebasing: bytes[saved]).elementsEqual(list) && UnsafeRawBufferPointer(rebasing: bytes[tree]).elementsEqual($0) }
        }
    }

    /// The saved list, or nil if `data` isn't an intact file of this format version.
    static func files(in data: Data) -> [File]? {
        data.withUnsafeBytes { bytes in
            guard let (list, _) = sections(of: bytes) else { return nil }
            var reader = Reader(bytes: UnsafeRawBufferPointer(rebasing: bytes[list]))
            var files: [File] = []
            while !reader.isAtEnd {
                guard let path = reader.string(), let size = reader.integer(Int64.self) else { return nil }
                files.append(File(path: path, size: size))
            }
            return files
        }
    }

    /// The saved items, read in place in `data`, or nil if it isn't an intact file of this format version.
    static func items(in data: Data) -> Items? {
        data.withUnsafeBytes { sections(of: $0) }.flatMap { Items(data, from: $0.1.lowerBound) }
    }

    /// Where the list and the items are, if the header is this format's and both hashes match.
    private static func sections(of bytes: UnsafeRawBufferPointer) -> (Range<Int>, Range<Int>)? {
        guard bytes.count >= headerSize, bytes.prefix(4).elementsEqual(magic) else { return nil }
        var header = Reader(bytes: UnsafeRawBufferPointer(rebasing: bytes[4 ..< headerSize]))
        guard header.integer(UInt32.self) == version, let listSize = header.integer(UInt32.self).map(Int.init),
              let listHash = header.integer(UInt64.self), let treeHash = header.integer(UInt64.self),
              listSize <= bytes.count - headerSize
        else { return nil }
        let list = headerSize ..< headerSize + listSize, tree = headerSize + listSize ..< bytes.count
        guard hash(UnsafeRawBufferPointer(rebasing: bytes[list])) == listHash, hash(UnsafeRawBufferPointer(rebasing: bytes[tree])) == treeHash
        else { return nil }
        return (list, tree)
    }

    private static func listBytes(_ files: [File]) -> [UInt8] {
        var list: [UInt8] = []
        for file in files {
            append(file.path, to: &list)
            append(file.size, to: &list)
        }
        return list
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
