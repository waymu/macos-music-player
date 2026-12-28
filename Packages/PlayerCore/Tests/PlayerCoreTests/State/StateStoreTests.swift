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

    @Test func missingFieldsTakeTheirDefaults() throws {
        let state = try JSONDecoder().decode(SavedState.self, from: Data(#"{"rate": 0.7}"#.utf8))
        #expect(state.rate == 0.7 && state.volume == 1 && state.loops.isEmpty && state.loopDefaults == LoopDefaults())
    }
}
