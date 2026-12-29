import Foundation
import Testing
@testable import PlayerCore

@Suite("FolderListing")
struct FolderListingTests {
    private func makeTree(_ paths: [String], in root: URL) throws {
        for path in paths {
            let url = root.appending(path: path)
            if path.hasSuffix("/") {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(count: 4).write(to: url)
            }
        }
    }

    /// Finder's order walked depth-first, files and folders sorted together at each level (§1.3): loose files before
    /// the folders they sort before, "2" before "10", Japanese and decomposed (NFD) names, any depth.
    @Test func everythingBelowInFindersOrderDepthFirst() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let decomposed = "ざっし.mp3".decomposedStringWithCanonicalMapping // as some drives store names
        try makeTree([
            "Lesson 10/01 Review.mp3", "Lesson 2/01 Numbers.m4a", "00 Introduction.mp3", "Lesson 1/02 Station.mp3",
            "Lesson 1/01 Greetings.MP3", "Lesson 1/Extra/01 Bonus.wav", "Lesson 1/Extra/Deeper/01 Deep.aiff",
            "Lesson 1/notes.txt", "Empty/", "Empty/readme.txt", "あいさつ/\(decomposed)", "あいさつ/かいもの.flac",
        ], in: folder.url)
        let scan = FolderListing.scan(folder.url)
        #expect(scan.tracks.map { "\($0.folderURL.lastPathComponent)/\($0.name)" } == [
            "\(folder.url.lastPathComponent)/00 Introduction",
            "Lesson 1/01 Greetings", "Lesson 1/02 Station", "Extra/01 Bonus", "Deeper/01 Deep",
            "Lesson 2/01 Numbers", "Lesson 10/01 Review",
            "あいさつ/かいもの", "あいさつ/ざっし",
        ])
        #expect(scan.trackCount == 9)
        #expect(scan.folders.map(\.name) == ["Lesson 1", "Lesson 2", "Lesson 10", "あいさつ"], "no empty folders")
        let lesson1 = try #require(scan.folder(at: folder.url.appending(path: "Lesson 1").libraryPath))
        #expect(lesson1.tracks.map(\.name) == ["01 Greetings", "02 Station", "01 Bonus", "01 Deep"], "a subfolder's own slice")
        #expect(lesson1.folders.map(\.name) == ["Extra"])
        #expect(scan.folder(at: folder.url.appending(path: "Lesson 1/Extra/Deeper").libraryPath)?.trackCount == 1)
    }

    @Test func hiddenItemsPackagesAndOtherFilesAreLeftOut() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try makeTree([
            "Visible.mp3", ".secret.mp3", ".hidden/inside.mp3", "Player.app/Contents/sound.mp3",
            "Music.musiclibrary/track.mp3", "cover.jpg",
        ], in: folder.url)
        let scan = FolderListing.scan(folder.url)
        #expect(scan.tracks.map(\.fileName) == ["Visible.mp3"])
        #expect(scan.folders.isEmpty)
    }

    /// A symbolic link back up the tree isn't followed, so there's no cycle; a subfolder the app can't read is skipped.
    @Test func symlinkCyclesAndUnreadableSubfolders() throws {
        let folder = try TemporaryFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.appending(path: "Locked").path)
            folder.remove()
        }
        try makeTree(["A/01.mp3", "Locked/secret.mp3", "B.mp3"], in: folder.url)
        try FileManager.default.createSymbolicLink(at: folder.url.appending(path: "A/Back"), withDestinationURL: folder.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.url.appending(path: "Locked").path)
        let scan = FolderListing.scan(folder.url)
        #expect(scan.tracks.map(\.fileName) == ["01.mp3", "B.mp3"])
    }

    /// The list fills in as files are found, in list order; a cancelled scan stops early.
    @Test func progressComesInListOrderAndCancellingStops() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try makeTree((1...30).map { "Unit \($0 / 10)/\($0).mp3" }, in: folder.url)
        let reports = await Task.detached {
            var reports: [[String]] = []
            _ = FolderListing.scan(folder.url, progressEvery: 10) { reports.append($0.map(\.name)) }
            return reports
        }.value
        #expect(reports.map(\.count) == [10, 20, 30])
        #expect(reports[0] == Array(reports[2].prefix(10)), "each report extends the one before")
        let cancelled = Task.detached { () -> Int in
            withUnsafeCurrentTask { $0?.cancel() }
            return FolderListing.scan(folder.url).trackCount
        }
        #expect(await cancelled.value == 0)
    }

    /// Opt-in (`SMP_PERF=1`, §8): 1,000 files in 100 folders within 100 ms, warm; 10,000 within 1 s.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMP_PERF"] == "1"), arguments: [(1_000, 100), (10_000, 1_000)])
    func scanningBudgets(files: Int, milliseconds: Int) throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try makeTree((1...files).map { "Unit \($0 % 100)/Lesson \($0).mp3" }, in: folder.url)
        _ = FolderListing.scan(folder.url) // warm
        let clock = ContinuousClock()
        var count = 0
        let elapsed = clock.measure { count = FolderListing.scan(folder.url).trackCount }
        #expect(count == files)
        #expect(elapsed < .milliseconds(milliseconds), "\(elapsed)")
    }
}
