import Foundation
import Testing
@testable import PlayerCore

/// The on-disk waveform cache: format, invalidation, eviction and damage handling.
@Suite("WaveformCache")
struct WaveformCacheTests {
    private let stamp = FileStamp(size: 4_000_000, modifiedAt: Date(timeIntervalSince1970: 1_700_000_000.123))

    /// Peaks of a 5-minute 44.1 kHz track by default.
    private func samplePeaks(buckets: Int = 51_680, seed: Int = 1) -> WaveformPeaks {
        let maximums = (0..<buckets).map { Float(($0 * 7_919 + seed * 104_729) % 1_000) / 1_000 }
        return WaveformPeaks(sampleRate: 44_100, frameCount: buckets * 256 - 100, minimums: maximums.map { -$0 / 2 }, maximums: maximums)
    }

    private func entries(in cache: WaveformCache) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: cache.directory.path)) ?? []).sorted()
    }

    @Test func roundTripsAndIsCompact() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let track = folder.file("song.mp3")
        let peaks = samplePeaks()
        cache.store(peaks, for: track, stamp: stamp)
        let file = cache.entryURL(for: track)
        let size = try #require(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(size == 56 + 51_680 * 4, "about 200 KB for 5 minutes")
        #expect(cache.peaks(for: track, stamp: stamp, bucketSize: 256) == peaks)
        #expect(entries(in: cache) == [file.lastPathComponent], "no temporary files left behind")
    }

    @Test func aChangedFileMissesAndItsEntryIsDeleted() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let track = folder.file("song.flac")
        for changed in [
            FileStamp(size: stamp.size + 1, modifiedAt: stamp.modifiedAt),
            FileStamp(size: stamp.size, modifiedAt: stamp.modifiedAt.addingTimeInterval(1)),
        ] {
            cache.store(samplePeaks(), for: track, stamp: stamp)
            #expect(cache.peaks(for: track, stamp: changed, bucketSize: 256) == nil)
            #expect(entries(in: cache).isEmpty)
        }
        // Sub-millisecond differences (database rounding) still hit.
        cache.store(samplePeaks(), for: track, stamp: stamp)
        let rounded = FileStamp(size: stamp.size, modifiedAt: stamp.modifiedAt.addingTimeInterval(0.000_2))
        #expect(cache.peaks(for: track, stamp: rounded, bucketSize: 256) != nil)
    }

    @Test func entriesAreKeyedByPath() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        cache.store(samplePeaks(seed: 1), for: folder.file("a.mp3"), stamp: stamp)
        cache.store(samplePeaks(seed: 2), for: folder.file("b.mp3"), stamp: stamp)
        #expect(cache.peaks(for: folder.file("a.mp3"), stamp: stamp, bucketSize: 256) == samplePeaks(seed: 1))
        #expect(cache.peaks(for: folder.file("b.mp3"), stamp: stamp, bucketSize: 256) == samplePeaks(seed: 2))
        #expect(cache.peaks(for: folder.file("c.mp3"), stamp: stamp, bucketSize: 256) == nil)
        // The same path written differently (decomposed Unicode, `..`) is the same entry.
        #expect(cache.entryURL(for: folder.file("Cafe\u{301}.mp3")) == cache.entryURL(for: folder.file("Caf\u{E9}.mp3")))
        #expect(cache.entryURL(for: folder.url.appending(path: "x/../a.mp3")) == cache.entryURL(for: folder.file("a.mp3")))
    }

    @Test func anotherBucketSizeMissesWithoutDeleting() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let track = folder.file("song.m4a")
        cache.store(samplePeaks(), for: track, stamp: stamp)
        #expect(cache.peaks(for: track, stamp: stamp, bucketSize: 512) == nil)
        #expect(entries(in: cache).count == 1)
    }

    private func setUseDate(_ date: Date, of track: URL, in cache: WaveformCache) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: cache.entryURL(for: track).path)
    }

    private func useDate(of track: URL, in cache: WaveformCache) throws -> Date {
        try #require(try cache.entryURL(for: track).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
    }

    @Test func leastRecentlyUsedEntriesAreEvicted() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let entrySize = 56 + 1_000 * 4
        let cache = WaveformCache(directory: folder.cacheDirectory, sizeLimit: entrySize * 5 / 2)
        let (a, b, c) = (folder.file("a.mp3"), folder.file("b.mp3"), folder.file("c.mp3"))
        cache.store(samplePeaks(buckets: 1_000), for: a, stamp: stamp)
        cache.store(samplePeaks(buckets: 1_000), for: b, stamp: stamp)
        // Last used three and two days ago; then a hit makes a the more recent.
        try setUseDate(.now.addingTimeInterval(-3 * 86_400), of: a, in: cache)
        try setUseDate(.now.addingTimeInterval(-2 * 86_400), of: b, in: cache)
        #expect(cache.peaks(for: a, stamp: stamp, bucketSize: 256) != nil)
        cache.store(samplePeaks(buckets: 1_000), for: c, stamp: stamp)
        #expect(cache.peaks(for: b, stamp: stamp, bucketSize: 256) == nil, "b was the least recently used")
        #expect(cache.peaks(for: a, stamp: stamp, bucketSize: 256) != nil)
        #expect(cache.peaks(for: c, stamp: stamp, bucketSize: 256) != nil)
        #expect(entries(in: cache).count == 2)
    }

    @Test func aHitMarksItsEntryUsedAtMostOncePerDay() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let track = folder.file("song.mp3")
        cache.store(samplePeaks(buckets: 1_000), for: track, stamp: stamp)
        // Used two hours ago: a hit leaves the date alone (no metadata write on every song change).
        let recently = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - 7_200).rounded())
        try setUseDate(recently, of: track, in: cache)
        #expect(cache.peaks(for: track, stamp: stamp, bucketSize: 256) != nil)
        #expect(try useDate(of: track, in: cache) == recently)
        // Used two days ago: the hit marks it used now.
        try setUseDate(.now.addingTimeInterval(-2 * 86_400), of: track, in: cache)
        #expect(cache.peaks(for: track, stamp: stamp, bucketSize: 256) != nil)
        #expect(abs(try useDate(of: track, in: cache).timeIntervalSinceNow) < 60)
        // A date in the future (a clock that was wrong) is corrected the same way.
        try setUseDate(.now.addingTimeInterval(5 * 86_400), of: track, in: cache)
        cache.markUsed(cache.entryURL(for: track))
        #expect(abs(try useDate(of: track, in: cache).timeIntervalSinceNow) < 60)
    }

    @Test func entriesLargerThanTheLimitAreNotStored() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory, sizeLimit: 1_000)
        cache.store(samplePeaks(buckets: 1_000), for: folder.file("a.mp3"), stamp: stamp)
        #expect(entries(in: cache).isEmpty)
    }

    @Test func otherFilesInTheDirectoryAreLeftAlone() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory, sizeLimit: 10)
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        try Data(count: 50_000).write(to: cache.directory.appending(path: "notes.txt"))
        cache.trim()
        #expect(entries(in: cache) == ["notes.txt"])
    }

    @Test(arguments: DamageKind.allCases)
    func damagedEntriesMissAndAreDeleted(damage: DamageKind) throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let track = folder.file("song.mp3")
        cache.store(samplePeaks(buckets: 2_000), for: track, stamp: stamp)
        let file = cache.entryURL(for: track)
        try damage.apply(to: file)
        #expect(cache.peaks(for: track, stamp: stamp, bucketSize: 256) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    enum DamageKind: CaseIterable, CustomTestStringConvertible {
        case empty, truncatedHeader, truncatedPayload, extraBytes, wrongMagic, futureVersion, flippedPayloadByte,
             inconsistentCounts, alteredHeader, garbage

        var testDescription: String { "\(self)" }

        func apply(to url: URL) throws {
            var data = try Data(contentsOf: url)
            switch self {
            case .empty: data = Data()
            case .truncatedHeader: data = data.prefix(20)
            case .truncatedPayload: data = data.prefix(data.count - 3)
            case .extraBytes: data.append(contentsOf: [1, 2, 3, 4])
            case .wrongMagic: data[0] = UInt8(ascii: "X")
            case .futureVersion: data[4] = 2
            case .flippedPayloadByte: data[data.count / 2] ^= 0x40
            case .inconsistentCounts: data[17] ^= 0x10 // frame count ± 4096: no longer matches the bucket count
            case .alteredHeader: data[16] ^= 0x01 // frame count ± 1: consistent, but not what was written
            case .garbage: data = Data((0..<data.count).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            }
            try data.write(to: url)
        }
    }

    // MARK: With the analyzer

    @Test func analyzerServesRepeatsFromTheCache() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let analyzer = WaveformAnalyzer.testing(cache: cache)
        let url = try await WaveformTestAudio.write(to: folder.file("tone.caf"), frames: 30_000,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        let decoded = try await analyzer.waveform(for: url)
        let stamp = try #require(FileStamp(contentsOf: url))
        #expect(cache.peaks(for: url, stamp: stamp, bucketSize: 256) == decoded, "stored after decoding")

        // Plant a different waveform under the same stamp: a cache hit returns it instead of decoding.
        let planted = samplePeaks(buckets: decoded.levels[0].count)
        cache.store(planted, for: url, stamp: stamp)
        #expect(try await analyzer.waveform(for: url) == planted)
        let updates = try await collect(analyzer.updates(for: url))
        #expect(updates.count == 1 && updates[0].isComplete && updates[0].peaks == planted, "a hit has no partial updates")
    }

    @Test func analyzerRedecodesAChangedFile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let buffers = Recorder<Int>()
        var analyzer = WaveformAnalyzer.testing(cache: cache)
        analyzer.afterEachBuffer = { buffers.record($0) }
        let url = folder.file("tone.caf")
        _ = try await WaveformTestAudio.write(to: url, frames: 30_000, sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        // The same URL object throughout, with its resource values cached (as a library track's URL would be):
        // the stamps must still come from disk.
        let cached = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        let first = try await analyzer.waveform(for: url)
        let decodedFirst = buffers.values.count
        _ = try await WaveformTestAudio.write(to: url, frames: 40_000, sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.25))
        let fresh = try #require(FileStamp(contentsOf: url))
        #expect(fresh.size != Int64(try #require(cached.fileSize)), "rewritten with another size")
        #expect(cache.peaks(for: url, stamp: fresh, bucketSize: 256) == nil, "a lookup with the fresh stamp misses")

        let second = try await analyzer.waveform(for: url)
        #expect(first.frameCount == 30_000 && second.frameCount == 40_000)
        #expect(abs(second.levels[0][0].max - 0.25) < 0.001)
        #expect(buffers.values.count > decodedFirst, "decoded again")
        #expect(try await analyzer.waveform(for: url) == second, "and cached again")
    }

    @Test func concurrentRequestsForATrackDecodeOnce() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let buffers = Recorder<Int>()
        var analyzer = WaveformAnalyzer.testing(cache: WaveformCache(directory: folder.cacheDirectory))
        analyzer.afterEachBuffer = { buffers.record($0) }
        let url = try await WaveformTestAudio.write(to: folder.file("tone.caf"), frames: 100_000,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        let results = try await withThrowingTaskGroup(of: WaveformPeaks.self) { group in
            for _ in 0..<4 {
                group.addTask { [analyzer] in try await analyzer.waveform(for: url) }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results.count == 4 && results.allSatisfy { $0 == results[0] })
        #expect(buffers.values.last == 100_000)
        #expect(buffers.values.filter { $0 == 100_000 }.count == 1, "decoded once; the others hit the cache")
    }
}
