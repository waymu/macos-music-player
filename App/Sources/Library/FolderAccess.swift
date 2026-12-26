import Foundation
import PlayerCore

/// Keeps sandboxed access to user-chosen folders across launches via security-scoped bookmarks.
@MainActor
final class FolderAccess {
    private var accessed: [URL] = []

    /// Creates a bookmark for a folder the user just picked (e.g. in an open panel).
    func makeBookmark(for url: URL) -> Data? {
        do {
            return try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            Log.library.error("Couldn't bookmark \(url.path, privacy: .private): \(error)")
            return nil
        }
    }

    /// Resolves and starts accessing a stored folder. Returns the usable URL and, if the bookmark went
    /// stale (folder moved/renamed), a refreshed bookmark to save.
    func startAccessing(_ folder: LibraryFolder) -> (url: URL, refreshedBookmark: Data?) {
        guard let bookmark = folder.bookmark else { return (folder.url, nil) }
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale)
            // Start each folder's access once; every start must be balanced by a stop.
            if !accessed.contains(where: { $0.libraryPath == url.libraryPath }), url.startAccessingSecurityScopedResource() {
                accessed.append(url)
            }
            return (url, isStale ? makeBookmark(for: url) : nil)
        } catch {
            Log.library.error("Couldn't resolve bookmark for \(folder.url.path, privacy: .private): \(error)")
            return (folder.url, nil)
        }
    }

    func stopAccessing(_ url: URL) {
        guard let index = accessed.firstIndex(where: { $0.libraryPath == url.libraryPath }) else { return }
        accessed.remove(at: index).stopAccessingSecurityScopedResource()
    }

    /// The real `~/Music` (inside the sandbox, `FileManager`'s home is the container).
    static var userMusicFolder: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true).appending(path: "Music", directoryHint: .isDirectory)
    }

    /// A path for display, with the home folder abbreviated to `~`.
    static func displayPath(_ url: URL) -> String {
        let home = userMusicFolder.deletingLastPathComponent().libraryPath
        let path = url.libraryPath
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
