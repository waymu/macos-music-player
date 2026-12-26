import PlayerCore
import SwiftUI

// PLACEHOLDER — owned by the player UI engineer (session macos-music-player-29), who replaces this file.

struct PlayerBar: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        HStack {
            Text(player.currentTrack?.displayTitle ?? "Not Playing")
            Spacer()
            Button(player.isPlaying ? "Pause" : "Play") { player.togglePlayPause() }
        }
        .padding(.horizontal, 12)
        .frame(height: 64)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
