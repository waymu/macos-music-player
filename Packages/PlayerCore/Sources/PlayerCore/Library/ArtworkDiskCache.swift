import CoreGraphics
import CryptoKit
import Foundation

/// On-disk cache of artwork thumbnails, keyed by track path + ``FileStamp`` + size, so editing or replacing
/// a file naturally misses the old entry. Entries are sharded into 256 subfolders; ``trim(toBytes:)`` evicts
/// the least recently used ones.
struct ArtworkDiskCache: Sendable {
    let directory: URL

    static func key(path: String, stamp: FileStamp, size: Int) -> String {
        let milliseconds = Int64((stamp.modifiedAt.timeIntervalSince1970 * 1000).rounded())
        let digest = SHA256.hash(data: Data("\(path)|\(stamp.size)|\(milliseconds)|\(size)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func image(for key: String) -> CGImage? {
        let url = fileURL(for: key)
        guard let image = ImageDownsampler.decodedImage(contentsOf: url) else { return nil }
        // Mark as recently used for `trim`.
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path)
        return image
    }

    func store(_ image: CGImage, for key: String) {
        guard let data = ImageDownsampler.encode(image) else { return }
        let url = fileURL(for: key)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            Log.library.error("Can't cache artwork: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Deletes the least recently used entries until the cache is at most `maxBytes`.
    func trim(toBytes maxBytes: Int) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileAllocatedSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else { return }
        var entries: [(url: URL, size: Int, date: Date)] = []
        var total = 0
        while let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let size = values.fileAllocatedSize ?? 0
            entries.append((url, size, values.contentModificationDate ?? .distantPast))
            total += size
        }
        guard total > maxBytes else { return }
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
            if total <= maxBytes { break }
        }
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func fileURL(for key: String) -> URL {
        directory.appending(path: String(key.prefix(2)), directoryHint: .isDirectory).appending(path: key)
    }
}
