import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// Parity review regressions in app models (docs/review/android-parity.md).
@MainActor
@Suite("Parity regressions")
struct ParityRegressionTests {
    /// Undo of "Exclude from Library" (and Settings › Excluded Folders "−") calls `include`. Unhiding changes no
    /// file, so the follow-up scan found nothing and never reloaded: the songs stayed invisible until relaunch.
    @Test func includingAnExcludedFolderShowsItsSongsRightAway() async throws {
        let database = try AppDatabase.inMemory()
        let defaults = try #require(UserDefaults(suiteName: "parity-\(UUID().uuidString)"))
        let folder = URL(fileURLWithPath: "/tmp/parity-library/Excluded", isDirectory: true)
        let song = ScannedFile(
            url: folder.appending(path: "song.mp3"),
            stamp: FileStamp(size: 1, modifiedAt: .distantPast),
            metadata: TrackMetadata(title: "Song", duration: 180)
        )
        try await database.applyScan(added: [song], updated: [], removed: [])
        let library = LibraryModel(database: database, settings: AppSettings(defaults: defaults), environment: LaunchEnvironment(), defaults: defaults)
        await library.reloadTracks()
        #expect(library.tracksByID.count == 1)

        await library.exclude(folder)
        #expect(library.tracksByID.isEmpty)
        await library.include(folder)
        #expect(library.tracksByID.count == 1, "visible again without waiting for a scan with changes")
    }
}
