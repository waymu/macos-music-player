import AppKit
import AVFoundation
import PlayerCore
import Testing
@testable import ABLoopPlayer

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
        #expect(browser.folderNames(of: bonus) == [folder.lastPathComponent, "Lesson 1", "Extra"])
        // A folder inside one that's in the sidebar is selected, not added again.
        browser.add(folder.appending(path: "Lesson 1", directoryHint: .isDirectory))
        #expect(browser.roots.count == 1)
        #expect(browser.tracks.map(\.name) == ["01 Greetings", "01 Bonus"])
        #expect(browser.openFolders.contains(folder.libraryPath), "open down to the selection")
        browser.remove(folder.libraryPath)
        #expect(browser.roots.isEmpty && browser.selection == nil && browser.tracks.isEmpty, "the files stay; the sidebar forgets")
    }

    /// The sidebar's rows follow an add, a remove and a changed read folder by folder: the other folders keep their
    /// rows and what's open in them, and the selected folder stays selected (§1.2, §8).
    @Test func theSidebarsRowsFollowAnAddARemoveAndAChangedRead() async throws {
        let course = try makeFolder(["Lesson 1/01.mp3", "Lesson 2/01.mp3"])
        let other = try makeFolder(["01.mp3"])
        defer { try? FileManager.default.removeItem(at: course); try? FileManager.default.removeItem(at: other) }
        var environment = LaunchEnvironment()
        environment.usesEphemeralState = true
        let app = AppModel(environment: environment)
        let sidebar = SidebarController(app: app)
        let outlines = sidebar.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSOutlineView }
        let outline = try #require(outlines.first)
        func rows() -> [String] { (0..<outline.numberOfRows).compactMap { (outline.item(atRow: $0) as? SidebarController.Item)?.name } }
        let (o, c) = (other.lastPathComponent, course.lastPathComponent)
        app.browser.add(other)
        app.browser.add(course)
        app.browser.show(course.appending(path: "Lesson 2", directoryHint: .isDirectory))
        await waitUntil { rows().count == 5 && outline.selectedRow == 4 }
        #expect(rows() == ["Folders", o, c, "Lesson 1", "Lesson 2"])
        let courseRow = try #require(outline.item(atRow: 2) as? SidebarController.Item)

        app.browser.remove(other.libraryPath)
        await waitUntil { rows().count == 4 }
        #expect(rows() == ["Folders", c, "Lesson 1", "Lesson 2"])
        #expect(outline.item(atRow: 1) as? SidebarController.Item === courseRow, "the course's rows are kept")
        #expect(outline.isItemExpanded(courseRow) && outline.selectedRow == 3, "still open, Lesson 2 still selected")

        app.browser.add(other)
        app.browser.show(course.appending(path: "Lesson 2", directoryHint: .isDirectory))
        await waitUntil { rows().count == 5 && outline.selectedRow == 3 }
        #expect(rows() == ["Folders", c, "Lesson 1", "Lesson 2", o])

        let lesson3 = course.appending(path: "Lesson 3", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: lesson3, withIntermediateDirectories: true)
        try Data(count: 4).write(to: lesson3.appending(path: "01.mp3"))
        app.browser.refresh()
        await waitUntil { rows().count == 6 }
        #expect(rows() == ["Folders", c, "Lesson 1", "Lesson 2", "Lesson 3", o], "the changed read, open as it was")
        #expect(outline.selectedRow == 3)
    }

    /// Adding the folder that holds one in the sidebar puts it in that one's place, with that one inside its tree,
    /// rather than listing the same files under two sidebar folders (§1.2).
    @Test func addingTheFolderAboveOneInTheSidebarTakesItsPlace() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3", "Lesson 2/01.mp3"])
        let other = try makeFolder(["01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: other) }
        let lesson1 = folder.appending(path: "Lesson 1", directoryHint: .isDirectory)
        let browser = FolderBrowser(store: StateStore(fileURL: nil))
        browser.add(other)
        browser.add(lesson1)
        await waitUntil { browser.tracks.count == 1 }
        browser.add(folder)
        #expect(browser.roots.map(\.id) == [other.libraryPath, folder.libraryPath], "in Lesson 1's place")
        #expect(browser.selection == lesson1.libraryPath, "what was selected inside it stays selected")
        #expect(browser.openFolders.contains(folder.libraryPath))
        await waitUntil { browser.roots.last?.scan != nil }
        #expect(browser.tracks.map(\.id) == [folder.appending(path: "Lesson 1/01.mp3").libraryPath])
    }

    /// The app became active while the queue's folder was still being read at launch: the queue's list waits for that
    /// read (it isn't started again) instead of coming back empty (§6).
    @Test func theQueuesListWaitsForTheLaunchRead() async throws {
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

    /// The speaker shows on the playing file's folder, or on the closed folder it's in (§1.2).
    @Test func theSpeakerMarksThePlayingFileOrTheClosedFolderItsIn() async throws {
        let folder = try makeFolder(["Lesson 1/Extra/01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = FolderBrowser(store: StateStore(fileURL: nil))
        browser.add(folder)
        await waitUntil { browser.tracks.count == 1 }
        browser.playing = folder.appending(path: "Lesson 1/Extra/01.mp3").libraryPath
        #expect(browser.playingFolderPath == folder.appending(path: "Lesson 1").libraryPath, "Lesson 1 is closed")
        browser.openFolders.insert(folder.appending(path: "Lesson 1").libraryPath)
        #expect(browser.playingFolderPath == folder.appending(path: "Lesson 1/Extra").libraryPath)
        browser.openFolders.remove(folder.libraryPath)
        #expect(browser.playingFolderPath == folder.libraryPath)
        browser.playing = nil
        #expect(browser.playingFolderPath == nil)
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

    /// "Add “Japanese Course” again" (§3): adding a sidebar folder again gives it a new bookmark, so it opens after a
    /// relaunch too.
    @Test func aSidebarFolderAddedAgainGetsANewBookmark() async throws {
        let folder = try makeFolder(["1.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StateStore(fileURL: nil)
        store.update { $0.folders = [SidebarFolder(path: folder.libraryPath, bookmark: Data("not a bookmark".utf8))] }
        let browser = FolderBrowser(store: store)
        browser.restore()
        try #require(browser.roots.map(\.problem) == [.missing])
        browser.add(folder)
        #expect(browser.roots.map(\.id) == [folder.libraryPath] && browser.roots.first?.problem == nil)
        await waitUntil { browser.tracks.count == 1 }
        #expect(browser.tracks.count == 1)

        let relaunched = FolderBrowser(store: store)
        relaunched.restore()
        #expect(relaunched.roots.map(\.problem) == [nil], "the new bookmark was saved")
    }

    /// Locate… finds a missing folder somewhere else: the selection, the queue and what's open inside it follow (§3).
    @Test func aFolderLocatedElsewhereTakesItsPlaceAlong() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3", "Lesson 2/01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = "/Volumes/USB-\(UUID().uuidString)/Course"
        let store = StateStore(fileURL: nil)
        store.update {
            $0.folders = [SidebarFolder(path: old, bookmark: Data("not a bookmark".utf8))]
            $0.openFolders = [old]
            $0.selectedFolder = old + "/Lesson 2"
            $0.queueFolder = old + "/Lesson 2"
        }
        let browser = FolderBrowser(store: store)
        browser.restore()
        try #require(browser.roots.map(\.problem) == [.missing])
        browser.locate(old, at: folder)
        let lesson2 = folder.appending(path: "Lesson 2").libraryPath
        #expect(browser.roots.map(\.id) == [folder.libraryPath] && browser.roots.first?.problem == nil)
        #expect(browser.queueFolder == lesson2 && browser.openFolders.contains(folder.libraryPath))
        #expect(store.state.queueFolder == lesson2 && store.state.folders.map(\.path) == [folder.libraryPath])
    }

    /// Locate… pointed at a folder that's in the sidebar already: no second copy of it.
    @Test func locatingAFolderThatsInTheSidebarAlreadyKeepsOneCopy() async throws {
        let folder = try makeFolder(["1.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let missing = "/Volumes/USB-\(UUID().uuidString)/Course"
        let store = StateStore(fileURL: nil)
        let browser = FolderBrowser(store: store)
        browser.add(folder)
        store.update { $0.folders.append(SidebarFolder(path: missing, bookmark: Data("not a bookmark".utf8))) }
        let relaunched = FolderBrowser(store: store)
        relaunched.restore()
        try #require(relaunched.roots.map(\.problem) == [nil, .missing])
        relaunched.locate(missing, at: folder)
        #expect(relaunched.roots.map(\.id) == [folder.libraryPath] && relaunched.selection == folder.libraryPath)
        #expect(store.state.folders.map(\.path) == [folder.libraryPath])
    }

    /// A sidebar folder that goes away while the app is open shows "Folder not found", not the tree it had (§3).
    @Test func aFolderThatGoesAwayLosesItsTree() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = FolderBrowser(store: StateStore(fileURL: nil))
        browser.add(folder)
        await waitUntil { browser.roots.first?.scan != nil }
        try FileManager.default.removeItem(at: folder)
        browser.refresh()
        await waitUntil { browser.roots.first?.problem != nil }
        #expect(browser.roots.first?.problem == .missing && browser.roots.first?.scan == nil)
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

    /// A sidebar folder renamed while the app is open is followed when the app is active again, not shown as not found;
    /// the player's queue is told (§3).
    @Test func aFolderRenamedWhileOpenIsFollowedOnReturn() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3"])
        let renamed = folder.deletingLastPathComponent().appending(path: "Renamed-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: renamed); try? FileManager.default.removeItem(at: folder) }
        let browser = FolderBrowser(store: StateStore(fileURL: nil))
        var moves: [(String, String)] = []
        browser.folderMoved = { moves.append(($0, $1)) }
        browser.add(folder)
        await waitUntil { browser.tracks.count == 1 }
        try FileManager.default.moveItem(at: folder, to: renamed)
        browser.refresh()
        await waitUntil { browser.roots.first?.id == renamed.libraryPath && browser.tracks.first?.id.hasPrefix(renamed.libraryPath) == true }
        #expect(browser.roots.map(\.id) == [renamed.libraryPath] && browser.roots.first?.problem == nil)
        #expect(browser.selection == renamed.libraryPath)
        #expect(browser.tracks.map(\.id) == [renamed.appending(path: "Lesson 1/01.mp3").libraryPath])
        #expect(moves.count == 1 && moves.first?.0 == folder.libraryPath && moves.first?.1 == renamed.libraryPath)
    }

    /// A subfolder made since the last read and then dropped (or selected) shows its own list once it's read, not its
    /// sidebar folder's.
    @Test func aSubfolderMadeSinceTheLastReadIsShown() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = FolderBrowser(store: StateStore(fileURL: nil))
        browser.add(folder)
        await waitUntil { browser.tracks.count == 1 }
        let lesson2 = folder.appending(path: "Lesson 2", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: lesson2, withIntermediateDirectories: true)
        try Data(count: 4).write(to: lesson2.appending(path: "01.mp3"))
        browser.add(lesson2)
        #expect(browser.selection == lesson2.libraryPath, "not redirected by the old read")
        await waitUntil { browser.tracks.first?.id == lesson2.appending(path: "01.mp3").libraryPath }
        #expect(browser.selection == lesson2.libraryPath && browser.tracks.map(\.id) == [lesson2.appending(path: "01.mp3").libraryPath])
    }

    /// A sidebar folder moved into another one joins its tree: the outer one stays, the inner one goes (as when adding).
    @Test func aSidebarFolderMovedIntoAnotherJoinsIt() async throws {
        let outer = try makeFolder(["Lesson 1/01.mp3"])
        let inner = try makeFolder(["01.mp3"])
        let moved = outer.appending(path: "Extra-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: outer); try? FileManager.default.removeItem(at: inner) }
        let store = StateStore(fileURL: nil)
        let before = FolderBrowser(store: store)
        before.add(outer)
        before.add(inner)
        await waitUntil { before.roots.allSatisfy { $0.scan != nil } }
        try FileManager.default.moveItem(at: inner, to: moved)

        let after = FolderBrowser(store: store)
        after.restore()
        #expect(after.roots.map(\.id) == [outer.libraryPath])
        #expect(store.state.folders.map(\.path) == [outer.libraryPath])
        #expect(after.selection == moved.libraryPath, "what was selected inside it stays selected")
        await waitUntil { after.roots.first?.scan?.folder(at: moved.libraryPath) != nil }
        #expect(after.roots.first?.scan?.folder(at: moved.libraryPath) != nil, "part of the outer one's tree")
    }

    /// A sidebar folder moved into another one while the app is open: read again (the app became active), it joins that
    /// one. It was the last in the sidebar, so the read's end used to index past the sidebar's folders (a trap).
    @Test func aSidebarFolderMovedIntoAnotherWhileOpenJoinsIt() async throws {
        let outer = try makeFolder(["Lesson 1/01.mp3"])
        let inner = try makeFolder(["01.mp3"])
        let moved = outer.appending(path: "Extra-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: outer); try? FileManager.default.removeItem(at: inner) }
        let browser = FolderBrowser(store: StateStore(fileURL: nil))
        browser.add(outer)
        browser.add(inner)
        await waitUntil { browser.roots.count == 2 && browser.roots.allSatisfy { $0.scan != nil } }
        try FileManager.default.moveItem(at: inner, to: moved)
        browser.refresh()
        await waitUntil { browser.roots.count == 1 }
        #expect(browser.roots.map(\.id) == [outer.libraryPath])
        await waitUntil { browser.roots.first?.scan?.folder(at: moved.libraryPath) != nil }
        #expect(browser.roots.first?.scan?.folder(at: moved.libraryPath) != nil, "part of the outer one's tree")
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

    /// Decision 45: at launch the sidebar folders are read only once the last file is restored; a queue's list asked
    /// for meanwhile waits for that read instead of coming back empty.
    @Test func readsHeldAtLaunchStartWhenReleased() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3", "Lesson 1/02.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StateStore(fileURL: nil)
        let before = FolderBrowser(store: store)
        before.add(folder)
        await waitUntil { before.tracks.count == 2 }

        let after = FolderBrowser(store: store)
        after.holdReads()
        after.restore()
        let queue = Task { await after.tracks(inFolder: folder.appending(path: "Lesson 1").libraryPath) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(after.isReading && after.tracks.isEmpty && after.roots.first?.scan == nil, "not read while held")
        after.releaseReads()
        #expect(await queue.value.count == 2)
        await waitUntil { after.tracks.count == 2 }
        #expect(after.tracks.count == 2)
    }

    /// A folder dropped on the app while it's starting (restoring the last file) is added, not left pending.
    @Test func aFolderOpenedWhileStartingIsAdded() async throws {
        let folder = try makeFolder(["01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        var environment = LaunchEnvironment()
        environment.usesEphemeralState = true
        let app = AppModel(environment: environment)
        let delegate = AppDelegate()
        delegate.model = app
        let starting = Task { await app.start() }
        await waitUntil { app.started }
        delegate.application(NSApp, open: [folder])
        await starting.value
        #expect(app.browser.roots.map(\.id) == [folder.libraryPath] && delegate.pendingFolder == nil)
    }

    /// Decision 45: the window shows once the sidebar folders' saved reads are shown, so its first frame has the tree and
    /// the list; with no saved read (or one that can't be read), at once.
    @Test func aMissingSavedReadDoesntHoldTheWindow() async throws {
        let folder = try makeFolder(["Lesson 1/01.mp3"])
        let listings = FileManager.default.temporaryDirectory.appending(path: "Listings-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: listings, withIntermediateDirectories: true)
        defer { for url in [folder, listings] { try? FileManager.default.removeItem(at: url) } }
        let store = StateStore(fileURL: nil)
        let bookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        store.update { $0.folders = [SidebarFolder(path: folder.libraryPath, bookmark: bookmark)] }
        func launch() async -> (FolderBrowser, Duration) {
            let browser = FolderBrowser(store: store, listings: listings)
            browser.holdReads()
            browser.restore()
            let started = ContinuousClock.now
            await browser.savedReadsShown(within: .seconds(10))
            return (browser, ContinuousClock.now - started)
        }

        let (first, firstWait) = await launch()
        #expect(firstWait < .seconds(1) && first.roots.first?.scan == nil, "no saved read: at once")
        first.releaseReads()
        await waitUntil { first.tracks.count == 1 }
        let saved = try FileManager.default.contentsOfDirectory(at: listings, includingPropertiesForKeys: nil)
        #expect(saved.count == 1, "the read was saved")

        let (second, _) = await launch()
        #expect(second.roots.first?.scan != nil && second.tracks.count == 1, "the saved read is shown when it returns")

        for file in saved { try Data("not a listing".utf8).write(to: file) }
        let (third, thirdWait) = await launch()
        #expect(thirdWait < .seconds(1) && third.roots.first?.scan == nil, "a damaged saved read: at once, nothing shown")
    }

    /// While a folder's first read is under way, "Reading…" shows above the list and the list starts 2 pt below it; then
    /// the list goes back up. The list's two tops are never required at once (no constraint conflict).
    @Test func theReadingLineMovesTheListDownAndBack() async throws {
        let folder = try makeFolder(["01.mp3"])
        defer { try? FileManager.default.removeItem(at: folder) }
        var environment = LaunchEnvironment()
        environment.usesEphemeralState = true
        let app = AppModel(environment: environment)
        let list = TrackListController(app: app)
        list.view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let reading = try #require(list.view.subviews.compactMap { $0 as? NSTextField }.first)
        let scroll = try #require(list.view.subviews.compactMap { $0 as? NSScrollView }.first)
        app.browser.holdReads()
        app.browser.add(folder)
        await waitUntil { !reading.isHidden }
        list.view.layoutSubtreeIfNeeded()
        let readingBottom = reading.alignmentRect(forFrame: reading.frame).minY
        #expect(!reading.isHidden && abs(scroll.frame.maxY - (readingBottom - 2)) < 0.5, "the list 2 pt below the reading line")
        app.browser.releaseReads()
        await waitUntil { reading.isHidden }
        list.view.layoutSubtreeIfNeeded()
        #expect(abs(scroll.frame.maxY - list.view.bounds.maxY) < 0.5, "and back up")
    }

    /// Decision 45: at launch the last file is back, paused at its place, before its sidebar folder has been read (a
    /// folder like Documents takes seconds); the queue's list joins it once the read is done, the file and place kept.
    @Test func theLastFileIsRestoredBeforeTheListingFinishes() async throws {
        let folder = try makeFolder([])
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["01 Intro.wav", "02 At the Station.wav", "03 Hotel.wav"] { try writeSilence(to: folder.appending(path: name)) }
        let last = folder.appending(path: "02 At the Station.wav").libraryPath
        var environment = LaunchEnvironment()
        environment.usesEphemeralState = true
        let app = AppModel(environment: environment)
        let bookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        app.store.update {
            $0.folders = [SidebarFolder(path: folder.libraryPath, bookmark: bookmark)]
            $0.queueFolder = folder.libraryPath
            $0.lastFile = last
            $0.lastPosition = 0.5
        }
        let listing = DispatchSemaphore(value: 0) // blocking-ok: a held read, like a big folder's; the test releases it
        defer { listing.signal() }
        app.browser.read = { url, cache, previous, progress in
            _ = listing.wait(timeout: .now() + 10)
            return FolderListing.scan(url, cache: cache, previous: previous, progress: progress)
        }
        await app.start()
        #expect(app.browser.tracks.isEmpty && app.browser.isReading, "the folder's still being read")
        #expect(app.player.currentTrack?.id == last && app.player.isWaitingForList)
        #expect(!app.player.isPlaying && abs(app.player.currentTime - 0.5) < 0.05, "paused at its place")
        listing.signal()
        await waitUntil { !app.player.isWaitingForList }
        #expect(app.player.files.map(\.name) == ["01 Intro", "02 At the Station", "03 Hotel"])
        #expect(app.player.currentIndex == 1 && abs(app.player.currentTime - 0.5) < 0.05, "the file and its place kept")
    }

    /// A short silent WAV, so the engine opens it.
    private func writeSilence(to url: URL) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = buffer.frameCapacity
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        try AVAudioFile(forWriting: url, settings: settings).write(from: buffer)
    }
}
