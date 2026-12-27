import DownloadCore
import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// The download sheet's flow with the offline fake engine (no network, no XPC).
@MainActor
@Suite("Download sheet")
struct DownloadSheetTests {
    private func makeApp(_ scenario: FakeDownloadEngine.Scenario) -> AppModel {
        var environment = LaunchEnvironment()
        environment.usesInMemoryDatabase = true
        environment.usesEphemeralDefaults = true
        environment.isHostingUnitTests = true
        environment.fakeDownloader = scenario.rawValue
        environment.libraryFolderOverride = FileManager.default.temporaryDirectory.appending(path: "smp-sheet-tests")
        return AppModel(environment: environment)
    }

    /// A writable destination (the library isn't loaded in these tests, so nothing is preselected).
    private func folder() -> SaveFolder {
        let url = FileManager.default.temporaryDirectory.appending(path: "smp-sheet-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return SaveFolder(url: url, bookmark: nil)
    }

    private func waitFor(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(25)) }
    }

    @Test func invalidLinkShowsInlineError() {
        let model = DownloadSheetModel(downloads: makeApp(.success).downloads, prefill: "https://vimeo.com/1")
        model.continueFromLink()
        #expect(model.error?.kind == .invalidLink)
        #expect(model.step == .link)
    }

    @Test func firstUseAsksToSetUpThenReviews() async {
        let model = DownloadSheetModel(downloads: makeApp(.setup).downloads, prefill: "https://youtu.be/dQw4w9WgXcQ?si=x")
        model.continueFromLink()
        await waitFor { model.step == .setup }
        #expect(model.step == .setup)
        model.setUp()
        await waitFor { model.step == .review }
        #expect(model.step == .review)
        #expect(model.draft.title == "Test Song")
        #expect(model.draft.artist == "Test Artist")
        #expect(model.draft.comment == "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        #expect(model.sourceSummary.contains("AAC 130 kbps"))
        model.folder = folder()
        #expect(model.canDownload)
    }

    @Test func infoErrorsShowOnTheLinkStep() async {
        let model = DownloadSheetModel(downloads: makeApp(.privateVideo).downloads, prefill: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        model.continueFromLink()
        await waitFor { model.error != nil }
        #expect(model.error?.kind == .privateVideo)
        #expect(model.error?.title.hasPrefix("ERROR") == false)
        #expect(model.step == .link)
    }

    @Test func playlistLinkShowsTheChecklist() async {
        let model = DownloadSheetModel(downloads: makeApp(.success).downloads,
                                       prefill: "https://music.youtube.com/playlist?list=OLAK5uy_fakeAlbumForUITests0000000000000")
        model.continueFromLink()
        await waitFor { model.step == .playlist }
        #expect(model.step == .playlist)
        #expect(model.playlist?.items.count == 3)
        #expect(model.selectedItems.count == 3)
        #expect(model.draft.album == "Test Album")
        #expect(model.draft.albumArtist == "Test Artist")
    }

    @Test func downloadQueuesAndClosesImmediately() async {
        let app = makeApp(.slow)
        app.downloads.start() // follows the queue's events (AppModel.start does this in the app)
        let model = DownloadSheetModel(downloads: app.downloads, prefill: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        model.continueFromLink()
        await waitFor { model.step == .review }
        model.folder = folder()
        model.addsFolderToLibrary = false
        #expect(model.download())
        #expect(app.downloads.items.count == 1)
        #expect(app.downloads.hasSessionDownloads)
        app.downloads.cancel(app.downloads.items[0].id)
        await waitFor { app.downloads.items[0].phase == .cancelled }
        #expect(app.downloads.items[0].phase == .cancelled)
    }

    @Test func yearIsPartOfTheDraft() {
        let track = Track(
            id: 1, url: URL(fileURLWithPath: "/m/a.m4a"), metadata: TrackMetadata(title: "A", year: 1999, duration: 10),
            stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast
        )
        let original = TagDraft(track: track, lyrics: nil, artwork: nil)
        #expect(original.year == "1999")
        var draft = original
        draft.year = "2001"
        #expect(draft.edit(comparedTo: original).year == .some(2001))
        draft.year = ""
        #expect(draft.edit(comparedTo: original).year == .some(nil))
    }

    @Test func deadlineReturnsAtTheLimitEvenIfWorkHangs() async {
        let started = ContinuousClock.now
        await Deadline.run(atMost: .milliseconds(200)) { try? await Task.sleep(for: .seconds(30)) }
        #expect(ContinuousClock.now - started < .seconds(2))
        var finished = false
        await Deadline.run(atMost: .seconds(5)) { finished = true }
        #expect(finished)
    }

    @Test func progressText() {
        #expect(DownloadRow.progressText(DownloadProgress(downloadedBytes: 2_100_000, totalBytes: 3_600_000, eta: 5)).contains("of"))
        #expect(DownloadRow.progressText(nil) == String(localized: "Starting…"))
    }
}
