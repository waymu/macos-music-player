import PlayerCore
import SwiftUI

/// The player bar along the bottom of the main window (docs/research/android-ui.md B7).
///
/// Three zones: now playing (leading), transport + seek (centre, kept visually centred), and
/// accessories (trailing). Minimum widths (180 + 340 + content ≤ 332 + padding) fit the 900 pt window
/// minimum even with the sleep-timer chip, so the bar never forces the window wider. Only ``PlayerSeekRow`` and the sleep-timer chip observe changing time, so the rest
/// of the bar re-renders only when the song or a mode changes (B20).
struct PlayerBar: View {
    var body: some View {
        HStack(spacing: 12) {
            NowPlayingInfo()
                .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                PlayerTransportControls()
                PlayerSeekRow()
            }
            .frame(minWidth: 340, maxWidth: 560)
            PlayerAccessories()
                .frame(minWidth: 180, maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 64)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.bar")
    }
}

/// Artwork, title and subtitle of the current song. Click: Go to Current Song; right-click: song menu.
private struct NowPlayingInfo: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app

    var body: some View {
        let track = player.currentTrack
        HStack(spacing: 10) {
            Button { app.goToCurrentSong() } label: {
                ArtworkView(track: track, size: 44, cornerRadius: 6)
            }
            .buttonStyle(.plain)
            .disabled(track == nil)
            .accessibilityLabel("Go to Current Song")

            VStack(alignment: .leading, spacing: 1) {
                if let track {
                    Button { app.goToCurrentSong() } label: {
                        Text(track.displayTitle)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .buttonStyle(.plain)
                    .help(Formatting.subtitle(track.displayTitle, Formatting.artistName(track.artist)))
                    .accessibilityLabel(track.displayTitle)
                    .accessibilityHint("Go to Current Song")
                    .accessibilityIdentifier("player.title")
                    subtitle(for: track)
                } else {
                    Text("Not Playing")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contextMenu {
            if let track {
                SongContextMenu(trackIDs: [track.id], context: .currentSong)
                    .environment(app)
                    .environment(app.playlists)
            }
        }
        .trashConfirmation()
    }

    @ViewBuilder
    private func subtitle(for track: Track) -> some View {
        if let failure = player.lastFailure, failure.trackID == track.id, player.unplayableTrackIDs.contains(track.id) {
            Label(failure.message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.red)
                .lineLimit(1)
        } else if player.loopState != .inactive {
            LoopStatusLabel()
        } else {
            Text(Self.subtitle(artist: track.artist, album: track.album))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// "Artist — Album", just "Artist" without an album, "Unknown Artist" without an artist.
    static func subtitle(artist: String?, album: String?) -> String {
        let artist = Formatting.artistName(artist)
        guard let album, !album.isEmpty else { return artist }
        return "\(artist) — \(album)"
    }
}
