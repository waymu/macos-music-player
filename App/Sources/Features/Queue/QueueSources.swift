import PlayerCore
import SwiftUI

/// Queue sources for the app's lists (docs/design/queues.md). The key identifies the list, so replaying it
/// reuses its queue; it is also how Go to Current Song and Show in Library find the list again.
extension QueueSource {
    static var songs: QueueSource { QueueSource(key: "songs", name: String(localized: "Songs")) }

    /// Songs search results ("Search: “rain”").
    static func search(_ text: String) -> QueueSource {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return QueueSource(key: "search:" + query.lowercased(), name: String(localized: "Search: “\(query)”"))
    }

    /// Folders search results (global).
    static func folderSearch(_ text: String) -> QueueSource {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return QueueSource(key: "folder-search:" + query.lowercased(), name: String(localized: "Search: “\(query)”"))
    }

    static func album(_ id: Album.ID) -> QueueSource {
        QueueSource(key: "album:" + (id.artist ?? "") + separator + id.name, name: id.name)
    }

    static func artist(_ name: String) -> QueueSource {
        QueueSource(key: "artist:" + name, name: name)
    }

    static func genre(_ name: String) -> QueueSource {
        QueueSource(key: "genre:" + name, name: name)
    }

    /// A folder inside the library, by ``URL/libraryPath``.
    static func folder(path: String) -> QueueSource {
        QueueSource(key: "folder:" + path, name: URL(fileURLWithPath: path).lastPathComponent)
    }

    static func playlist(_ id: Playlist.ID, name: String) -> QueueSource {
        QueueSource(key: "playlist:\(id)", name: name)
    }

    /// Selected songs of a list: always a new queue, named after the list.
    static func selection(of source: QueueSource, count: Int) -> QueueSource {
        let name = source.key == QueueSource.songs.key
            ? String(localized: "\(count) Songs") : String(localized: "\(source.name) (\(count) songs)")
        return QueueSource(key: nil, name: name)
    }

    /// Songs chosen from a context menu: always a new queue, named after the song or the count.
    static func chosenSongs(_ tracks: [Track]) -> QueueSource {
        QueueSource(key: nil, name: tracks.count == 1 ? tracks[0].displayTitle : String(localized: "\(tracks.count) Songs"))
    }

    private static let separator = "\u{1F}"

    /// Where a queue's list lives in the window, for Go to Current Song and Show in Library: the sidebar item, the
    /// pages pushed in it, and the artist or genre to select in its list.
    static func destination(forKey key: String?) -> (item: SidebarItem, path: [Route], selecting: String?)? {
        guard let key, let colon = key.firstIndex(of: ":") else { return key == "songs" ? (.songs, [], nil) : nil }
        let value = String(key[key.index(after: colon)...])
        switch key[..<colon] {
        case "search": return (.songs, [], nil)
        case "folder-search": return (.folders, [], nil)
        case "artist": return (.artists, [], value)
        case "genre": return (.genres, [], value)
        case "folder": return (.folders, [.folder(path: value)], nil)
        case "playlist": return Int64(value).map { (.playlist($0), [], nil) }
        case "album":
            let parts = value.split(separator: Character(separator), maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return nil }
            return (.albums, [.album(artist: parts[0].isEmpty ? nil : parts[0], name: parts[1])], nil)
        default: return nil
        }
    }
}
