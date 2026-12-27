import Foundation
import Testing
@testable import PlayerCore

/// A queue's Edited mark (docs/design/queues.md; deep pass QM-2, QM-7, QM-10): the user's own edits set it, and a
/// list refilling the queue clears it. Playing a list again keeps an edited queue (MultipleQueuesTests).
@MainActor
@Suite("Queue Edited state")
struct QueueEditedStateTests {
    static let album = QueueSource(key: "album:a", name: "Album A")
    static let folder = QueueSource(key: "folder:/m", name: "m")

    /// The edits that mark a queue (QM-7). The queue's drop-insert is Add to Queue plus a move.
    enum Edit: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case playNext, addToQueue, insertAndPlay, remove, move, clear

        var testDescription: String { rawValue }

        @MainActor func apply(to h: PlayerHarness) {
            switch self {
            case .playNext: h.player.playNext([h.ids[4]])
            case .addToQueue: h.player.addToQueue([h.ids[4]])
            case .insertAndPlay: h.player.insertAndPlay([h.ids[4]])
            case .remove: h.player.removeFromQueue([h.player.queue.items[1].id])
            case .move: h.player.moveQueueItems(fromOffsets: [0], toOffset: 3)
            case .clear: h.player.clearQueue()
            }
        }
    }

    @Test(arguments: Edit.allCases)
    func eachEditMarksTheQueue(_ edit: Edit) async throws {
        let h = try await PlayerHarness.make()
        await h.player.play(Array(h.ids[0..<4]), startingAt: 0, in: Self.album)
        #expect(h.player.activeQueue?.isEdited == false, "a list's queue starts unedited")
        edit.apply(to: h)
        #expect(h.player.activeQueue?.isEdited == true)
    }

    @Test func shuffleRenameAndLibraryChangesDontMarkIt() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play(h.ids, startingAt: 0, in: Self.album)
        h.player.setShuffled(true)
        await h.player.renameQueue(h.player.activeQueueID, to: "Road Trip")
        var library = h.library
        library[h.ids[4]] = nil // a song left the library (deleted, or its folder excluded)
        h.player.setLibrary(library)
        #expect(h.player.queue.count == 4)
        #expect(h.player.activeQueue?.isEdited == false)
    }

    @Test func theMarkIsSavedAndSurvivesARelaunch() async throws {
        let defaults = UserDefaults(suiteName: "edited-\(UUID().uuidString)")!
        let h = try await PlayerHarness.make(defaults: defaults)
        await h.player.play(Array(h.ids[0..<3]), startingAt: 0, in: Self.album)
        h.player.addToQueue([h.ids[4]])
        await h.player.refreshQueues() // reads the database
        #expect(h.player.activeQueue?.isEdited == true, "written with the queue save")
        await h.player.saveState()
        let restored = try await PlayerHarness.make(defaults: defaults, db: h.db)
        #expect(restored.player.activeQueue?.isEdited == true)
    }

    @Test func anEmptiedQueueTakenOverByTheNextListIsUneditedAgain() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play(h.ids, startingAt: 0, in: Self.album)
        let id = h.player.activeQueueID
        h.player.clearQueue()
        #expect(h.player.activeQueue?.isEdited == true)
        await h.player.play(h.ids, startingAt: 0, in: Self.folder)
        #expect(h.player.activeQueueID == id, "the empty active queue was reused")
        #expect(h.player.activeQueue?.source == "folder:/m")
        #expect(h.player.activeQueue?.isEdited == false)
        await h.player.refreshQueues()
        #expect(h.player.activeQueue?.isEdited == false, "cleared in the database too")
    }

    @Test func undoingADeleteBringsBackTheMark() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play(Array(h.ids[0..<3]), startingAt: 0, in: Self.album)
        let album = h.player.activeQueueID
        h.player.playNext([h.ids[4]])
        await h.player.play([h.ids[3]], in: Self.folder)
        let undo = try #require(await h.player.deleteQueues([album]))
        await h.player.undoQueueEdit(undo)
        #expect(h.player.queues.first { $0.id == album }?.isEdited == true, "the snapshot carries it")
    }

    @Test func aMergeMarksItsTargetAndUndoUnmarksIt() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play([h.ids[1]], in: Self.folder)
        let folder = h.player.activeQueueID
        await h.player.play([h.ids[0]], startingAt: 0, in: Self.album)
        let album = h.player.activeQueueID
        let undo = try #require(await h.player.mergeQueues([folder], into: album))
        #expect(h.player.activeQueue?.isEdited == true, "the playing target (QM-10)")
        await h.player.undoQueueEdit(undo)
        #expect(h.player.queues.first { $0.id == album }?.isEdited == false)
    }

    @Test func aMergeIntoAnInactiveQueueMarksIt() async throws {
        let h = try await PlayerHarness.make()
        await h.player.play([h.ids[0]], startingAt: 0, in: Self.album)
        let album = h.player.activeQueueID
        await h.player.play([h.ids[1]], in: Self.folder)
        await h.player.play([h.ids[2]], in: QueueSource(key: "genre:x", name: "X"))
        let folder = try #require(h.player.queues.first { $0.source == "folder:/m" }?.id)
        try #require(await h.player.mergeQueues([folder], into: album) != nil)
        #expect(h.player.queues.first { $0.id == album }?.isEdited == true)
    }
}
