import Foundation
import Testing
@testable import PlayerCore

/// Damaged saved files never crash the app (§6: a missing, old or damaged saved file means starting over without a
/// message, or a full read). Random damage to the listing cache, the saved state and the waveform cache: bytes flipped,
/// the file cut short or run on, and for the listing cache also damage behind recomputed hashes, which its format check
/// can't catch. Deterministic via seeds; docs/v2-tests.md rows 17b and 20 (robustness).
@Suite("Saved files fuzz")
struct SavedFilesFuzzTests {
    // MARK: Damage

    private enum Damage: CaseIterable {
        case flips, cut, runOn, zeroed
    }

    private func damaged(_ data: Data, _ damage: Damage, using rng: inout SeededRandom) -> Data {
        var bytes = [UInt8](data)
        switch damage {
        case .flips:
            for _ in 0..<Int.random(in: 1...8, using: &rng) where !bytes.isEmpty {
                bytes[Int.random(in: 0..<bytes.count, using: &rng)] ^= UInt8.random(in: 1...255, using: &rng)
            }
        case .cut:
            bytes = Array(bytes.prefix(Int.random(in: 0..<max(bytes.count, 1), using: &rng)))
        case .runOn:
            bytes += (0..<Int.random(in: 1...64, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
        case .zeroed:
            guard !bytes.isEmpty else { break }
            let start = Int.random(in: 0..<bytes.count, using: &rng)
            for index in start..<min(bytes.count, start + Int.random(in: 1...32, using: &rng)) { bytes[index] = 0 }
        }
        return Data(bytes)
    }

    // MARK: The listing cache

    private func makeTree(in root: URL, using rng: inout SeededRandom) throws {
        let names = ["01 Greetings.mp3", "02 Station.m4a", "notes.txt", "さくら.mp3", "Cafe\u{301} Talk.wav", "x.flac", "10 Ten.mp3"]
        for folder in ["", "Lesson 1", "Lesson 1/Extra", "Lesson 2", "Deep/A/B", "Empty", "Unit 7/Lesson 3"] {
            let url = folder.isEmpty ? root : root.appending(path: folder, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for name in names where Bool.random(using: &rng) || folder.isEmpty {
                try Data(count: Int.random(in: 1...64, using: &rng)).write(to: url.appending(path: name))
            }
        }
        // Folders changed just before a read are read again anyway: backdate them, so the saved dates are trusted.
        let old = Date().addingTimeInterval(-3600)
        let folders = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey])?
            .compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true } ?? []
        for url in folders + [root] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path) }
    }

    private func paths(_ folder: ScannedFolder) -> [String] { folder.tracks.map { "\($0.id) \($0.size ?? -1)" } }

    /// 64-bit FNV-1a, as the format uses it.
    private func fnv(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }

    /// Damage inside the list or the items with both hashes recomputed: the format check passes, so the parser and the
    /// read that trusts the saved items see it.
    private func damagedBehindTheHashes(_ data: Data, using rng: inout SeededRandom) -> Data {
        var bytes = [UInt8](data)
        guard bytes.count > 28 else { return data }
        for _ in 0..<Int.random(in: 1...6, using: &rng) {
            bytes[Int.random(in: 28..<bytes.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng)
        }
        let listSize = Int(UInt32(bytes[8]) | UInt32(bytes[9]) << 8 | UInt32(bytes[10]) << 16 | UInt32(bytes[11]) << 24)
        guard 28 + listSize <= bytes.count else { return Data(bytes) }
        for (offset, hash) in [(12, fnv(bytes[28 ..< 28 + listSize])), (20, fnv(bytes[(28 + listSize)...]))] {
            withUnsafeBytes(of: hash.littleEndian) { for (index, byte) in $0.enumerated() { bytes[offset + index] = byte } }
        }
        return Data(bytes)
    }

    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    func aDamagedListingCacheNeverCrashesAndACaughtOneNeverChangesARead(seed: UInt64) throws {
        var rng = SeededRandom(seed: seed)
        let folder = try TemporaryFolder(), caches = try TemporaryFolder()
        defer { folder.remove(); caches.remove() }
        try makeTree(in: folder.url, using: &rng)
        let truth = paths(FolderListing.scan(folder.url))
        let saved = caches.url.appending(path: "saved")
        _ = FolderListing.scan(folder.url, cache: saved)
        let good = try Data(contentsOf: saved)
        let cache = caches.url.appending(path: "listing")

        for round in 0..<120 {
            let caught = round % 3 != 2
            let data = caught ? damaged(good, Damage.allCases.randomElement(using: &rng)!, using: &rng) : damagedBehindTheHashes(good, using: &rng)
            try data.write(to: cache)
            _ = FolderListing.cachedScan(of: folder.url, in: cache) // whatever it shows, it doesn't crash
            let read = FolderListing.scan(folder.url, cache: cache)
            if caught, data != good {
                #expect(paths(read) == truth, "round \(round): a damaged cache the format check catches means a full read")
            }
        }
        // A read after all that damage puts things right again.
        try good.write(to: cache)
        #expect(paths(FolderListing.scan(folder.url, cache: cache)) == truth)
    }

    // MARK: The saved state

    private func goodState() throws -> Data {
        var state = SavedState()
        state.folders = [SidebarFolder(path: "/Users/me/Course", bookmark: Data([1, 2, 3, 4]))]
        state.openFolders = ["/Users/me/Course/Lesson 1"]
        state.selectedFolder = "/Users/me/Course/Lesson 1"
        state.lastFile = "/Users/me/Course/Lesson 1/01 Greetings.mp3"
        state.lastPosition = 12.5
        state.rate = 0.9
        state.loops[state.lastFile!] = SavedLoops(fileName: "01 Greetings.mp3", size: 1000, loops: TrackLoops(
            isEnabled: true, sections: [LoopSection(start: 1, end: 3), LoopSection(start: 5, end: 9)], pauseBetweenSections: 2))
        return try JSONEncoder().encode(state)
    }

    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    @MainActor func aDamagedStateFileNeverCrashesItsLoad(seed: UInt64) throws {
        var rng = SeededRandom(seed: seed)
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let good = try goodState(), file = folder.url.appending(path: "State-2.1.json")
        // Text-level damage too: values of the wrong kind, out of range, or missing, as a hand edit or another version leaves them.
        let edits: [(String, String)] = [
            ("12.5", "\"x\""), ("12.5", "-1e308"), ("0.9", "1e400"), ("0.9", "-3"), ("true", "null"), ("1000", "-5"),
            ("\"start\":1", "\"start\":9"), ("\"end\":9", "\"end\":-9"), ("[1,2,3,4]", "\"AAAA\""), ("{", "["),
        ]
        for round in 0..<160 {
            var data = damaged(good, Damage.allCases.randomElement(using: &rng)!, using: &rng)
            if round % 4 == 0, let (from, to) = edits.randomElement(using: &rng) {
                data = Data(String(decoding: good, as: UTF8.self).replacingOccurrences(of: from, with: to).utf8)
            }
            try data.write(to: file)
            let store = StateStore(fileURL: file)
            // Whatever it made of the file, the loops it kept are ranges, and the numbers are numbers.
            for saved in store.state.loops.values {
                #expect(saved.loops.sections.allSatisfy { $0.start.isFinite && $0.end > $0.start })
            }
            #expect(store.state.lastPosition.isFinite || store.recoveredFromDamage)
        }
    }

    // MARK: The waveform cache

    @Test(arguments: [1, 2] as [UInt64])
    func aDamagedWaveformCacheNeverCrashesItsDecode(seed: UInt64) {
        var rng = SeededRandom(seed: seed)
        let stamp = FileStamp(size: 4_000_000, modifiedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let maximums = (0..<4_000).map { Float(($0 * 7_919) % 1_000) / 1_000 }
        let peaks = WaveformPeaks(sampleRate: 44_100, frameCount: 4_000 * 256 - 100, minimums: maximums.map { -$0 / 2 }, maximums: maximums)
        let good = WaveformCacheFile.encode(peaks, stamp: stamp)
        for _ in 0..<200 {
            let data = damaged(good, Damage.allCases.randomElement(using: &rng)!, using: &rng)
            if let decoded = try? WaveformCacheFile.decode(data, stamp: stamp, bucketSize: 256) {
                #expect(decoded.frameCount > 0 && decoded.sampleRate > 0, "what it accepts is a usable waveform")
            }
        }
    }
}
