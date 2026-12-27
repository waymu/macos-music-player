import Foundation
import Observation
import PlayerCore

/// User playlists, kept live from the database.
@MainActor
@Observable
final class PlaylistsModel {
    private(set) var playlists: [Playlist] = []
    /// Songs in the Favorites playlist (parity FA-3).
    private(set) var favoriteTrackIDs: Set<Track.ID> = []

    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private var favoritesObservation: Task<Void, Never>?

    init(database: AppDatabase) {
        self.database = database
    }

    func start() {
        guard observation == nil else { return }
        observation = Task { [weak self, database] in
            do {
                for try await playlists in database.observePlaylists() {
                    self?.playlists = playlists
                }
            } catch {
                Log.database.error("Playlist observation failed: \(error, privacy: .public)")
            }
        }
        favoritesObservation = Task { [weak self, database] in
            do {
                for try await favorites in database.observeFavoriteTrackIDs() {
                    if self?.favoriteTrackIDs != favorites { self?.favoriteTrackIDs = favorites }
                }
            } catch {
                Log.database.error("Favorites observation failed: \(error)")
            }
        }
    }

    /// Adds songs to Favorites, or removes them (creating the Favorites playlist the first time).
    func setFavorite(_ trackIDs: [Track.ID], _ isFavorite: Bool) {
        let database = database
        Task {
            do {
                try await database.setFavorite(trackIDs, isFavorite)
            } catch {
                Log.database.error("Couldn't change favorites: \(error)")
            }
        }
    }

    func playlist(_ id: Playlist.ID) -> Playlist? {
        playlists.first { $0.id == id }
    }

    /// "Untitled Playlist", "Untitled Playlist 2", … — the first name not in use.
    func uniqueName(_ base: String = String(localized: "Untitled Playlist")) -> String {
        let names = Set(playlists.map { $0.name.lowercased() })
        guard names.contains(base.lowercased()) else { return base }
        var number = 2
        while names.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    @discardableResult
    func create(named name: String? = nil, trackIDs: [Track.ID] = [], isFavorites: Bool = false) async -> Playlist.ID? {
        do {
            return try await database.createPlaylist(named: name ?? uniqueName(), trackIDs: trackIDs, isFavorites: isFavorites)
        } catch {
            Log.database.error("Couldn't create playlist: \(error, privacy: .public)")
            return nil
        }
    }

    enum RenameError: LocalizedError, Equatable {
        case duplicate(String)
        case tooLong

        var errorDescription: String? {
            switch self {
            case .duplicate(let name): String(localized: "A playlist named “\(name)” already exists.")
            case .tooLong: String(localized: "That name is too long.")
            }
        }
    }

    /// Renames a playlist. An empty name is ignored (keeps the old name).
    func rename(_ id: Playlist.ID, to newName: String) async throws(RenameError) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, playlist(id)?.name != name else { return }
        guard name.utf8.count <= 255 else { throw .tooLong }
        guard !playlists.contains(where: { $0.id != id && $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) else {
            throw .duplicate(name)
        }
        await write("rename playlist \(id)") { try await database.renamePlaylist(id, to: name) }
    }

    func delete(_ ids: [Playlist.ID]) async {
        Log.database.notice("Deleting playlists \(ids.map(String.init).joined(separator: ", "), privacy: .public)")
        for id in ids { await write("delete playlist \(id)") { try await database.deletePlaylist(id) } }
    }

    func entries(of id: Playlist.ID) async -> [PlaylistEntry] {
        do {
            return try await database.fetchEntries(of: id)
        } catch {
            Log.database.error("Couldn't read playlist \(id): \(error, privacy: .public)")
            return []
        }
    }

    func observeEntries(of id: Playlist.ID) -> AsyncThrowingStream<[PlaylistEntry], any Error> {
        database.observeEntries(of: id)
    }

    /// Latest known entries per playlist (kept by the detail view), so undo can capture redo state
    /// synchronously.
    @ObservationIgnored var cachedEntries: [Playlist.ID: [PlaylistEntry]] = [:]

    /// Registers an undo step that restores `trackIDs`; undoing registers the inverse, so undo/redo repeat.
    func registerUndo(_ undoManager: UndoManager?, playlistID: Playlist.ID, restoring trackIDs: [Track.ID], actionName: String) {
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            let current = model.cachedEntries[playlistID]?.map(\.trackID) ?? []
            let database = model.database
            Task { await model.write("undo a change to playlist \(playlistID)") { try await database.replaceEntries(of: playlistID, with: trackIDs) } }
            model.registerUndo(undoManager, playlistID: playlistID, restoring: current, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }

    /// Appends (or, with `atStart`, prepends) tracks to a playlist.
    func add(_ trackIDs: [Track.ID], to id: Playlist.ID, atStart: Bool = false) async {
        guard !trackIDs.isEmpty else { return }
        do {
            if atStart {
                try await database.insertTracks(trackIDs, intoPlaylist: id, at: 0) // one atomic write
            } else {
                try await database.addTracks(trackIDs, toPlaylist: id)
            }
        } catch {
            Log.database.error("Couldn't add songs to playlist \(id): \(error, privacy: .public)")
        }
    }

    func removeEntries(_ entryIDs: [PlaylistEntry.ID], from id: Playlist.ID) async {
        await write("remove songs from playlist \(id)") { try await database.removeEntries(entryIDs, fromPlaylist: id) }
    }

    func moveEntries(in id: Playlist.ID, fromOffsets source: IndexSet, toOffset destination: Int) async {
        await write("reorder playlist \(id)") { try await database.moveEntries(inPlaylist: id, fromOffsets: source, toOffset: destination) }
    }

    /// Runs a write whose failure the UI doesn't report (the playlist observation shows the real state):
    /// logs the error instead of dropping it.
    private func write(_ action: String, _ body: () async throws -> Void) async {
        do {
            try await body()
        } catch {
            Log.database.error("Couldn't \(action, privacy: .public): \(error, privacy: .public)")
        }
    }
}
