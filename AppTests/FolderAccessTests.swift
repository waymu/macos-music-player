import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// The sidebar's folders, their bookmarks and what's restored (docs/design/v2-simple.md §1.2, §1.3, §3, §6).
@MainActor
@Suite("Folder access")
struct FolderAccessTests {
    private func makeFolder(_ paths: [String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Course-\(UUID().uuidString)", directoryHint: .isDirectory)
        for path in paths {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: 4).write(to: url)
        }
        return folder
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func aFolderListsEveryTrackBelowItAndASubfolderItsOwn() async throws {
        let folder = try makeFolder(["00 Intro.mp3", "Lesson 1/01 Greetings.mp3", "Lesson 1/Extra/01 Bonus.mp3", "Lesson 2/01 Numbers.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = FolderBrowser(store: StateStore(fileURL: nil))
        browser.add(folder)
        await waitUntil { browser.tracks.count == 4 }
        #expect(browser.tracks.map(\.name) == ["00 Intro", "01 Greetings", "01 Bonus", "01 Numbers"])
        let bonus = browser.tracks[2]
        #expect(browser.displayPath(of: bonus) == "\(folder.lastPathComponent) › Lesson 1 › Extra")
        // A folder inside one that's in the sidebar is selected, not added again.
        browser.add(folder.appending(path: "Lesson 1", directoryHint: .isDirectory))
        #expect(browser.roots.count == 1)
        #expect(browser.tracks.map(\.name) == ["01 Greetings", "01 Bonus"])
        #expect(browser.openFolders.contains(folder.libraryPath), "open down to the selection")
        browser.remove(folder.libraryPath)
        #expect(browser.roots.isEmpty && browser.selection == nil && browser.tracks.isEmpty, "the files stay; the sidebar forgets")
    }

    /// The app became active while the queue's folder was still being read at launch, so it's read again: the queue's
    /// list waits for that read instead of coming back empty (§6).
    @Test func theQueuesListWaitsOutAReadThatsReplaced() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3", "Lesson 1/02.mp3", "Lesson 2/01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StateStore(fileURL: nil)
        let before = FolderBrowser(store: store)
        before.add(folder)
        await waitUntil { before.tracks.count == 3 }
        before.show(folder.appending(path: "Lesson 2", directoryHint: .isDirectory))
        before.startedPlayingSelection()

        let after = FolderBrowser(store: store)
        after.restore()
        let queue = Task { await after.tracks(inFolder: after.queueFolder ?? "") }
        await Task.yield()
        after.refresh()
        #expect(await queue.value.map(\.id) == [folder.appending(path: "Lesson 2/01.mp3").libraryPath])
        #expect(await after.tracks(inFolder: folder.libraryPath).count == 3, "and once it's read, at once")
    }

    /// "/" is its own parent: opening down to a folder in it stops there instead of walking up forever.
    @Test func aFolderInsideTheWholeDiskIsSelectedWithTheFoldersAboveItOpen() {
        let store = StateStore(fileURL: nil)
        store.update { $0.folders = [SidebarFolder(path: "/", bookmark: Data("not a bookmark".utf8))] }
        let browser = FolderBrowser(store: store)
        browser.restore()
        browser.add(URL(fileURLWithPath: "/Volumes/USB/Lesson 1", isDirectory: true))
        #expect(browser.roots.count == 1 && browser.selection == "/Volumes/USB/Lesson 1")
        #expect(browser.openFolders.isSuperset(of: ["/", "/Volumes", "/Volumes/USB"]))
    }

    @Test func aBookmarkThatDoesntResolveShowsFolderNotFound() {
        let store = StateStore(fileURL: nil)
        store.update { $0.folders = [SidebarFolder(path: "/Volumes/USB/Japanese Course", bookmark: Data("not a bookmark".utf8))] }
        let browser = FolderBrowser(store: store)
        browser.restore()
        #expect(browser.roots.map(\.problem) == [.missing])
        #expect(browser.selectedRoot?.name == "Japanese Course", "selected, so its Locate… and Remove show")
    }

    @Test func aFolderDeletedSinceItWasAddedShowsFolderNotFound() async throws {
        let folder = try makeFolder(["1.mp3"])
        let store = StateStore(fileURL: nil)
        FolderBrowser(store: store).add(folder)
        try #require(store.state.folders.count == 1, "kept as a bookmark")
        try FileManager.default.removeItem(at: folder)
        let browser = FolderBrowser(store: store)
        browser.restore()
        #expect(browser.roots.map(\.problem) == [.missing])
    }

    /// A folder renamed in Finder since (its bookmark finds it, stale): it keeps its place in the sidebar under its new
    /// path, and the selection, the queue and what's open inside it follow (§3, §6).
    @Test func aFolderRenamedSinceItWasAddedIsFollowed() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3", "Lesson 2/01.mp3"])
        let renamed = folder.deletingLastPathComponent().appending(path: "Renamed-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: renamed); try? FileManager.default.removeItem(at: folder) }
        let store = StateStore(fileURL: nil)
        let before = FolderBrowser(store: store)
        before.add(folder)
        await waitUntil { before.tracks.count == 2 }
        before.show(folder.appending(path: "Lesson 2", directoryHint: .isDirectory))
        before.startedPlayingSelection()
        try FileManager.default.moveItem(at: folder, to: renamed)

        let after = FolderBrowser(store: store)
        after.restore()
        #expect(after.roots.map(\.id) == [renamed.libraryPath] && after.roots.first?.problem == nil)
        #expect(after.selection == renamed.appending(path: "Lesson 2").libraryPath)
        #expect(after.queueFolder == after.selection && after.openFolders.contains(renamed.libraryPath))
        await waitUntil { after.tracks.count == 1 }
        #expect(after.tracks.map(\.id) == [renamed.appending(path: "Lesson 2/01.mp3").libraryPath])
        #expect(store.state.folders.map(\.path) == [renamed.libraryPath], "remembered under the new path")
    }

    /// The selected subfolder was deleted (or renamed) since: the relaunch selects its sidebar folder instead of an
    /// empty list.
    @Test func aSelectedSubfolderThatsGoneSelectsItsSidebarFolder() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3", "Lesson 2/01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StateStore(fileURL: nil)
        let before = FolderBrowser(store: store)
        before.add(folder)
        await waitUntil { before.tracks.count == 2 }
        before.show(folder.appending(path: "Lesson 2", directoryHint: .isDirectory))
        try FileManager.default.removeItem(at: folder.appending(path: "Lesson 2"))

        let after = FolderBrowser(store: store)
        after.restore()
        await waitUntil { after.selection == folder.libraryPath }
        #expect(after.selection == folder.libraryPath && store.state.selectedFolder == folder.libraryPath)
        await waitUntil { after.tracks.count == 1 }
        #expect(after.tracks.map(\.id) == [folder.appending(path: "Lesson 1/01.mp3").libraryPath])
    }

    /// A relaunch brings back the sidebar, what's open, the selection, the list's place and the queue's list (§6).
    @Test func aRelaunchRestoresTheSidebarSelectionAndQueue() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3", "Lesson 1/02.mp3", "Lesson 2/01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StateStore(fileURL: nil)
        let before = FolderBrowser(store: store)
        before.add(folder)
        await waitUntil { before.tracks.count == 3 }
        before.show(folder.appending(path: "Lesson 2", directoryHint: .isDirectory))
        before.startedPlayingSelection()
        before.show(folder.appending(path: "Lesson 1", directoryHint: .isDirectory))
        before.listScrolled(top: before.tracks[1].id)

        let after = FolderBrowser(store: store)
        after.restore()
        #expect(after.roots.map(\.id) == [folder.libraryPath])
        #expect(after.openFolders.contains(folder.libraryPath))
        #expect(after.selection == folder.appending(path: "Lesson 1").libraryPath)
        #expect(after.scrollTarget == before.tracks[1].id, "the list reopens where it was")
        #expect(after.queueFolder == folder.appending(path: "Lesson 2").libraryPath)
        let queue = await after.tracks(inFolder: after.queueFolder ?? "")
        #expect(queue.map(\.id) == [folder.appending(path: "Lesson 2/01.mp3").libraryPath])
    }
}
