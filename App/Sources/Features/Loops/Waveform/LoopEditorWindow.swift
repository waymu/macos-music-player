import PlayerCore
import SwiftUI

/// The Edit Loops… window (docs/design/loop-waveform-editor.md §2.2): a resizable window with the current song's
/// waveform on top and its loops below, next to the main window (transport, library and the panel stay usable).
/// It follows the current song like the panel and shares the loops and the selected loop with it; its zoom, draft
/// and selected edge are its own. It isn't reopened at launch, so launch never starts a decode.
struct LoopEditorWindow: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        Group {
            if let track = player.currentTrack {
                LoopsTrackPanel(track: track, surface: .window)
                    .id(track.id)
            } else {
                ContentUnavailableView("Not Playing", systemImage: LoopsStyle.symbol, description: Text("Play a song to add loops to it."))
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        .navigationTitle("Loops")
        .navigationSubtitle(player.currentTrack?.displayTitle ?? "")
        .onChange(of: player.currentTrack?.id) { _, trackID in
            if let selected = LoopsSession.shared.selection, selected.trackID != trackID { LoopsSession.shared.clearSelection() }
        }
    }
}
