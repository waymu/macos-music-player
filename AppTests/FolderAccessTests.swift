import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// The opened folder and its bookmark (docs/design/v2-simple.md §1.1, §3, §6).
@MainActor
@Suite("Folder access")
struct FolderAccessTests {
    private func makeFolder(files: [String] = [], subfolders: [String] = []) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Course-\(UUID().uuidString)", directoryHint: .isDirectory)
        for name in subfolders { try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in files { try Data(count: 4).write(to: folder.appending(path: name)) }
        return folder
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func aFolderOpensIntoItsSubfoldersAndBackButNotAbove() async throws {
        let folder = try makeFolder(files: ["2 b.mp3", "10 c.mp3"], subfolders: ["Lesson 1"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = FolderBrowser(store: StateStore(fileURL: nil))
        browser.open(folder)
        await waitUntil { browser.contents.files.count == 2 }
        #expect(browser.contents.files.map(\.name) == ["2 b", "10 c"])
        #expect(browser.contents.folders.map(\.lastPathComponent) == ["Lesson 1"])
        #expect(!browser.isInSubfolder)
        browser.show(folder.appending(path: "Lesson 1", directoryHint: .isDirectory))
        #expect(browser.isInSubfolder && browser.path.map(\.lastPathComponent) == [folder.lastPathComponent, "Lesson 1"])
        browser.goBack()
        browser.goBack()
        #expect(browser.folder?.libraryPath == folder.libraryPath, "never above the opened folder")
    }

    @Test func aBookmarkThatDoesntResolveShowsCantFindWithTheFoldersName() {
        let store = StateStore(fileURL: nil)
        store.update {
            $0.folderBookmark = Data("not a bookmark".utf8)
            $0.folderPath = "/Volumes/USB/Japanese Course"
        }
        let browser = FolderBrowser(store: store)
        browser.restore()
        #expect(browser.problem == .missing(name: "Japanese Course"))
        #expect(browser.root == nil)
    }

    @Test func aFolderDeletedSinceItWasOpenedShowsCantFind() throws {
        let folder = try makeFolder()
        let store = StateStore(fileURL: nil)
        FolderBrowser(store: store).open(folder)
        try #require(store.state.folderBookmark != nil, "the folder is kept as a bookmark")
        try FileManager.default.removeItem(at: folder)
        let browser = FolderBrowser(store: store)
        browser.restore()
        #expect(browser.problem == .missing(name: folder.lastPathComponent))
    }
}
