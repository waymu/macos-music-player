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
            } catch {
                let alert = NSAlert(error: error)
                alert.runModal()
            }
        }
    }
}

// PLACEHOLDER detail view until the shared song table lands — lead session.
struct PlaylistDetailView: View {
    let playlistID: Playlist.ID
    @Environment(PlaylistsModel.self) private var playlists

    var body: some View {
        ContentUnavailableView(playlists.playlist(playlistID)?.name ?? "", systemImage: "music.note.list")
    }
}
