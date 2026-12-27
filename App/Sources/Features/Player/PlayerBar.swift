import PlayerCore
import SwiftUI

/// The player bar along the bottom of the main window (docs/research/android-ui.md B7).
///
/// Three zones: now playing (leading), transport + seek (centre, kept visually centred), and
/// accessories (trailing). Minimum widths (180 + 340 + content ≤ 332 + padding) fit the 900 pt window
/// minimum even with the sleep-timer chip, so the bar never forces the window wider. Only ``PlayerSeekRow`` and the sleep-timer chip observe changing time, so the rest
/// of the bar re-renders only when the song or a mode changes (B20).
struct PlayerBar: View {
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(Navigator.self) private var navigator
    @Environment(PlayerController.self) private var player

    var body: some View {
        @Bindable var navigator = navigator
        HStack(spacing: 12) {
            NowPlayingInfo()
                .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                PlayerTransportControls()
                PlayerSeekRow()
            }
            .frame(minWidth: 340, maxWidth: 560)
            PlayerAccessories { navigator.isSleepTimerSheetPresented = true }
                .frame(minWidth: 180, maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 64)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.bar")
        // One presentation path for the chip's "Change…" and Controls › Custom Sleep Timer….
        .sheet(isPresented: $navigator.isSleepTimerSheetPresented) { SleepTimerSheet().environment(sleepTimer) }
        // Rename Queue… / Delete Queue… from the Queue inspector or Controls › Queues (always on screen here).
        .queueManagementDialogs(player: player, navigator: navigator)
    }
}

/// Artwork, title and subtitle of the current song. Click: Go to Current Song; right-click: song menu.
private struct NowPlayingInfo: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app
    @Environment(PlaylistsModel.self) private var playlists
    @State private var trashRequest: [Track.ID]?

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
                    HStack(spacing: 4) {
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
                        if player.transientTrack == nil {
                            let isFavorite = playlists.favoriteTrackIDs.contains(track.id)
                            Button { playlists.setFavorite([track.id], !isFavorite) } label: {
                                Image(systemName: isFavorite ? "heart.fill" : "heart")
                                    .font(.system(size: 11))
                                    .foregroundStyle(isFavorite ? Color.accentColor : .secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
                            .accessibilityLabel("Favorite")
                            .accessibilityValue(isFavorite ? "On" : "Off")
                            .accessibilityIdentifier("player.favorite")
                        }
                    }
                    subtitle(for: track)
                } else {
                    Text("Not Playing")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .modifier(CurrentSongMenu(trackID: player.transientTrack == nil ? track?.id : nil, app: app, trash: TrashAction { trashRequest = $0 }))
        .trashConfirmation($trashRequest)
    }

    @ViewBuilder
    private func subtitle(for track: Track) -> some View {
        if let finder = player.transient {
            // Files from Finder played on their own (docs/design/open-with.md).
            HStack(spacing: 4) {
                Group {
                    if finder.tracks.count > 1 {
                        Text("From Finder · \(finder.index + 1) of \(finder.tracks.count) · \(Formatting.artistName(track.artist))")
                    } else {
                        Text("From Finder · \(Formatting.artistName(track.artist))")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("player.fromFinder")
                Button { player.endTransient() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Back to the Queue")
                    .accessibilityLabel("Back to the Queue")
                    .accessibilityIdentifier("player.endFinderFile")
            }
            .contextMenu {
                Button("Add Folder to Library…") { app.addFolder(containing: track.url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([track.url]) }
            }
        } else if let failure = player.lastFailure, failure.trackID == track.id, player.unplayableTrackIDs.contains(track.id) {
            Label(failure.message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.red)
                .lineLimit(1)
        } else if player.loopState != .inactive {
            LoopStatusLabel()
        } else {
            Text(SongLine.artistAndAlbum(artist: track.artist, album: track.album))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

}

/// The current song's second line, in the player bar and the Now Playing tab.
enum SongLine {
    /// "Artist — Album", just "Artist" without an album, "Unknown Artist" without an artist.
    static func artistAndAlbum(artist: String?, album: String?) -> String {
        let artist = Formatting.artistName(artist)
        guard let album, !album.isEmpty else { return artist }
        return "\(artist) — \(album)"
    }
}

/// The current-song context menu (B6), attached only while there is a current song.
private struct CurrentSongMenu: ViewModifier {
    let trackID: Track.ID?
    let app: AppModel
    let trash: TrashAction

    func body(content: Content) -> some View {
        if let trackID {
            content.contextMenu {
                SongContextMenu(trackIDs: [trackID], context: .currentSong)
                    .menuEnvironment(app, trash: trash)
            }
        } else {
            content
        }
    }
}
