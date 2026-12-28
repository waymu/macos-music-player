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

    /// Opt-in (`SMP_PERF=1`): 1,000 files are listed in under 100 ms (§8; the app lists off the main actor).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMP_PERF"] == "1"))
    func aThousandFilesAreListedInUnder100Milliseconds() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        for index in 1...1_000 { try Data(count: 1).write(to: folder.url.appending(path: "Lesson \(index).mp3")) }
        let clock = ContinuousClock()
        var contents = FolderContents()
        let elapsed = try clock.measure { contents = try FolderListing.contents(of: folder.url) }
        #expect(contents.files.count == 1_000)
        #expect(contents.files.last?.name == "Lesson 1000")
        #expect(elapsed < .milliseconds(100), "\(elapsed)")
    }

    @Test func aMissingFolderThrows() {
        #expect(throws: (any Error).self) { try FolderListing.contents(of: URL(fileURLWithPath: "/nowhere-\(UUID().uuidString)")) }
    }
}
