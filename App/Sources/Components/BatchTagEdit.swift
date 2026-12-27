import Foundation
import Observation
import PlayerCore

/// Plans batch tag edits (UI spec B13; Android §10.2): one ``TagEdit`` per file, only where a field
/// actually changes.
nonisolated enum BatchTagEdit {
    struct Change: Sendable, Equatable {
        let track: Track
        let edit: TagEdit
    }

    /// Edit Album Info: writes the album name, and the album artist when the user changed that field
    /// (an empty album artist removes the tag, so the album falls back to each track's artist).
    /// `year`: `nil` leaves years alone; otherwise every song gets that year (empty text removes it).
    static func albumChanges(tracks: [Track], originalArtist: String?, name: String, albumArtist: String, year: String? = nil) -> [Change] {
        let name = trimmed(name)
        let albumArtist = trimmed(albumArtist)
        let changesArtist = albumArtist != (originalArtist ?? "")
        let newYear = year.map { Int(trimmed($0)) }
        return tracks.compactMap { track in
            var edit = TagEdit()
            if !name.isEmpty, name != (track.album ?? "") { edit.album = name }
            if changesArtist, albumArtist != (track.metadata.albumArtist ?? "") {
                edit.albumArtist = albumArtist.isEmpty ? .some(nil) : albumArtist
            }
            if let newYear, newYear != track.metadata.year { edit.year = .some(newYear) }
            return edit.isEmpty ? nil : Change(track: track, edit: edit)
        }
    }

    /// Rename Artist: in every given file, the artist and album artist tags are replaced where they equal
    /// the old name exactly (Android §10.2). A song listed under the artist through its album artist alone (SO-16)
    /// keeps having no artist tag: its album artist is renamed.
    static func artistChanges(tracks: [Track], from old: String, to new: String) -> [Change] {
        let new = trimmed(new)
        guard !new.isEmpty, new != old else { return [] }
        return tracks.compactMap { track in
            var edit = TagEdit()
            if track.metadata.artist == old { edit.artist = new }
            if track.metadata.albumArtist == old { edit.albumArtist = new }
            return edit.isEmpty ? nil : Change(track: track, edit: edit)
        }
    }

    /// Rename Genre: replaces the genre as a whole token (not the first substring, Android quirk §14.4 #9),
    /// keeping its position.
    static func genreChanges(tracks: [Track], from old: String, to new: String) -> [Change] {
        let new = trimmed(new)
        guard !new.isEmpty, new != old else { return [] }
        return tracks.compactMap { track in
            let genres = track.metadata.genres
            guard genres.contains(old) else { return nil }
            var edit = TagEdit()
            edit.genres = genres.map { $0 == old ? new : $0 }
            return Change(track: track, edit: edit)
        }
    }

    /// The files a Rename Artist touches: the artist's own songs plus the songs of albums they're the
    /// album artist of.
    static func artistTracks(_ artist: Artist, in index: LibraryIndex) -> [Track] {
        var seen = Set<Track.ID>()
        let ids = (artist.trackIDs + index.albums(of: artist).flatMap(\.trackIDs)).filter { seen.insert($0).inserted }
        return index.tracks(ids)
    }

    enum NameKind {
        case artist, genre
    }

    /// The inline error for a proposed artist/genre name, or `nil` if it's acceptable (or just unchanged/empty;
    /// see ``canRename(original:proposed:)``). Another existing name is acceptable: that's a merge.
    static func nameError(_ kind: NameKind, original: String, proposed: String, existing: [String]) -> String? {
        let name = trimmed(proposed)
        guard !name.isEmpty, name != original else { return nil }
        if kind == .genre, name.contains(where: { $0 == "," || $0 == ";" }) {
            return String(localized: "Genre names can’t contain commas or semicolons.")
        }
        return nil
    }

    /// The existing artist/genre a rename would combine with, spelled as it already is. Renaming onto another
    /// name merges the two, as on Android (parity T-12); a case-only change of the same name is a plain rename.
    static func mergeTarget(original: String, proposed: String, existing: [String]) -> String? {
        let name = trimmed(proposed)
        guard !name.isEmpty, name.compare(original, options: .caseInsensitive) != .orderedSame else { return nil }
        return existing.first { $0 != original && $0.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    static func canRename(original: String, proposed: String) -> Bool {
        let name = trimmed(proposed)
        return !name.isEmpty && name != original
    }

    /// What happened to each file in a batch.
    struct Outcome: Sendable, Equatable {
        var updated = 0
        /// Songs whose format can't be edited (WAV, AIFF, Ogg, …).
        var skipped: [String] = []
        /// Song title and reason.
        var failures: [Failure] = []

        struct Failure: Sendable, Equatable {
            var title: String
            var reason: String
        }

        var isComplete: Bool { skipped.isEmpty && failures.isEmpty }
    }

    /// The summary alert after a batch with skipped or failed files; `nil` when every file was updated.
    static func summary(of outcome: Outcome) -> (title: String, message: String)? {
        guard !outcome.isComplete else { return nil }
        var lines: [String] = []
        if outcome.updated > 0 {
            lines.append(String(AttributedString(localized: "^[\(outcome.updated) song](inflect: true) updated.").characters))
        }
        if !outcome.skipped.isEmpty {
            lines.append(String(AttributedString(
                localized: "^[\(outcome.skipped.count) song](inflect: true) skipped: this file format doesn’t support editing tags."
            ).characters))
        }
        let shown = outcome.failures.prefix(5).map { "“\($0.title)”: \($0.reason)" }
        lines += shown
        if outcome.failures.count > shown.count {
            lines.append(String(localized: "and \(outcome.failures.count - shown.count) more"))
        }
        let title = outcome.failures.isEmpty
            ? String(localized: "Some Songs Weren’t Changed")
            : String(localized: "Some Songs Couldn’t Be Updated")
        return (title, lines.joined(separator: "\n"))
    }

    /// The year every song shares, as text ("" when they differ or have none).
    static func commonYear(_ tracks: [Track]) -> String {
        let years = Set(tracks.map(\.metadata.year))
        guard years.count == 1, let year = years.first ?? nil else { return "" }
        return String(year)
    }

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Writes a planned batch, one file at a time, refreshing each library entry from the file.
@MainActor
@Observable
final class BatchTagEditor {
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var isRunning = false

    func run(_ changes: [BatchTagEdit.Change], app: AppModel) async -> BatchTagEdit.Outcome {
        isRunning = true
        total = changes.count
        completed = 0
        defer { isRunning = false }
        var outcome = BatchTagEdit.Outcome()
        for change in changes {
            let track = change.track
            if !TagWriter.canEdit(track.url) {
                outcome.skipped.append(track.displayTitle)
            } else {
                do {
                    try await TagWriter().write(change.edit, to: track.url)
                    try await LibraryEntryRefresh.refresh(track, in: app, reload: false)
                    outcome.updated += 1
                } catch {
                    outcome.failures.append(.init(title: track.displayTitle, reason: error.localizedDescription))
                }
            }
            completed += 1
        }
        await app.library.reloadTracks()
        return outcome
    }
}

/// Re-reads an edited file and stores its tags exactly, so cleared fields are cleared in the library too.
enum LibraryEntryRefresh {
    /// - Parameter reload: Reload the library afterwards (pass `false` in batches and reload once at the end).
    @MainActor
    static func refresh(_ track: Track, in app: AppModel, reload: Bool = true) async throws {
        let metadata = try await MetadataReader().read(track.url)
        let values = try track.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .fileIdentifierKey])
        let stamp = FileStamp(size: Int64(values.fileSize ?? 0), modifiedAt: values.contentModificationDate ?? .now)
        let file = ScannedFile(url: track.url, stamp: stamp, metadata: metadata, fileID: values.fileIdentifier)
        try await app.database.replaceMetadata(of: track.id, with: file)
        await app.artwork.invalidate(track.url)
        if reload { await app.library.reloadTracks() }
    }
}
