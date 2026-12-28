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

    /// 2.0 → 2.1 loses nothing (§6): the open folder becomes the first sidebar folder, the browsed subfolder the
    /// selection (open down to it), the last file's folder the queue; the file, its place, loops, speed and volume carry
    /// over. Open Recent isn't carried over.
    @Test func version2StateCarriesOver() throws {
        let bookmark = Data("bookmark".utf8).base64EncodedString()
        let json = """
            {"folderBookmark": "\(bookmark)", "folderPath": "/Users/me/Course", "browsedFolder": "/Users/me/Course/Lesson 1/Extra",
             "recentFolders": [{"path": "/Users/me/Podcast", "bookmark": "\(bookmark)"}],
             "lastFile": "/Users/me/Course/Lesson 2/01 Numbers.mp3", "lastPosition": 12.5, "rate": 0.8, "volume": 0.6,
             "loopDefaults": {"repeatCount": 5, "pauseBetweenRepeats": 2, "pauseBetweenSections": 3},
             "loops": {"/Users/me/Course/Lesson 2/01 Numbers.mp3": {"fileName": "01 Numbers.mp3", "size": 4,
               "loops": {"isEnabled": true, "pauseBetweenSections": 2, "sections": [{"id": "6A1D1E52-6B2F-4F42-9D8C-1C1E3F8E2B11", "start": 1, "end": 3, "repeatCount": 3, "pauseBetweenRepeats": 1}]}}}}
            """
        let state = try JSONDecoder().decode(SavedState.self, from: Data(json.utf8))
        #expect(state.folders == [SidebarFolder(path: "/Users/me/Course", bookmark: Data("bookmark".utf8))])
        #expect(state.selectedFolder == "/Users/me/Course/Lesson 1/Extra")
        #expect(state.openFolders == ["/Users/me/Course", "/Users/me/Course/Lesson 1"])
        #expect(state.queueFolder == "/Users/me/Course/Lesson 2")
        #expect(state.lastFile == "/Users/me/Course/Lesson 2/01 Numbers.mp3" && state.lastPosition == 12.5)
        #expect(state.rate == 0.8 && state.volume == 0.6 && state.loopDefaults.repeatCount == 5)
        #expect(state.loops.first?.value.loops.sections.count == 1)
        let again = try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(state))
        #expect(again == state, "saved as 2.1, read back the same")
    }

    /// 2.1 keeps its own file: 2.0's is read once (nothing there yet) and never written, so 2.0 still finds its state.
    @Test func version2sFileIsReadButNeverWritten() throws {
        let earlier = temporaryFile()
        let own = temporaryFile()
        defer { try? FileManager.default.removeItem(at: earlier); try? FileManager.default.removeItem(at: own) }
        let original = Data(#"{"rate": 0.7, "lastFile": "/Course/1.mp3"}"#.utf8)
        try FileManager.default.createDirectory(at: earlier.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: earlier)
        let store = StateStore(fileURL: own, earlierFileURL: earlier)
        #expect(store.state.rate == 0.7 && store.state.lastFile == "/Course/1.mp3")
        store.update { $0.volume = 0.5 }
        store.flush()
        #expect(try Data(contentsOf: earlier) == original, "2.0's file is untouched")
        #expect(StateStore(fileURL: own, earlierFileURL: earlier).state.volume == 0.5, "2.1 reads its own file from then on")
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

    /// 2.0 states that don't fit: a browsed folder or last file outside the folder (the folder was changed under it), a
    /// state without a folder, and the disk itself ("/", its own parent) as the folder. What fits carries over; nothing
    /// points outside the sidebar.
    @Test func version2EdgeCases() throws {
        let bookmark = Data("b".utf8).base64EncodedString()
        let outside = try JSONDecoder().decode(SavedState.self, from: Data("""
            {"folderBookmark": "\(bookmark)", "folderPath": "/Me/Course", "browsedFolder": "/Me/Other/Lesson",
             "lastFile": "/Me/Other/1.mp3", "lastPosition": 3, "rate": 0.9}
            """.utf8))
        #expect(outside.folders.map(\.path) == ["/Me/Course"] && outside.selectedFolder == "/Me/Course")
        #expect(outside.openFolders == ["/Me/Course"] && outside.queueFolder == nil, "no queue outside the sidebar")
        #expect(outside.lastFile == "/Me/Other/1.mp3" && outside.rate == 0.9, "kept: it just won't reopen")
        let noFolder = try JSONDecoder().decode(SavedState.self, from: Data(#"{"folderPath": "/Me/Course", "rate": 0.8, "volume": 0.5}"#.utf8))
        #expect(noFolder.folders.isEmpty && noFolder.selectedFolder == nil && noFolder.rate == 0.8 && noFolder.volume == 0.5)
        let disk = try JSONDecoder().decode(SavedState.self, from: Data("""
            {"folderBookmark": "\(bookmark)", "folderPath": "/", "browsedFolder": "/Users/me"}
            """.utf8))
        #expect(disk.folders.map(\.path) == ["/"] && disk.selectedFolder == "/Users/me" && disk.openFolders == ["/", "/Users"])
    }

    /// A damaged 2.1 file is set aside as State-2.1-unreadable.json and the app starts fresh (not from 2.0's file); a
    /// damaged 2.0 file is simply not carried over. 2.0's files are never touched, its own set-aside file included.
    @Test func damagedFilesNeverTouchVersion2sFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smp-state-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (own, earlier, earlierAside) = (folder.appending(path: "State-2.1.json"), folder.appending(path: "State.json"),
                                            folder.appending(path: "State-unreadable.json"))
        try Data(#"{"rate": 0.7}"#.utf8).write(to: earlier)
        try Data("2.0's own damaged file".utf8).write(to: earlierAside)
        try Data("not json".utf8).write(to: own)
        let store = StateStore(fileURL: own, earlierFileURL: earlier)
        #expect(store.recoveredFromDamage && store.state == SavedState(), "fresh, not 2.0's state again")
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "State-2.1-unreadable.json").path))
        #expect(try Data(contentsOf: earlier) == Data(#"{"rate": 0.7}"#.utf8))
        #expect(try Data(contentsOf: earlierAside) == Data("2.0's own damaged file".utf8))

        try FileManager.default.removeItem(at: folder.appending(path: "State-2.1-unreadable.json"))
        try Data("not json either".utf8).write(to: earlier)
        let fromDamaged2 = StateStore(fileURL: folder.appending(path: "none.json"), earlierFileURL: earlier)
        #expect(fromDamaged2.state == SavedState() && !fromDamaged2.recoveredFromDamage)
        #expect(try Data(contentsOf: earlier) == Data("not json either".utf8), "left as it was")
    }

    /// A 2.1 file that's there but can't be read (here: no read permission) is damaged, not "nothing saved yet": it's set
    /// aside with the one-time message, and neither 2.0's state nor the next save replaces its loops (§3, §6).
    @Test func aFileThatCantBeReadIsSetAsideNotReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smp-state-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (own, earlier, aside) = (folder.appending(path: "State-2.1.json"), folder.appending(path: "State.json"),
                                     folder.appending(path: "State-2.1-unreadable.json"))
        let saved = Data(#"{"rate": 0.6}"#.utf8)
        try saved.write(to: own)
        try Data(#"{"rate": 0.7}"#.utf8).write(to: earlier)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: own.path)
        let store = StateStore(fileURL: own, earlierFileURL: earlier)
        #expect(store.recoveredFromDamage && store.state == SavedState(), "fresh, not 2.0's state")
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
