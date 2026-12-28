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

    @Test func missingFieldsTakeTheirDefaults() throws {
        let state = try JSONDecoder().decode(SavedState.self, from: Data(#"{"rate": 0.7}"#.utf8))
        #expect(state.rate == 0.7 && state.volume == 1 && state.loops.isEmpty && state.loopDefaults == LoopDefaults())
    }
}
