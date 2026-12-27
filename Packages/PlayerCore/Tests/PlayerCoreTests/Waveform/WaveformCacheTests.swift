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

    private func setUseDate(_ date: Date, of track: URL, in cache: WaveformCache) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: cache.entryURL(for: track).path)
    }

    private func useDate(of track: URL, in cache: WaveformCache) throws -> Date {
        try #require(try cache.entryURL(for: track).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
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

}
