import AppKit
import PlayerCore
import UniformTypeIdentifiers

/// File › Import Playlist… (docs/research/android-ui.md B14).
enum PlaylistImporter {
    @MainActor
    static func run(app: AppModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.m3uPlaylist, UTType(filenameExtension: "m3u8")].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose an M3U playlist to import.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importPlaylist(at: url, app: app) }
    }

    @MainActor
    static func importPlaylist(at url: URL, app: AppModel) async {
        let text: String
        do {
            let data = try Data(contentsOf: url)
            guard let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            text = decoded
        } catch {
            Log.library.error("Couldn't read playlist \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            alert(String(localized: "Couldn’t Import Playlist"), String(localized: "The file couldn’t be read."))
            return
        }
        let match = M3U.match(M3U.entries(from: text), relativeTo: url.deletingLastPathComponent(), in: Array(app.library.tracksByID.values))
        Log.library.notice("Importing playlist \(url.lastPathComponent, privacy: .public): \(match.trackIDs.count) songs found, \(match.unmatchedCount) not in the library")
        guard !match.trackIDs.isEmpty else {
            alert(String(localized: "Couldn’t Import Playlist"), String(localized: "None of its songs were found in your library."))
            return
        }
        var name = url.deletingPathExtension().lastPathComponent
        if let existing = app.playlists.playlists.first(where: { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) {
            let conflict = NSAlert()
            conflict.messageText = String(localized: "A playlist named “\(existing.name)” already exists.")
            conflict.addButton(withTitle: String(localized: "Keep Both"))
            conflict.addButton(withTitle: String(localized: "Replace"))
            conflict.addButton(withTitle: String(localized: "Cancel"))
            switch conflict.runModal() {
            case .alertFirstButtonReturn: name = app.playlists.uniqueName(name)
            case .alertSecondButtonReturn: await app.playlists.delete([existing.id])
            default: return
            }
        }
        guard let id = await app.playlists.create(named: name, trackIDs: match.trackIDs) else { return }
        app.navigator.show(.playlist(id))
        if match.unmatchedCount > 0 {
            alert(String(localized: "Playlist Imported"), unmatchedMessage(match.unmatchedCount))
        }
    }

    /// "3 songs in the playlist weren’t found in your library." (`String(localized:)` alone would show the
    /// inflection markup literally.)
    static func unmatchedMessage(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 song in the playlist wasn’t found in your library.")
            : String(AttributedString(localized: "^[\(count) song](inflect: true) in the playlist weren’t found in your library.").characters)
    }

    @MainActor
    private static func alert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
