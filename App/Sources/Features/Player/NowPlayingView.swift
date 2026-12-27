import PlayerCore
import SwiftUI

/// The inspector's Now Playing tab (deep pass MP-9, theme T-P1): big artwork (click: play or pause), the title and
/// "Artist — Album", and an action row: favorite, Sleep Timer, Equalizer and the song menu. There's no transport (the
/// player bar has it). It gives Sleep Timer and Equalizer a visible place, not only the menu bar (UI polish brief §3).
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(Navigator.self) private var navigator
    @Environment(\.openWindow) private var openWindow
    /// The tab's width, for the artwork (the tab's own content: nothing feeds back into the split).
    @State private var width: CGFloat = 260
    @State private var isHoveringArtwork = false
    @State private var trashRequest: [Track.ID]?

    var body: some View {
        // A container (not a Group, which would hand its identifier to each child): "nowPlaying" is the tab's root.
        ZStack {
            if let track = player.currentTrack {
                ScrollView {
                    VStack(spacing: 12) {
                        artwork(track)
                        VStack(spacing: 2) {
                            Text(track.displayTitle)
                                .font(.headline)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                            Text(SongLine.artistAndAlbum(artist: track.artist, album: track.album))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        actionRow(track)
                    }
                    .padding(Metrics.nowPlayingInset)
                    .frame(maxWidth: .infinity)
                }
            } else {
                ContentUnavailableView("Not Playing", systemImage: InspectorTab.nowPlaying.symbol)
                    .accessibilityIdentifier("nowPlaying.empty")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .trashConfirmation($trashRequest)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nowPlaying")
    }

    /// A square at the tab's width less its insets, rounded 10 pt. A click plays or pauses (a broken song stays
    /// stopped: the player retries it, deep pass MP-14); the glyph shows on hover.
    private func artwork(_ track: Track) -> some View {
        let size = max(Metrics.nowPlayingMinimumArtwork, width - 2 * Metrics.nowPlayingInset)
        return Button { player.togglePlayPause() } label: {
            ArtworkView(track: track, size: size, cornerRadius: 10)
                .overlay {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 6)
                        .opacity(isHoveringArtwork ? 1 : 0)
                }
        }
        .buttonStyle(.plain)
        .onHover { isHoveringArtwork = $0 }
        .help(player.isPlaying ? "Pause" : "Play")
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
        .accessibilityIdentifier("nowPlaying.artwork")
    }

    /// Favorite · Sleep Timer · Equalizer · "…". Always enabled while there's a current song, even a broken one (MP-14).
    private func actionRow(_ track: Track) -> some View {
        let isFavorite = playlists.favoriteTrackIDs.contains(track.id)
        let timerIsOn = sleepTimer.isRunning || player.stopsAfterCurrentSong
        return HStack(spacing: Metrics.playerGroupSpacing) {
            Button { playlists.setFavorite([track.id], !isFavorite) } label: {
                ActionIcon(systemName: isFavorite ? "heart.fill" : "heart", isHighlighted: isFavorite)
            }
            .buttonStyle(.borderless)
            .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityIdentifier("nowPlaying.favorite")

            // The same items as Controls › Sleep Timer.
            Menu {
                SleepTimerMenuItems(timer: sleepTimer, navigator: navigator)
            } label: {
                ActionIcon(systemName: "timer", isHighlighted: timerIsOn)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Sleep Timer")
            .accessibilityLabel("Sleep Timer")
            .accessibilityIdentifier("nowPlaying.sleepTimer")

            Button { openWindow(id: WindowID.equalizer) } label: {
                ActionIcon(systemName: "slider.vertical.3")
            }
            .buttonStyle(.borderless)
            .help("Equalizer")
            .accessibilityLabel("Equalizer")
            .accessibilityIdentifier("nowPlaying.equalizer")

            // The current song's menu, as on the player bar's song (MP-4).
            Menu {
                SongContextMenu(trackIDs: [track.id], context: .currentSong)
                    .menuEnvironment(app, trash: TrashAction { trashRequest = $0 })
            } label: {
                ActionIcon(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
            .accessibilityIdentifier("nowPlaying.more")
        }
    }
}

/// A symbol in the Now Playing action row.
private struct ActionIcon: View {
    let systemName: String
    var isHighlighted = false

    var body: some View {
        Image(systemName: systemName)
            .font(.title3)
            .foregroundStyle(isHighlighted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .frame(width: Metrics.nowPlayingActionSize, height: Metrics.nowPlayingActionSize)
    }
}
