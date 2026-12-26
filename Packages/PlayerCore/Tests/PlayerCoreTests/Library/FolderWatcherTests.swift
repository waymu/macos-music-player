import Foundation
import Testing
@testable import PlayerCore

@Suite("FolderWatcher")
struct FolderWatcherTests {
    @Test func emitsAddedFileUnderTheGivenPath() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // The temporary folder lives behind a symlink (/var → /private/var); events must use the given path.
        let watcher = FolderWatcher(urls: [folder.url], debounce: .milliseconds(200))
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(300)) // let FSEvents start

        let file = try folder.write("x", to: "Album/new.mp3")
        let batch = await firstElement(of: watcher.changes) { $0.contains { $0.lastPathComponent == "new.mp3" } }
        let changed = try #require(batch)
        #expect(changed.contains { $0.libraryPath == file.libraryPath })
    }

    @Test func ignoresHiddenAndNonAudioFilesAndDebounces() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let watcher = FolderWatcher(urls: [folder.url], debounce: .milliseconds(500))
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(300))

        try folder.write("x", to: ".DS_Store")
        try folder.write("x", to: ".hidden/inside.mp3")
        try folder.write("x", to: "notes.txt")
        // Back to back, so all three land inside one debounce window however busy the machine is.
        for index in 1...3 {
            try folder.write("x", to: "track\(index).flac")
        }
        // The first batch with a track (an earlier one can hold just the root folder's own creation event, when
        // the machine is slow enough that it flushes before these writes).
        let batch = try #require(await firstElement(of: watcher.changes) { $0.contains { $0.pathExtension == "flac" } })
        let names = Set(batch.map(\.lastPathComponent))
        #expect(names.isSuperset(of: ["track1.flac", "track2.flac", "track3.flac"]))
        #expect(names.isDisjoint(with: [".DS_Store", "inside.mp3", ".hidden", "notes.txt"]))
    }

    @Test func stopFinishesTheStream() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let watcher = FolderWatcher(urls: [folder.url])
        let consumer = Task {
            for await _ in watcher.changes {}
            return true
        }
        watcher.stop()
        watcher.stop() // idempotent
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask { await consumer.value }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        #expect(finished)
    }

    @Test func deinitStopsWatching() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        var watcher: FolderWatcher? = FolderWatcher(urls: [folder.url])
        let stream = try #require(watcher?.changes)
        watcher = nil
        #expect(watcher == nil)
        var iterator = stream.makeAsyncIterator()
        #expect(await iterator.next() == nil)
    }
}
