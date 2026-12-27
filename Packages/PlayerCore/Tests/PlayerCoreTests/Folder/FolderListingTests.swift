import Foundation
import Testing
@testable import PlayerCore

@Suite("FolderListing")
struct FolderListingTests {
    @Test func subfoldersFirstThenAudioFilesInFindersOrder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "smp-list-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileManager.default
        try files.createDirectory(at: root.appending(path: "Lesson 10"), withIntermediateDirectories: true)
        try files.createDirectory(at: root.appending(path: "Lesson 2"), withIntermediateDirectories: true)
        try files.createDirectory(at: root.appending(path: ".hidden"), withIntermediateDirectories: true)
        try files.createDirectory(at: root.appending(path: "Bundle.musiclibrary"), withIntermediateDirectories: true)
        for name in ["10 Shopping.mp3", "2 Station.m4a", "1 Greetings.MP3", "あいさつ.wav", "notes.txt", ".secret.mp3"] {
            try Data(count: 4).write(to: root.appending(path: name))
        }
        let contents = try FolderListing.contents(of: root)
        #expect(contents.folders.map(\.lastPathComponent).prefix(2) == ["Lesson 2", "Lesson 10"])
        #expect(!contents.folders.contains { $0.lastPathComponent == ".hidden" })
        #expect(contents.files.map(\.fileName) == ["1 Greetings.MP3", "2 Station.m4a", "10 Shopping.mp3", "あいさつ.wav"])
        #expect(contents.files.map(\.name) == ["1 Greetings", "2 Station", "10 Shopping", "あいさつ"], "names without extensions")
        #expect(contents.files.allSatisfy { $0.size == 4 })
        #expect(FolderListing.audioFileCount(in: root) == 4)
    }

    @Test func aMissingFolderThrows() {
        #expect(throws: (any Error).self) { try FolderListing.contents(of: URL(fileURLWithPath: "/nowhere-\(UUID().uuidString)")) }
    }
}
