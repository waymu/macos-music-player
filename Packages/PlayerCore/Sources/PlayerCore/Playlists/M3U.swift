import Foundation

/// Reading of `.m3u` / `.m3u8` playlists and matching their entries to library tracks.
///
/// More forgiving than the Android app (see android-features.md §14.4 #10): the `#EXTM3U` header is
/// optional; absolute paths, paths relative to the playlist file, `file://` URLs and `\` separators are
/// accepted. Entries match by exact path first, then by the longest path suffix on folder boundaries
/// (so files from another computer still match when the folder structure below the music folder is the same).
public enum M3U {
    /// The path entries of a playlist, in order (comments, `#EXT…` lines and blank lines removed).
    public static func entries(from text: String) -> [String] {
        text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}")) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// The result of matching playlist entries against the library.
    public struct Match: Equatable, Sendable {
        public var trackIDs: [Track.ID]
        public var unmatchedCount: Int
    }

    /// Matches `entries` (from a playlist file located in `base`) to `tracks`, preserving order and duplicates.
    public static func match(_ entries: [String], relativeTo base: URL, in tracks: [Track]) -> Match {
        var byPath: [String: Track.ID] = [:]
        var byFileName: [String: [Track]] = [:]
        for track in tracks {
            byPath[track.url.libraryPath] = track.id
            byFileName[track.fileName.precomposedStringWithCanonicalMapping.lowercased(), default: []].append(track)
        }
        var result = Match(trackIDs: [], unmatchedCount: 0)
        for entry in entries {
            if let id = resolve(entry, base: base, byPath: byPath, byFileName: byFileName) {
                result.trackIDs.append(id)
            } else {
                result.unmatchedCount += 1
            }
        }
        return result
    }

    private static func resolve(_ raw: String, base: URL, byPath: [String: Track.ID], byFileName: [String: [Track]]) -> Track.ID? {
        var entry = raw.replacingOccurrences(of: "\\", with: "/")
        if entry.lowercased().hasPrefix("file://"), let url = URL(string: entry) {
            entry = url.path
        }
        let candidateURL = entry.hasPrefix("/") ? URL(fileURLWithPath: entry) : base.appending(path: entry)
        if let id = byPath[candidateURL.standardizedFileURL.libraryPath] { return id }

        // Suffix match on folder boundaries: longest common trailing run of path components wins.
        let components = entry.split(separator: "/").map { String($0).precomposedStringWithCanonicalMapping.lowercased() }
        guard let fileName = components.last, let candidates = byFileName[fileName] else { return nil }
        var best: (id: Track.ID, score: Int)?
        for track in candidates {
            let trackComponents = track.url.libraryPath.split(separator: "/").map { String($0).lowercased() }
            var score = 0
            while score < components.count, score < trackComponents.count,
                  components[components.count - 1 - score] == trackComponents[trackComponents.count - 1 - score] {
                score += 1
            }
            if score > (best?.score ?? 0) { best = (track.id, score) }
        }
        return best?.id
    }
}
