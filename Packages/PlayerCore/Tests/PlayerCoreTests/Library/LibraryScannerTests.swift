import CoreServices
import Foundation
import Synchronization
import Testing
@testable import PlayerCore

@Suite("LibraryScanner", .enabled(if: Fixtures.isAvailable))
struct LibraryScannerTests {
    let scanner = LibraryScanner()

    // MARK: Full scans of the fixture library

    @Test func fullScanFindsEveryAudioFile() async throws {
        let result = try await scanner.scan(ScanRequest(roots: [Fixtures.root]))
        #expect(result.added.count == Fixtures.audioFileCount)
        #expect(result.updated.isEmpty)
        #expect(result.removed.isEmpty)
        #expect(result.unreadable.isEmpty)
        #expect(result.unchangedCount == 0)
        let names = Set(result.added.map(\.url.lastPathComponent))
        #expect(!names.contains("notes.txt"))
        #expect(!names.contains("cover.png"))
        #expect(Set(result.added.map(\.url.libraryPath)).count == Fixtures.audioFileCount)
        #expect(result.added.map(\.url.path) == result.added.map(\.url.path).sorted())

        let morning = try #require(result.added.first { $0.url.lastPathComponent == "01 Morning Light.mp3" })
        #expect(morning.metadata.title == "Morning Light")
        #expect(morning.stamp == FileStamp(contentsOf: Fixtures.mp3WithSyncedLyrics))
        // Untagged files are kept; the UI falls back to the file name.
        let wav = try #require(result.added.first { $0.url.lastPathComponent == "voice memo 2024-03-02.wav" })
        #expect(wav.metadata.title == nil)
    }

    @Test func ignoredFolderIsExcluded() async throws {
        let request = ScanRequest(roots: [Fixtures.root], ignoredFolders: [Fixtures.url("Unsorted")])
        let result = try await scanner.scan(request)
        #expect(result.added.count == Fixtures.audioFileCount - 2)
        #expect(!result.added.contains { $0.url.libraryPath.contains("/Unsorted/") })
    }

    @Test func rescanOfUnchangedFilesIsStable() async throws {
        let request = ScanRequest(roots: [Fixtures.url("Classical/Études")])
        let first = try await scanner.scan(request)
        #expect(first.added.map(\.metadata.title) == ["Étude No. 1 in C", "Étude No. 2 in E"])

        var again = request
        again.knownFiles = first.knownFiles()
        let second = try await scanner.scan(again)
        #expect(!second.hasChanges)
        #expect(second.added.isEmpty && second.updated.isEmpty && second.removed.isEmpty)
        #expect(second.unchangedCount == 2)
    }

    @Test func minimumDurationFiltersShortFiles() async throws {
        let result = try await scanner.scan(ScanRequest(roots: [Fixtures.url("Unsorted")], minimumDuration: 28))
        // untitled jam.mp3 is 27 s, voice memo.wav 30 s.
        #expect(result.added.map(\.url.lastPathComponent) == ["voice memo 2024-03-02.wav"])
        #expect(result.unreadable.isEmpty)
    }

    @Test func progressIsReported() async throws {
        let events = Events()
        let result = try await scanner.scan(ScanRequest(roots: [Fixtures.url("Glass Harbor")])) { events.append($0) }
        let all = events.all
        #expect(all.first?.phase == .discovering)
        let last = try #require(all.last)
        #expect(last.phase == .reading)
        #expect(last.filesFound == 4)
        #expect(last.filesToRead == 4)
        #expect(last.filesRead == 4)
        #expect(last.fractionCompleted == 1)
        #expect(result.added.count == 4)
    }

    @Test func cancellationThrows() async throws {
        let scanner = scanner
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await scanner.scan(ScanRequest(roots: [Fixtures.root]))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    // MARK: Incremental scans on a copy

    @Test func incrementalDiff() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let album = "Aurora Fields/Northern Lights (2019)"
        for name in ["01 Morning Light", "02 Polar Drift", "03 Glacier Song", "04 Snowfield"] {
            try folder.copyFixture("\(album)/\(name).mp3", to: "Aurora/\(name).mp3")
        }
        let request = ScanRequest(roots: [folder.url])
        let first = try await scanner.scan(request)
        #expect(first.added.count == 4)

        // Touch one, delete one, add one, add a non-audio file.
        let touched = folder.url.appending(path: "Aurora/02 Polar Drift.mp3")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: touched.path)
        try FileManager.default.removeItem(at: folder.url.appending(path: "Aurora/03 Glacier Song.mp3"))
        try folder.copyFixture("\(album)/05 Long Night.mp3", to: "Aurora/05 Long Night.mp3")
        try folder.write("hello", to: "Aurora/readme.txt")

        var again = request
        again.knownFiles = first.knownFiles()
        let second = try await scanner.scan(again)
        #expect(second.added.map(\.url.lastPathComponent) == ["05 Long Night.mp3"])
        #expect(second.updated.map(\.url.lastPathComponent) == ["02 Polar Drift.mp3"])
        #expect(second.updated.first?.metadata.title == "Polar Drift")
        #expect(second.removed == [folder.url.appending(path: "Aurora/03 Glacier Song.mp3").libraryPath])
        #expect(second.unchangedCount == 2)

        // Applying the diff and rescanning yields no changes.
        again.knownFiles = second.knownFiles(merging: again.knownFiles)
        #expect(!(try await scanner.scan(again).hasChanges))
    }

    @Test func movedFileKeepsItsFileID() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let original = try folder.copyFixture("Unsorted/untitled jam.mp3", to: "jam.mp3")
        let first = try await scanner.scan(ScanRequest(roots: [folder.url]))
        let firstID = try #require(first.added.first?.fileID)

        let renamed = folder.url.appending(path: "Jams/Renamed Jam.mp3")
        try FileManager.default.createDirectory(at: renamed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: original, to: renamed)

        // The move shows up as removed + added with the same file identity; the database pairs them.
        let moved = try await scanner.scan(ScanRequest(roots: [folder.url], knownFiles: first.knownFiles()))
        #expect(moved.removed == [original.libraryPath])
        #expect(moved.excluded.isEmpty)
        #expect(moved.added.map(\.url.libraryPath) == [renamed.libraryPath])
        #expect(moved.added.first?.fileID == firstID)
    }

    @Test func emptyFilesAreSkipped() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.write("", to: "empty.mp3")
        let result = try await scanner.scan(ScanRequest(roots: [folder.url]))
        #expect(result.added.isEmpty)
        #expect(result.unreadable.isEmpty)
    }

    /// A new file whose tags can't be read is listed anyway, flagged, under its file name (Android, deep pass SO-5).
    @Test func unreadableNewFilesAreListedFlagged() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "good.mp3")
        let broken = try folder.write(String(repeating: "not audio ", count: 500), to: "broken.mp3")
        let result = try await scanner.scan(ScanRequest(roots: [folder.url]))
        #expect(result.added.map(\.url.lastPathComponent) == ["broken.mp3", "good.mp3"])
        #expect(result.added.map(\.isUnreadable) == [true, false])
        #expect(result.added[0].metadata == TrackMetadata(), "no tags, no duration")
        #expect(result.unreadable.isEmpty)

        // A known file that becomes unreadable keeps its library entry, unflagged (it may be being rewritten).
        var request = ScanRequest(roots: [folder.url], knownFiles: result.knownFiles())
        request.knownFiles[broken.libraryPath] = FileStamp(size: 1, modifiedAt: .distantPast)
        let again = try await scanner.scan(request)
        #expect(again.removed.isEmpty)
        #expect(again.added.isEmpty && again.updated.isEmpty)
        #expect(again.unreadable.map(\.libraryPath) == [broken.libraryPath])
    }

    /// An unreadable file is read again by every scan, though it didn't change, until its tags can be read.
    @Test func unreadableFilesAreReadAgainUntilTheyCanBe() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let busy = try folder.write(String(repeating: "x", count: 100), to: "busy.mp3")
        let readable = Mutex(false)
        let scanner = LibraryScanner { url in
            guard readable.withLock({ $0 }) else { throw CocoaError(.fileReadCorruptFile) }
            return TrackMetadata(title: "Busy", duration: 30)
        }
        let first = try await scanner.scan(ScanRequest(roots: [folder.url]))
        #expect(first.added.map(\.isUnreadable) == [true])
        let request = ScanRequest(roots: [folder.url], knownFiles: first.knownFiles(), unreadableFiles: [busy.libraryPath])
        let stillUnreadable = try await scanner.scan(request)
        #expect(!stillUnreadable.hasChanges, "failing again changes nothing")
        #expect(stillUnreadable.unreadable.map(\.libraryPath) == [busy.libraryPath])
        readable.withLock { $0 = true }
        let read = try await scanner.scan(request)
        #expect(read.updated.map(\.metadata.title) == ["Busy"])
        #expect(read.updated.map(\.isUnreadable) == [false])
        // Without the flag, an unchanged file isn't read.
        #expect(try await scanner.scan(ScanRequest(roots: [folder.url], knownFiles: first.knownFiles())).unchangedCount == 1)
    }

    @Test func hiddenFilesAndFoldersAreSkipped() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "visible.mp3")
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: ".hidden.mp3")
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: ".secret/inside.mp3")
        let result = try await scanner.scan(ScanRequest(roots: [folder.url]))
        #expect(result.added.map(\.url.lastPathComponent) == ["visible.mp3"])
    }

    /// An Apple Music library package (`~/Music/Music/Music Library.musiclibrary`) is never walked or scanned, not
    /// even by a scan of paths inside it: macOS asks for the Apple Music permission when an app touches it.
    @Test func appleMusicLibraryPackagesAreSkipped() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "Music/kept.mp3")
        let inside = try folder.copyFixture("Unsorted/untitled jam.mp3", to: "Music/Music Library.musiclibrary/inside.mp3")
        let full = try await scanner.scan(ScanRequest(roots: [folder.url]))
        #expect(full.added.map(\.url.lastPathComponent) == ["kept.mp3"])
        let scoped = try await scanner.scan(ScanRequest(roots: [folder.url], paths: [inside, inside.deletingLastPathComponent()]))
        #expect(scoped.added.isEmpty)
        #expect(LibraryFileFinder.isInsideAppleMusicLibrary("/Users/u/Music/Music/Music Library.musiclibrary"))
        #expect(LibraryFileFinder.isInsideAppleMusicLibrary("/Users/u/Music/Old.MusicLibrary/Media/a.m4a"))
        #expect(!LibraryFileFinder.isInsideAppleMusicLibrary("/Users/u/Music/musiclibrary fans/a.mp3"))
    }

    @Test func ignoredFoldersMatchWholeComponents() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "Rock/a.mp3")
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "Rockabilly/b.mp3")
        let first = try await scanner.scan(ScanRequest(roots: [folder.url]))
        #expect(first.added.count == 2)

        let request = ScanRequest(
            roots: [folder.url], ignoredFolders: [folder.url.appending(path: "Rock")], knownFiles: first.knownFiles()
        )
        let result = try await scanner.scan(request)
        #expect(result.excluded == [folder.url.appending(path: "Rock/a.mp3").libraryPath])
        #expect(result.removed.isEmpty)
        #expect(result.unchangedCount == 1)
    }

    @Test func onlyExplicitChoicesExcludeKnownFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let jam = try folder.copyFixture("Unsorted/untitled jam.mp3", to: "jam.mp3")
        let wav = try folder.copyFixture("Unsorted/voice memo 2024-03-02.wav", to: "memo.wav")
        let gone = folder.url.appending(path: "deleted.mp3").libraryPath
        let elsewhere = "/Volumes/Elsewhere/song.mp3"
        let stale = FileStamp(size: 1, modifiedAt: .distantPast)
        var known = [jam.libraryPath: stale, wav.libraryPath: try #require(FileStamp(contentsOf: wav)), gone: stale, elsewhere: stale]

        // jam.mp3 (27 s) changed and reads reliably as shorter than the minimum: it's updated, never excluded (filters
        // hide, never delete; the library hides it). memo.wav is no longer a supported type; deleted.mp3 is gone;
        // song.mp3 is outside every root and must be left alone (C1).
        var request = ScanRequest(roots: [folder.url], knownFiles: known, minimumDuration: 28, extensions: ["mp3"])
        let result = try await scanner.scan(request)
        #expect(result.excluded == [wav.libraryPath])
        #expect(result.removed == [gone])
        #expect(result.updated.map(\.url.lastPathComponent) == ["jam.mp3"])
        #expect(result.unchangedCount == 1) // the file outside the roots
        known[jam.libraryPath] = try #require(FileStamp(contentsOf: jam))

        known[elsewhere] = nil
        request = ScanRequest(roots: [folder.url], knownFiles: known, minimumDuration: 1)
        let again = try await scanner.scan(request)
        #expect(again.updated.isEmpty) // unchanged since the update
        #expect(again.unchangedCount == 2)
    }

    @Test func knownFilesInTransientStatesAreKept() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let emptied = try folder.write("", to: "being rewritten.mp3")
        let renamedToFolder = folder.url.appending(path: "now a folder.mp3")
        try FileManager.default.createDirectory(at: renamedToFolder, withIntermediateDirectories: true)
        let stamp = FileStamp(size: 1_000, modifiedAt: .distantPast)
        let request = ScanRequest(roots: [folder.url], knownFiles: [emptied.libraryPath: stamp, renamedToFolder.libraryPath: stamp])
        let result = try await scanner.scan(request)
        #expect(result.excluded.isEmpty) // H1: never excluded for being empty right now
        #expect(result.removed.isEmpty)
        #expect(result.unchangedCount == 2)
    }

    @Test func rootBehindSymlinkReportsPathsUnderTheGivenRoot() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "Real/Keep/a.mp3")
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "Real/Skip/b.mp3")
        let link = folder.url.appending(path: "Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.url.appending(path: "Real"))

        let request = ScanRequest(roots: [link], ignoredFolders: [link.appending(path: "Skip")])
        let result = try await scanner.scan(request)
        #expect(result.added.map(\.url.libraryPath) == [link.appending(path: "Keep/a.mp3").libraryPath])

        var again = request
        again.knownFiles = result.knownFiles()
        again.paths = [link.appending(path: "Keep")]
        let scoped = try await scanner.scan(again)
        #expect(!scoped.hasChanges)
        #expect(scoped.unchangedCount == 1)
    }

    @Test func unavailableRootKeepsItsFiles() async throws {
        let missingRoot = URL(fileURLWithPath: "/Volumes/Unplugged Drive \(UUID().uuidString)/Music")
        let known = [missingRoot.appending(path: "a.mp3").libraryPath: FileStamp(size: 1, modifiedAt: .now)]
        let result = try await scanner.scan(ScanRequest(roots: [missingRoot], knownFiles: known))
        #expect(result.unavailableRoots == [missingRoot])
        #expect(!result.hasChanges)
    }

    // MARK: Scoped scans (paths from FolderWatcher)

    @Test func scopedScanOnlyTouchesGivenPaths() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let a = try folder.copyFixture("Unsorted/untitled jam.mp3", to: "A/a.mp3")
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "B/b.mp3")
        let first = try await scanner.scan(ScanRequest(roots: [folder.url]))
        #expect(first.added.count == 2)

        // b.mp3 is deleted but not in scope: not reported. a.mp3 deleted and in scope: removed.
        try FileManager.default.removeItem(at: folder.url.appending(path: "B"))
        try FileManager.default.removeItem(at: a)
        let c = try folder.copyFixture("Unsorted/voice memo 2024-03-02.wav", to: "A/c.wav")
        let outside = URL(fileURLWithPath: "/tmp/not-in-library.mp3")
        let request = ScanRequest(roots: [folder.url], knownFiles: first.knownFiles(), paths: [a, c, outside])
        let result = try await scanner.scan(request)
        #expect(result.added.map(\.url.libraryPath) == [c.libraryPath])
        #expect(result.removed == [a.libraryPath])
        #expect(result.unchangedCount == 0)

        // A folder path rescans its subtree.
        let folderScope = ScanRequest(roots: [folder.url], knownFiles: first.knownFiles(), paths: [folder.url.appending(path: "B")])
        let removedB = try await scanner.scan(folderScope)
        #expect(removedB.removed == [folder.url.appending(path: "B/b.mp3").libraryPath])
        #expect(removedB.added.isEmpty)
    }
}

/// Collects progress events from the scanner's callback.
private final class Events: Sendable {
    private let events = Mutex<[ScanProgress]>([])
    func append(_ event: ScanProgress) { events.withLock { $0.append(event) } }
    var all: [ScanProgress] { events.withLock { $0 } }
}

@Suite("LibraryScanner classification")
struct LibraryScannerClassificationTests {
    private func file(duration: TimeInterval, stamp: FileStamp = FileStamp(size: 10, modifiedAt: Date(timeIntervalSince1970: 100))) -> ScannedFile {
        ScannedFile(url: URL(fileURLWithPath: "/M/a.mp3"), stamp: stamp, metadata: TrackMetadata(duration: duration))
    }

    @Test func newFiles() {
        #expect(LibraryScanner.classify(file(duration: 5), isNew: true, minimumDuration: 10) == .skip)
        #expect(LibraryScanner.classify(file(duration: 0), isNew: true, minimumDuration: 10) == .add) // unknown is kept (Android)
        #expect(LibraryScanner.classify(file(duration: 30), isNew: true, minimumDuration: 10) == .add)
    }

    @Test func knownFilesNeedAReliableReading() {
        let read = file(duration: 5)
        let stable: (URL) -> FileStamp? = { _ in read.stamp }
        let changing: (URL) -> FileStamp? = { _ in FileStamp(size: 11, modifiedAt: Date(timeIntervalSince1970: 101)) }
        #expect(LibraryScanner.classify(read, isNew: false, minimumDuration: 10, currentStamp: stable) == .update) // hidden, not deleted
        #expect(LibraryScanner.classify(read, isNew: false, minimumDuration: 10, currentStamp: changing) == .transient)
        #expect(LibraryScanner.classify(read, isNew: false, minimumDuration: 10, currentStamp: { _ in nil }) == .transient)
        #expect(LibraryScanner.classify(file(duration: 0), isNew: false, minimumDuration: 10, currentStamp: stable) == .transient)
        #expect(LibraryScanner.classify(file(duration: 30), isNew: false, minimumDuration: 10, currentStamp: stable) == .update)
        #expect(LibraryScanner.classify(file(duration: 30), isNew: false, minimumDuration: 10, currentStamp: changing) == .transient)
    }

    /// The real stamp check, through a URL whose values the walk already fetched (and cached): a known file that
    /// another app rewrites while its tags are read is transient, so a half-written file's reading never replaces the
    /// track's metadata (its duration would then hide it).
    @Test func aFileRewrittenWhileReadIsTransientEvenThroughTheWalksURL() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = folder.url.appending(path: "song.mp3")
        try Data(count: 100).write(to: url)
        // Like the walk: the enumerator's URL with these values prefetched.
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        let walked = FileStamp(size: Int64(try #require(values.fileSize)), modifiedAt: try #require(values.contentModificationDate))
        try Data(count: 2_000).write(to: url) // rewritten meanwhile; a partial file read as 3 s long
        let read = ScannedFile(url: url, stamp: walked, metadata: TrackMetadata(duration: 3), fileID: nil)
        #expect(LibraryScanner.classify(read, isNew: false, minimumDuration: 10) == .transient)
        #expect(FileStamp(contentsOf: url)?.size == 2_000, "the stamp is read from disk, not the URL's cache")
    }

    @Test func dispositionOfKnownFilesTheWalkDidNotFind() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let root = folder.url.libraryPath
        let finder = LibraryFileFinder(ignoredPaths: [folder.url.appending(path: "Ignored").libraryPath], extensions: ["mp3"])
        let empty = try folder.write("", to: "empty.mp3")
        let text = try folder.write("x", to: "notes.txt")
        func disposition(_ path: String) -> LibraryScanner.Disposition {
            LibraryScanner.disposition(ofMissing: path, availableRoots: [root], finder: finder)
        }
        #expect(disposition("/Elsewhere/a.mp3") == .keep) // C1
        #expect(disposition(empty.libraryPath) == .keep) // H1
        #expect(disposition(text.libraryPath) == .excluded)
        #expect(disposition(root + "/Ignored/a.mp3") == .excluded)
        #expect(disposition(root + "/.hidden/a.mp3") == .excluded)
        #expect(disposition(root + "/deleted.mp3") == .removed)
    }
}

@Suite("Scan scoping")
struct ScanScopingTests {
    @Test func pathSetCoversMembersAndDescendantsOnly() {
        let set = PathSet(["/Music/Rock", "/Music/Jazz/Live"])
        #expect(set.covers("/Music/Rock"))
        #expect(set.covers("/Music/Rock/Album/01.mp3"))
        #expect(set.covers("/Music/Jazz/Live/x.flac"))
        #expect(!set.covers("/Music/Rockabilly/a.mp3")) // component-wise
        #expect(!set.covers("/Music/Jazz/Studio/a.mp3"))
        #expect(!set.covers("/Music"))
        #expect(PathSet(["/"]).covers("/anything/at/all"))
        #expect(!PathSet([]).covers("/a"))
    }

    @Test func isWithinComparesWholeComponents() {
        #expect("/Music/Rock/a.mp3".isWithin(libraryPath: "/Music/Rock"))
        #expect("/Music/Rock".isWithin(libraryPath: "/Music/Rock"))
        #expect(!"/Music/Rockabilly".isWithin(libraryPath: "/Music/Rock"))
        #expect("/Music/Été/a.mp3".isWithin(libraryPath: "/Music/Été"))
        #expect("/x".isWithin(libraryPath: "/"))
    }

    @Test func scopedScanOfManyPathsIsLinear() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let root = folder.url
        // 5,000 watcher paths (mostly deleted files) and 20,000 known files: quadratic scoping took minutes.
        let paths = (0..<5_000).map { root.appending(path: "Artist \($0 % 50)/Album \($0 % 500)/\($0).mp3") }
        var known: [String: FileStamp] = [:]
        for n in 0..<20_000 {
            known[root.appending(path: "Artist \(n % 50)/Album \(n % 500)/\(n).mp3").libraryPath] = FileStamp(size: 1, modifiedAt: .distantPast)
        }
        let clock = ContinuousClock()
        var result = ScanResult()
        let elapsed = try await clock.measure {
            result = try await LibraryScanner().scan(ScanRequest(roots: [root], knownFiles: known, paths: paths))
        }
        #expect(result.removed.count == 5_000) // exactly the scoped ones; the other 15,000 are out of scope
        // Quadratic scoping took minutes. Shared 3-core CI runners run this beside the rest of the suite (6.9 s seen),
        // so CI gets a bound that still catches that, not a speed target.
        #expect(elapsed < (TestEnvironment.isCI ? .seconds(30) : .seconds(5)), "scoped scan took \(elapsed)")
    }

    @Test(.enabled(if: Fixtures.isAvailable))
    func filesInsidePackagesAreSkippedByScopedScansToo() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.copyFixture("Unsorted/untitled jam.mp3", to: "visible.mp3")
        let packaged = try folder.copyFixture("Unsorted/untitled jam.mp3", to: "Tool.app/Contents/Resources/inside.mp3")
        let full = try await LibraryScanner().scan(ScanRequest(roots: [folder.url]))
        #expect(full.added.map(\.url.lastPathComponent) == ["visible.mp3"])
        let scoped = try await LibraryScanner().scan(ScanRequest(
            roots: [folder.url], paths: [packaged, folder.url.appending(path: "Tool.app")]
        ))
        #expect(scoped.added.isEmpty)
    }
}

@Suite("Scanner read timeout and watcher events")
struct ScannerTimeoutAndWatcherEventTests {
    @Test func slowReadsTimeOutAndAreListedUnreadable() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let slow = try folder.write(String(repeating: "x", count: 100), to: "stuck.mp3")
        try folder.write(String(repeating: "x", count: 100), to: "fine.mp3")
        let scanner = LibraryScanner(readTimeout: .milliseconds(200)) { url in
            if url.lastPathComponent == "stuck.mp3" {
                // Simulates a hung volume that ignores cancellation: it never returns. It suspends rather than
                // looping on Task.sleep, which throws at once after cancellation and so spun forever on a
                // cooperative thread (that starved the 3-core CI runners' thread pool and hung the whole suite).
                await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
            }
            return TrackMetadata(title: "Fine", duration: 30)
        }
        let clock = ContinuousClock()
        var result = ScanResult()
        let elapsed = try await clock.measure { result = try await scanner.scan(ScanRequest(roots: [folder.url])) }
        #expect(result.added.map(\.url.lastPathComponent) == ["fine.mp3", "stuck.mp3"])
        #expect(result.added.last?.url.libraryPath == slow.libraryPath)
        #expect(result.added.map(\.isUnreadable) == [false, true], "listed, flagged unreadable")
        // Finishing at all proves the timeout (the stuck read never returns); the bound checks it's the 200 ms one.
        // On a one-thread pool the scan queues behind every other test, and busy CI runners took 6.2 s, so only
        // generous bounds apply there.
        #expect(elapsed < (TestEnvironment.isStrictPool ? .seconds(60) : TestEnvironment.isCI ? .seconds(30) : .seconds(5)))
    }

    @Test func readsReturnTheirResult() async {
        let metadata = await LibraryScanner.read(URL(fileURLWithPath: "/a.mp3"), with: { _ in TrackMetadata(title: "A") }, timeout: .seconds(5))
        #expect(metadata?.title == "A")
        let failed = await LibraryScanner.read(URL(fileURLWithPath: "/a.mp3"), with: { _ in throw CancellationError() }, timeout: .seconds(5))
        #expect(failed == nil)
    }

    @Test func watcherEventMapping() {
        let roots = [WatchedRoot(url: URL(fileURLWithPath: "/Music"), realPath: "/private/Music"),
                     WatchedRoot(url: URL(fileURLWithPath: "/Volumes/Drive/Songs"), realPath: "/Volumes/Drive/Songs")]
        let file = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile)
        func urls(_ path: String, _ flags: FSEventStreamEventFlags) -> [String] {
            FolderWatcher.changedURLs(path: path, flags: flags, roots: roots, extensions: ["mp3"]).map(\.path)
        }
        #expect(urls("/private/Music/A/x.mp3", file) == ["/Music/A/x.mp3"])
        #expect(urls("/private/Music/A/x.txt", file).isEmpty)
        #expect(urls("/private/Music/.hidden/x.mp3", file).isEmpty)
        #expect(urls("/Elsewhere/x.mp3", file).isEmpty)
        // FSEvents lost events: rescan the subtree, or every root when the path is above them.
        let mustScan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
        #expect(urls("/private/Music/A", mustScan) == ["/Music/A"])
        #expect(Set(urls("/", mustScan | FSEventStreamEventFlags(kFSEventStreamEventFlagUserDropped))) == ["/Music", "/Volumes/Drive/Songs"])
        // A volume (un)mounted above a root: rescan that root only.
        #expect(urls("/Volumes/Drive", FSEventStreamEventFlags(kFSEventStreamEventFlagUnmount)) == ["/Volumes/Drive/Songs"])
        #expect(urls("/Volumes/Other", FSEventStreamEventFlags(kFSEventStreamEventFlagMount)).isEmpty)
        #expect(urls("/private/Music", FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)) == ["/Music"])
        // Music.app's own writes inside its library package never start a scan (Apple Music privacy prompt).
        #expect(urls("/private/Music/Music/Music Library.musiclibrary/Library.musicdb", file).isEmpty)
        #expect(urls("/private/Music/Music/Music Library.musiclibrary", 0).isEmpty)
        #expect(urls("/private/Music/Music/Music Library.musiclibrary/x.mp3", file).isEmpty)
    }
}
