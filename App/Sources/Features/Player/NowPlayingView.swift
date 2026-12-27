import PlayerCore
import SwiftUI

/// The inspector's Now Playing tab (deep pass MP-9, theme T-P1): big artwork, title and artist, and an action row
/// (favorite, Sleep Timer, Equalizer, the song menu). The tab plumbing (``InspectorTab/nowPlaying``, View › Show Now
/// Playing ⌥⌘P, ``SleepTimerMenuItems``) is in place; the view itself is the UI polish owner's, and this is its
/// placeholder.
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        if let track = player.currentTrack {
            VStack(spacing: 6) {
                Text(track.displayTitle).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                Text(Formatting.artistName(track.artist)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("nowPlaying")
        } else {
            ContentUnavailableView("Not Playing", systemImage: InspectorTab.nowPlaying.symbol)
                .accessibilityIdentifier("nowPlaying")
        }
    }
}
