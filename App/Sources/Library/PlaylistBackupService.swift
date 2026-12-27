import Foundation
import PlayerCore

/// Keeps the playlist backup files current and brings back playlists the database lost, for example after a
/// damaged library was replaced by a fresh one (docs/design/playlist-safety.md).
@MainActor
final class PlaylistBackupService {
    private let backup: PlaylistBackup
    private let playlists: PlaylistsModel
    private let library: LibraryModel
    private var syncTask: Task<Void, Never>?

    init(backup: PlaylistBackup, playlists: PlaylistsModel, library: LibraryModel) {
        self.backup = backup
        self.playlists = playlists
        self.library = library
    }

    /// With a new database (`restoresLostPlaylists`), restores first, once the launch scan is done so song paths
    /// resolve; syncing first would delete the files of lost playlists. Then keeps the files in sync.
    ///
    /// A database that already existed is the source of truth: a file without a playlist is one the user deleted
    /// or renamed less than 2 s before quitting (the write is debounced), and restoring it would bring the
    /// playlist back. The first sync deletes such files instead.
    func start(restoresLostPlaylists: Bool) {
        Task {
            await library.waitUntilIdle()
            if restoresLostPlaylists { await restoreLostPlaylists() }
            observe()
            scheduleSync(after: .zero)
        }
    }

    private func observe() {
        withObservationTracking {
            _ = playlists.playlists // names, counts and modification dates: any playlist or entry change
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.scheduleSync(after: .seconds(2))
                self?.observe()
            }
        }
    }

    private func scheduleSync(after delay: Duration) {
        syncTask?.cancel()
        syncTask = Task { [backup] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            do {
                try await backup.sync()
            } catch {
                Log.database.error("Couldn't write the playlist backup: \(error)")
            }
        }
    }

    private func restoreLostPlaylists() async {
        let orphans: [PlaylistBackup.Orphan]
        do {
            orphans = try await backup.orphans()
        } catch {
            Log.database.error("Couldn't read the playlist backup: \(error)")
            return
        }
        guard !orphans.isEmpty else { return }
        let tracks = Array(library.tracksByID.values)
        for orphan in orphans {
            let match = M3U.match(orphan.entries, relativeTo: backup.folder, in: tracks)
            await playlists.create(named: orphan.name, trackIDs: match.trackIDs, isFavorites: orphan.isFavorites)
            Log.database.notice("Restored playlist \(orphan.name, privacy: .private) from its backup (\(match.trackIDs.count) songs, \(match.unmatchedCount) not found)")
        }
    }
}
