import CryptoKit
import Foundation

/// An on-disk cache of analyzed waveforms, one small file per track (about 200 KB for 5 minutes; see
/// `WaveformCacheFile` for the format), so reopening a track's loop editor skips decoding.
///
/// Entries are keyed by the track's path and checked against its ``FileStamp`` (size + modification date): an
/// edited or replaced file misses, and its stale entry is deleted. Damaged entries are deleted too. Writes are
/// atomic. After each write the least recently used entries are evicted down to ``sizeLimit``; an entry's
/// modification date is its last use, to within a day (``useDateResolution``).
///
/// Pass it to ``WaveformAnalyzer/init(cache:)``, which does all of the cache's file I/O on its own queue.
public struct WaveformCache: Sendable {
    /// Default ``sizeLimit``: 100 MB, about 500 five-minute tracks.
    public static let defaultSizeLimit = 100 << 20
    /// A hit marks its entry as used (sets its modification date) only if that's older than this: eviction only
    /// needs a rough order, and a hit then costs a `stat`, not a metadata write on every song change.
    static let useDateResolution: TimeInterval = 24 * 60 * 60
    static let fileExtension = "waveform"

    /// Where entries live (the app passes `Caches/<bundle id>/Waveforms`); created on the first write.
    public let directory: URL
    /// Total bytes of entries kept after a write.
    public let sizeLimit: Int

    public init(directory: URL, sizeLimit: Int = defaultSizeLimit) {
        self.directory = directory
        self.sizeLimit = max(0, sizeLimit)
    }

    // MARK: Blocking file I/O: call only on a dispatch queue (WaveformAnalyzer's), never on the cooperative pool.

    /// The cached peaks of the track at `url`, if its entry matches `stamp` and was made with `bucketSize` as the
    /// base (its level 0 may be coarser for a long track). Marks the entry as recently used (``markUsed(_:now:)``).
    /// Stale or damaged entries are deleted.
    func peaks(for url: URL, stamp: FileStamp, bucketSize: Int) -> WaveformPeaks? {
        let file = entryURL(for: url)
        // blocking-ok: analyzer queue; a ~200 KB read. A missing entry (the common miss) fails fast.
        guard let data = try? Data(contentsOf: file) else { return nil }
        do throws(WaveformCacheFile.Invalid) {
            let peaks = try WaveformCacheFile.decode(data, stamp: stamp, bucketSize: bucketSize)
            markUsed(file)
            return peaks
        } catch .otherBucketSize {
            return nil // overwritten by the next store
        } catch {
            if error == .corrupt {
                Log.waveform.error("Deleting a damaged cached waveform of \(url.lastPathComponent, privacy: .public)")
            }
            try? FileManager.default.removeItem(at: file) // blocking-ok: as above
            return nil
        }
    }

    /// Sets the modification date of the entry `file` to `now` unless it's within ``useDateResolution`` of it.
    func markUsed(_ file: URL, now: Date = .now) {
        // blocking-ok: analyzer queue; one stat (`file` is a new URL, so nothing cached).
        let used = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard used.map({ abs(now.timeIntervalSince($0)) >= Self.useDateResolution }) ?? true else { return }
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path) // blocking-ok: as above
    }

    /// Saves `peaks` for the track at `url` as it was when `stamp` was read, then evicts old entries.
    /// Entries larger than ``sizeLimit`` aren't kept.
    func store(_ peaks: WaveformPeaks, for url: URL, stamp: FileStamp) {
        let data = WaveformCacheFile.encode(peaks, stamp: stamp)
        guard data.count <= sizeLimit else { return }
        do {
            // blocking-ok: analyzer queue; one small atomic write.
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: entryURL(for: url), options: .atomic)
        } catch {
            Log.waveform.error("Can't cache the waveform of \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return
        }
        trim()
    }

    /// Deletes the least recently used entries until the cache is at most ``sizeLimit``.
    func trim() {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        // blocking-ok: analyzer queue; lists one flat directory.
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        else { return }
        var entries: [(url: URL, size: Int, date: Date)] = []
        var total = 0
        for url in urls where url.pathExtension == Self.fileExtension {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            let size = values.fileSize ?? 0
            entries.append((url, size, values.contentModificationDate ?? .distantPast))
            total += size
        }
        guard total > sizeLimit else { return }
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            try? FileManager.default.removeItem(at: entry.url) // blocking-ok: as above
            total -= entry.size
            if total <= sizeLimit { break }
        }
    }

    /// `<SHA-256 of the library path>.waveform`: one entry per track, replaced when the track changes.
    func entryURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.libraryPath.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: name).appendingPathExtension(Self.fileExtension)
    }
}
