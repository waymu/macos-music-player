import Foundation
import Testing
@testable import PlayerCore

/// What a user's disk can hold, read and played without a crash (decision 49 §4): odd names, deep folders, empty and
/// non-audio files with audio names, a folder of 100,000 entries, and a save to a place that can't be written.
/// docs/v2-tests.md rows 1, 4 and 20 (robustness).
@Suite("Hostile inputs")
struct HostileInputsTests {
    private func write(_ name: String, in folder: URL, bytes: Int = 8) throws -> URL {
        let url = folder.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }

    @Test func oddNamesDeepFoldersAndEmptyFilesAreListedAsTheyAre() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let long = String(repeating: "あ", count: 80) + ".mp3" // 80 three-byte characters: 244 bytes, near the 255 limit
        let deep = (1...40).map { "d\($0)" }.joined(separator: "/")
        let names = ["🎵 Song 🎶.mp3", long, "Cafe\u{301}.mp3", "Café.m4a", "a:b.mp3", "line\nbreak.mp3", "  spaced  .wav",
                     "\(deep)/bottom.mp3", "empty.mp3", ".hidden.mp3", "no-extension", "UPPER.MP3"]
        for name in names { _ = try write(name, in: folder.url, bytes: name == "empty.mp3" ? 0 : 8) }
        let read = FolderListing.scan(folder.url)
        let found = Set(read.tracks.map { ($0.id as NSString).lastPathComponent })
        for name in ["🎵 Song 🎶.mp3", long, "a:b.mp3", "line\nbreak.mp3", "  spaced  .wav", "bottom.mp3", "empty.mp3", "UPPER.MP3"] {
            #expect(found.contains(name.precomposedStringWithCanonicalMapping), "\(name.debugDescription) is listed")
        }
        #expect(!found.contains(".hidden.mp3") && !found.contains("no-extension"), "hidden and non-audio files are left out")
        #expect(found.contains("Café.mp3") && found.contains("Café.m4a"), "NFD and NFC names both listed, by their NFC ids")
        #expect(read.tracks.first { $0.id.hasSuffix("empty.mp3") }?.size == 0)
        // The saved read of those names comes back the same.
        let caches = try TemporaryFolder()
        defer { caches.remove() }
        let cache = caches.url.appending(path: "listing")
        let first = FolderListing.scan(folder.url, cache: cache)
        #expect(FolderListing.cachedScan(of: folder.url, in: cache)?.tracks.map(\.id) == first.tracks.map(\.id))
    }

    @Test func emptyAndNonAudioFilesWithAudioNamesDontOpen() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let empty = try write("empty.mp3", in: folder.url, bytes: 0)
        let text = folder.url.appending(path: "text.mp3")
        try Data("not audio at all".utf8).write(to: text)
        let noise = folder.url.appending(path: "noise.m4a")
        try Data((0..<4_096).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: noise)
        for url in [empty, text, noise] {
            #expect(throws: AudioEngineError.self, "\(url.lastPathComponent) is reported, not opened") { _ = try AudioEngineError.openFile(url) }
        }
    }

    /// One folder of 100,000 entries (most not audio): listed in order without a crash. Opt-in: making the files takes a while.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMP_PERF"] == "1"))
    func aFolderOf100000Entries() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        for index in 0..<100_000 {
            let name = index.isMultiple(of: 10) ? "\(index) track.mp3" : "\(index) note.txt"
            FileManager.default.createFile(atPath: folder.url.appending(path: name).path, contents: nil)
        }
        let started = ContinuousClock.now
        let read = FolderListing.scan(folder.url)
        print("HOSTILE 100,000 entries: \(read.trackCount) tracks in \(ContinuousClock.now - started)")
        #expect(read.trackCount == 10_000)
        #expect(read.tracks.first?.id.hasSuffix("/0 track.mp3") == true && read.tracks.last?.id.hasSuffix("/99990 track.mp3") == true)
    }

    @MainActor @Test func aSaveThatCantBeWrittenLeavesTheStateAndTheNextSaveWorks() throws {
        let folder = try TemporaryFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.path)
            folder.remove()
        }
        let file = folder.url.appending(path: "State-2.1.json")
        let store = StateStore(fileURL: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.url.path) // like a full or locked disk
        store.update { $0.rate = 0.8 }
        store.flush()
        #expect(store.state.rate == 0.8, "the state is kept in memory")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.path)
        store.update { $0.volume = 0.5 }
        store.flush()
        let saved = try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: file))
        #expect(saved.rate == 0.8 && saved.volume == 0.5, "the next save writes everything")
    }
}
