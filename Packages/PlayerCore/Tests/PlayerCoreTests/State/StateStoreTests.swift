import Foundation
import Testing
@testable import PlayerCore

@MainActor
@Suite("StateStore")
struct StateStoreTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "smp-state-\(UUID().uuidString)").appending(path: "State.json")
    }

    private let loops = TrackLoops(sections: [LoopSection(start: 10, end: 14, repeatCount: 3, pauseBetweenRepeats: 1)], pauseBetweenSections: 2)

    @Test func savesAfterADelayAndFlushesAtOnce() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = StateStore(fileURL: url)
        store.update { $0.rate = 0.8 }
        #expect(!FileManager.default.fileExists(atPath: url.path), "debounced")
        // Other main-actor tests run meanwhile, so wait for the write rather than a fixed time.
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: url.path) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(StateStore(fileURL: url).state.rate == 0.8)
        store.update {
            $0.lastFile = "/m/1.mp3"
            $0.lastPosition = 42
        }
        store.flush()
        let again = StateStore(fileURL: url).state
        #expect(again.lastFile == "/m/1.mp3" && again.lastPosition == 42)
    }

    /// Writes happen off the main actor, in order: the last state taken is the one on disk, and a flush (quit) waits for
    /// the writes in flight.
    @Test func writesKeepTheirOrderAndFlushWaitsForThem() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = StateStore(fileURL: url)
        for rate: Float in [0.6, 0.7, 0.8, 0.9] {
            store.update { $0.rate = rate }
            store.flush()
            #expect(StateStore(fileURL: url).state.rate == rate, "on disk when flush returns")
        }
        store.update { $0.rate = 1.1 }
        try await Task.sleep(for: StateStore.saveDelay + .milliseconds(200)) // the delayed save is queued, maybe writing
        store.update { $0.rate = 1.25 }
        store.flush()
        #expect(StateStore(fileURL: url).state.rate == 1.25, "the later state wins")
    }

    @Test func loopsRoundTripPerFile() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let track = Track(url: URL(fileURLWithPath: "/course/01 Greetings.mp3"), size: 1234)
        let store = StateStore(fileURL: url)
        store.setLoops(loops, for: track)
        store.flush()
        let reopened = StateStore(fileURL: url)
        #expect(reopened.loops(for: track) == loops)
        #expect(reopened.state.loops[track.id] == SavedLoops(fileName: "01 Greetings.mp3", size: 1234, loops: loops))
        reopened.setLoops(nil, for: track)
        #expect(reopened.loops(for: track) == nil)
    }

    @Test func loopsFollowAMovedFolderByNameAndSize() {
        let store = StateStore(fileURL: nil)
        let old = Track(url: URL(fileURLWithPath: "/gone-\(UUID().uuidString)/02 Station.mp3"), size: 99)
        store.setLoops(loops, for: old)
        let moved = Track(url: URL(fileURLWithPath: "/course/02 Station.mp3"), size: 99)
        let otherSize = Track(url: URL(fileURLWithPath: "/course2/02 Station.mp3"), size: 100)
        #expect(store.loops(for: otherSize) == nil, "a different size isn't the same file")
        #expect(store.loops(for: moved) == loops)
        #expect(store.state.loops[moved.id] != nil && store.state.loops[old.id] == nil, "moved to the new path")
    }

    /// A folder moved twice in one session: the second time, the loops are still found by name and size.
    @Test func loopsFollowASecondMoveInOneSession() {
        let store = StateStore(fileURL: nil)
        store.setLoops(loops, for: Track(url: URL(fileURLWithPath: "/gone-a/Lesson/x.mp3"), size: 10))
        #expect(store.loops(for: Track(url: URL(fileURLWithPath: "/gone-a/Lesson/other.mp3"), size: 3)) == nil) // builds the name index
        store.update { $0.moveFolder(from: "/gone-a", to: "/gone-b") } // the sidebar folder followed a move
        #expect(store.loops(for: Track(url: URL(fileURLWithPath: "/gone-c/Lesson/x.mp3"), size: 10)) == loops, "found by name and size")
        #expect(store.state.loops.keys.sorted() == ["/gone-c/Lesson/x.mp3"])
    }

    @Test func loopsAtAPathThatStillExistsStayThere() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smp-exists-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a.mp3")
        try Data(count: 10).write(to: file)
        let store = StateStore(fileURL: nil)
        store.setLoops(loops, for: Track(url: file, size: 10))
        #expect(store.loops(for: Track(url: URL(fileURLWithPath: "/copy/a.mp3"), size: 10)) == nil, "a copy doesn't take the original's loops")
    }

    @Test func anUnreadableFileIsSetAsideAndTheAppStartsFresh() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let store = StateStore(fileURL: url)
        #expect(store.state == SavedState())
        #expect(store.recoveredFromDamage, "the app says so once")
        #expect(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appending(path: "State-unreadable.json").path))
        store.update { $0.rate = 0.9 }
        store.flush()
        #expect(!StateStore(fileURL: url).recoveredFromDamage, "the next launch reads the new file")
    }

    /// A sidebar folder moved or renamed in Finder (its bookmark finds it): the sidebar, what's open, the selection, the
    /// queue, the last file and the loops inside it follow; other folders, even with the same start, don't (§3, §6).
    @Test func aMovedFolderTakesWhatsRememberedInsideItAlong() {
        let loops = SavedLoops(fileName: "1.mp3", size: 4, loops: TrackLoops(sections: [LoopSection(start: 1, end: 3)]))
        var state = SavedState()
        state.folders = [SidebarFolder(path: "/Me/Course", bookmark: Data()), SidebarFolder(path: "/Me/Course 2", bookmark: Data())]
        state.openFolders = ["/Me/Course", "/Me/Course/Lesson 1", "/Me/Course 2"]
        state.selectedFolder = "/Me/Course/Lesson 1"
        state.queueFolder = "/Me/Course"
        state.lastFile = "/Me/Course/Lesson 1/1.mp3"
        state.listTop = "/Me/Course/Lesson 1/1.mp3"
        state.loops = ["/Me/Course/Lesson 1/1.mp3": loops, "/Me/Course 2/1.mp3": loops]
        state.moveFolder(from: "/Me/Course", to: "/Me/Japanese")
        #expect(state.folders.map(\.path) == ["/Me/Japanese", "/Me/Course 2"])
        #expect(state.openFolders == ["/Me/Japanese", "/Me/Japanese/Lesson 1", "/Me/Course 2"])
        #expect(state.selectedFolder == "/Me/Japanese/Lesson 1" && state.queueFolder == "/Me/Japanese")
        #expect(state.lastFile == "/Me/Japanese/Lesson 1/1.mp3" && state.listTop == state.lastFile)
        #expect(Set(state.loops.keys) == ["/Me/Japanese/Lesson 1/1.mp3", "/Me/Course 2/1.mp3"])
    }

    /// A 2.1 file that's there but can't be read (here: no read permission) is damaged, not "nothing saved yet": it's set
    /// aside with the one-time message, and the next save doesn't replace its loops (§3, §6).
    @Test func aFileThatCantBeReadIsSetAsideNotReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smp-state-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (own, aside) = (folder.appending(path: "State-2.1.json"), folder.appending(path: "State-2.1-unreadable.json"))
        let saved = Data(#"{"rate": 0.6}"#.utf8)
        try saved.write(to: own)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: own.path)
        let store = StateStore(fileURL: own)
        #expect(store.recoveredFromDamage && store.state == SavedState(), "fresh")
        store.update { $0.rate = 0.9 }
        store.flush()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: aside.path)
        #expect(try Data(contentsOf: aside) == saved, "set aside as it was")
    }

    /// A second damaged file doesn't replace the first one set aside; and one that can't even be moved aside stays as it
    /// is, and nothing is written over it that session (§3).
    @Test func aSecondDamagedFileKeepsTheFirstAndOneThatCantBeMovedIsNotWritten() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smp-state-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let own = folder.appending(path: "State-2.1.json")
        try Data("first".utf8).write(to: own)
        _ = StateStore(fileURL: own)
        try Data("second".utf8).write(to: own)
        #expect(StateStore(fileURL: own).recoveredFromDamage)
        #expect(try Data(contentsOf: folder.appending(path: "State-2.1-unreadable.json")) == Data("first".utf8))
        #expect(try Data(contentsOf: folder.appending(path: "State-2.1-unreadable-2.json")) == Data("second".utf8))

        try Data("third".utf8).write(to: own)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path) // no moving
        let stuck = StateStore(fileURL: own)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) // writing would work
        #expect(stuck.recoveredFromDamage && stuck.state == SavedState())
        stuck.update { $0.rate = 0.9 }
        stuck.flush()
        #expect(try Data(contentsOf: own) == Data("third".utf8), "not written over")
    }

    @Test func missingFieldsTakeTheirDefaults() throws {
        let state = try JSONDecoder().decode(SavedState.self, from: Data(#"{"rate": 0.7}"#.utf8))
        #expect(state.rate == 0.7 && state.volume == 1 && state.loops.isEmpty && state.loopDefaults == LoopDefaults())
    }
}
