import CryptoKit
import Foundation

/// One piece of a rebuilt file: new bytes, or a byte range copied verbatim from the original.
enum FileSegment: Sendable, Equatable {
    case bytes(Data)
    case copy(Range<Int64>)

    var length: Int64 {
        switch self {
        case let .bytes(data): Int64(data.count)
        case let .copy(range): Int64(range.count)
        }
    }
}

/// Read-only random access to the original file. The original is never opened for writing.
final class SourceFile {
    let url: URL
    let size: Int64
    private let handle: FileHandle

    init(url: URL) throws {
        self.url = url
        handle = try FileHandle(forReadingFrom: url)
        size = Int64(try handle.seekToEnd())
    }

    deinit {
        try? handle.close()
    }

    /// Exactly the bytes in `range`; throws ``TagFormatError/corrupt(_:)`` if the file is shorter.
    func read(_ range: Range<Int64>) throws -> Data {
        guard range.lowerBound >= 0, range.upperBound <= size else {
            throw TagFormatError.corrupt("The file is shorter than its tags say.")
        }
        guard !range.isEmpty else { return Data() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        let data = try handle.read(upToCount: Int(range.count)) ?? Data()
        guard data.count == range.count else { throw TagFormatError.corrupt("The file couldn’t be read completely.") }
        return data
    }

    /// Up to `count` bytes at `offset` (fewer near the end of the file).
    func readPrefix(at offset: Int64, count: Int) throws -> Data {
        let end = min(size, offset + Int64(count))
        return offset < end ? try read(offset..<end) : Data()
    }
}

/// Writes a list of ``FileSegment``s to a new file and verifies the verbatim copies afterwards.
enum FileAssembler {
    private static let chunkSize = 1 << 20

    /// Creates `destination` from `segments`, flushes it to disk and returns the SHA-256 of all copied bytes.
    static func write(_ segments: [FileSegment], from source: SourceFile, to destination: URL) throws -> SHA256.Digest {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var hasher = SHA256()
        for segment in segments {
            switch segment {
            case let .bytes(data):
                try output.write(contentsOf: data)
            case let .copy(range):
                var position = range.lowerBound
                while position < range.upperBound {
                    let end = min(range.upperBound, position + Int64(chunkSize))
                    let chunk = try source.read(position..<end)
                    hasher.update(data: chunk)
                    try output.write(contentsOf: chunk)
                    position = end
                }
            }
        }
        try output.synchronize()
        return hasher.finalize()
    }

    /// Re-reads `file` and checks its size and that every copied range hashes to `expected`.
    static func verifyCopies(of segments: [FileSegment], in file: URL, expected: SHA256.Digest) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let total = segments.reduce(Int64(0)) { $0 + $1.length }
        guard Int64(try handle.seekToEnd()) == total else {
            throw TagFormatError.corrupt("The rewritten file has an unexpected size.")
        }
        var hasher = SHA256()
        var offset: Int64 = 0
        for segment in segments {
            if case .copy = segment {
                try handle.seek(toOffset: UInt64(offset))
                var remaining = segment.length
                while remaining > 0 {
                    let count = Int(min(remaining, Int64(chunkSize)))
                    guard let chunk = try handle.read(upToCount: count), chunk.count == count else {
                        throw TagFormatError.corrupt("The rewritten file couldn’t be read back.")
                    }
                    hasher.update(data: chunk)
                    remaining -= Int64(count)
                }
            }
            offset += segment.length
        }
        guard hasher.finalize() == expected else {
            throw TagWriterError.failed("The audio data changed while saving, so the file was left untouched.")
        }
    }
}

/// Identity and version of a file on disk, used to detect concurrent modification.
struct FileSnapshot: Sendable, Equatable {
    var size: Int64
    var modificationSeconds: Int
    var modificationNanoseconds: Int
    var inode: UInt64
    var device: Int32
    /// Permission bits (not part of the version check).
    var permissions: UInt16

    init(_ url: URL) throws {
        var info = stat()
        let result = url.withUnsafeFileSystemRepresentation { path in path.map { stat($0, &info) } ?? -1 }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard (info.st_mode & S_IFMT) == S_IFREG else { throw TagWriterError.failed("This item isn’t a regular file.") }
        size = Int64(info.st_size)
        modificationSeconds = Int(info.st_mtimespec.tv_sec)
        modificationNanoseconds = Int(info.st_mtimespec.tv_nsec)
        inode = UInt64(info.st_ino)
        device = Int32(info.st_dev)
        permissions = UInt16(info.st_mode & 0o7777)
    }

    /// Same file (inode/device) with the same size and modification time.
    func isSameVersion(as other: FileSnapshot) -> Bool {
        size == other.size && modificationSeconds == other.modificationSeconds
            && modificationNanoseconds == other.modificationNanoseconds && inode == other.inode && device == other.device
    }
}
