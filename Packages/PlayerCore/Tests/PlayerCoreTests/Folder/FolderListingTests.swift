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
        #expect(scan.tracks.map { "\($0.folderName)/\($0.name)" } == [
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

    /// Decision 48: the tree keeps a name and size per file, and a folder's Tracks are made only when its list is asked
    /// for (the shown list, the queue). A Track made from a path is the one made from a URL: id, URL, names, folder.
    @Test func listsAreMadeOnDemandAndTracksFromPathsMatchTracksFromURLs() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let decomposed = "ざっし.mp3".decomposedStringWithCanonicalMapping
        try makeTree(["01 Intro.mp3", "Lesson 1/02 Station.m4a", "かいもの/\(decomposed)", "a.b c/x.flac"], in: folder.url)
        let scan = FolderListing.scan(folder.url)
        for entry in scan.entries {
            if case let .file(name, size, libraryName) = entry { #expect(name == "01 Intro.mp3" && size == 4 && libraryName == nil) }
        }
        let fromURLs = try FileManager.default.subpathsOfDirectory(atPath: folder.url.path).filter { FolderListing.isAudio(name: URL(fileURLWithPath: $0).lastPathComponent) }
            .map { Track(url: folder.url.appending(path: $0), size: 4) }
        #expect(Set(scan.tracks) == Set(fromURLs), "the same tracks as made from URLs")
        for track in scan.tracks {
            let old = Track(url: track.url, size: track.size)
            #expect(track == old && track.id == track.url.libraryPath)
            #expect(track.name == track.url.deletingPathExtension().lastPathComponent && track.fileName == track.url.lastPathComponent)
            #expect(track.folderPath == track.url.deletingLastPathComponent().libraryPath)
            #expect(track.folderName == track.url.deletingLastPathComponent().lastPathComponent)
        }
        let nfd = try #require(scan.tracks.first { $0.fileName == decomposed })
        #expect(nfd.id.utf8.elementsEqual(nfd.id.precomposedStringWithCanonicalMapping.utf8), "the id is NFC")
        #expect(nfd.path.utf8.elementsEqual(folder.url.appending(path: "かいもの/\(decomposed)").standardizedFileURL.path.utf8), "the disk spelling kept")
        #expect(FileManager.default.fileExists(atPath: nfd.url.path))
        #expect(Track(path: "/").id == "/" && Track(path: "/a.mp3").folderPath == "/" && Track(path: "/f/a.mp3").folderName == "f")
    }

    /// Hidden items (dot names and Finder-hidden ones), packages and bundles, node_modules and other files are left out.
    @Test func hiddenItemsPackagesAndOtherFilesAreLeftOut() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try makeTree([
            "Visible.mp3", ".secret.mp3", ".hidden/inside.mp3", "Player.app/Contents/sound.mp3",
            "Music.musiclibrary/track.mp3", "Photos.photoslibrary/originals/a.m4a", "Tool.xcodeproj/sound.wav",
            "Song.logicx/Audio Files/take.wav", "Kit.framework/Resources/click.aiff", "site/node_modules/pkg/ding.mp3",
            "Finder Hidden/inside.mp3", "Unit 1.5/finder-hidden.mp3", "Unit 1.5/shown.mp3", "cover.jpg",
        ], in: folder.url)
        for path in ["Finder Hidden", "Unit 1.5/finder-hidden.mp3"] { try hide(folder.url.appending(path: path)) }
        let scan = FolderListing.scan(folder.url)
        #expect(scan.tracks.map(\.fileName) == ["shown.mp3", "Visible.mp3"])
        #expect(scan.folders.map(\.name) == ["Unit 1.5"])
    }

    /// The saved read (§6): the list comes back as it was, and the next read re-reads only the folders whose date
    /// changed, so what was added, removed or renamed while the app was closed shows up, and so do new sizes. A damaged,
    /// missing or other version's cache only means a full read.
    @Test func theCacheKeepsTheListAndTheNextReadFindsWhatChanged() throws {
        let folder = try TemporaryFolder(), caches = try TemporaryFolder()
        defer { folder.remove(); caches.remove() }
        let cache = caches.url.appending(path: "listing")
        try makeTree([
            "Lesson 1/01 Greetings.mp3", "Lesson 1/02 Station.mp3", "Lesson 2/01 Numbers.mp3", "Deep/A/B/01 Deep.mp3",
            "Unchanged/01 Same.mp3", "Was Hidden/01 Found.mp3", "notes.txt",
        ], in: folder.url)
        try hide(folder.url.appending(path: "Was Hidden"))
        try backdate(folder.url) // folders changed just before a read are read again anyway (see `Walk.recent`)
        #expect(FolderListing.cachedScan(of: folder.url, in: cache) == nil, "no cache yet")
        let first = FolderListing.scan(folder.url, cache: cache)
        #expect(first.trackCount == 5)
        #expect(FolderListing.cachedScan(of: folder.url, in: cache) == first, "the list as it was: paths, sizes and order")

        // While the app is closed: one added, one removed, a file and a folder renamed, one rewritten in place (its folder
        // keeps its date), one shown in Finder; and one slipped into a folder whose date is put back, to show that a
        // folder with its saved date isn't read again.
        try makeTree(["Lesson 2/02 Shopping.mp3"], in: folder.url)
        try FileManager.default.removeItem(at: folder.url.appending(path: "Lesson 1/02 Station.mp3"))
        try FileManager.default.moveItem(at: folder.url.appending(path: "Lesson 2/01 Numbers.mp3"), to: folder.url.appending(path: "Lesson 2/01 Counting.mp3"))
        try FileManager.default.moveItem(at: folder.url.appending(path: "Deep/A"), to: folder.url.appending(path: "Deep/Z"))
        try Data(count: 400).write(to: folder.url.appending(path: "Unchanged/01 Same.mp3"))
        var shown = URLResourceValues()
        shown.isHidden = false
        var wasHidden = folder.url.appending(path: "Was Hidden")
        try wasHidden.setResourceValues(shown)
        let unchanged = folder.url.appending(path: "Unchanged").path
        let date = try #require(FileManager.default.attributesOfItem(atPath: unchanged)[.modificationDate] as? Date)
        try makeTree(["Unchanged/02 Unseen.mp3"], in: folder.url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: unchanged)

        let second = FolderListing.scan(folder.url, cache: cache)
        let paths = { (scan: ScannedFolder) in scan.tracks.map { String($0.id.dropFirst(folder.url.libraryPath.count + 1)) } }
        #expect(paths(second) == [
            "Deep/Z/B/01 Deep.mp3", "Lesson 1/01 Greetings.mp3", "Lesson 2/01 Counting.mp3", "Lesson 2/02 Shopping.mp3",
            "Unchanged/01 Same.mp3", "Was Hidden/01 Found.mp3",
        ])
        #expect(second.tracks.first { $0.name == "01 Same" }?.size == 400, "sizes are read again")
        #expect(FolderListing.cachedScan(of: folder.url, in: cache) == second, "saved again")
        #expect(second == FolderListing.scan(folder.url, cache: cache), "an unchanged folder reads the same")
        #expect(FolderListing.scan(folder.url, cache: cache, previous: first) == second, "the last read only stands for an unchanged folder")
        #expect(FolderListing.scan(folder.url, cache: cache, previous: second) == second)

        // Damaged: one byte of the items changed. The list can't be shown, and the next read is a full one (it finds
        // the file the dated folder hid) and saves an intact cache.
        var data = try Data(contentsOf: cache)
        data[data.count - 3] ^= 0xFF
        try data.write(to: cache)
        #expect(FolderListing.cachedScan(of: folder.url, in: cache) == nil)
        #expect(paths(FolderListing.scan(folder.url, cache: cache)).contains("Unchanged/02 Unseen.mp3"))
        #expect(FolderListing.cachedScan(of: folder.url, in: cache) != nil)
        for damaged in [Data(), Data("ABLF".utf8), Data(count: 64), try Data(contentsOf: cache).prefix(40)] {
            try damaged.write(to: cache)
            #expect(FolderListing.cachedScan(of: folder.url, in: cache) == nil)
            #expect(FolderListing.scan(folder.url, cache: cache).trackCount == 7)
        }
    }

    private func hide(_ url: URL) throws {
        var values = URLResourceValues()
        values.isHidden = true
        var url = url
        try url.setResourceValues(values)
    }

    /// Dates every folder in `folder` a minute back.
    private func backdate(_ folder: URL) throws {
        let earlier = Date.now.addingTimeInterval(-60)
        let folders = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey])?.compactMap { $0 as? URL } ?? []
        for url in folders + [folder] where (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            try FileManager.default.setAttributes([.modificationDate: earlier], ofItemAtPath: url.path)
        }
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
