import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// Writes playlists as UTF-8 extended M3U (`.m3u8`).
enum PlaylistExporter {
    /// Extended M3U text for the given tracks (absolute paths, `#EXTINF` with duration and "Artist - Title").
    static func m3u(name: String, tracks: [Track], created: Date, modified: Date) -> String {
        var lines = ["#EXTM3U", "#PLAYLIST:\(name)"]
        let iso = ISO8601DateFormatter()
        lines.append("#EXT-X-CREATED:\(iso.string(from: created))")
        lines.append("#EXT-X-MODIFIED:\(iso.string(from: modified))")
        for track in tracks {
            let artist = track.artist.map { "\($0) - " } ?? ""
            lines.append("#EXTINF:\(Int(track.duration.rounded())),\(artist)\(track.displayTitle)")
            lines.append(track.url.path)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    @MainActor
    static func export(_ playlist: Playlist, app: AppModel) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(playlist.name).m3u8"
        panel.allowedContentTypes = [UTType(filenameExtension: "m3u8") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let entries = await app.playlists.entries(of: playlist.id)
            let tracks = entries.compactMap { app.track($0.trackID) }
            let text = m3u(name: playlist.name, tracks: tracks, created: playlist.dateCreated, modified: playlist.dateModified)
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                Log.library.notice("Exported playlist \(playlist.id) with \(tracks.count) songs to \(url.lastPathComponent, privacy: .public)")
            } catch {
                Log.library.error("Couldn't export playlist \(playlist.id): \(error, privacy: .public)")
                let alert = NSAlert(error: error)
                alert.runModal()
            }
        }
    }
}
