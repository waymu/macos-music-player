import PlayerCore
import SwiftUI

/// The track list (docs/design/v2-simple.md §1.3): every audio file under the selected folder, in Finder's order walked
/// depth-first, by name only. Double-click or Return plays a track, then the ones after it in this list, across
/// subfolders.
struct TrackListView: View {
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser
    @Environment(PlayerController.self) private var player

    var body: some View {
        VStack(spacing: 0) {
            if browser.isReading {
                Text("Reading… ^[\(browser.tracks.count) file](inflect: true)")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 2)
                    .accessibilityIdentifier("tracks.reading")
            }
            TrackTable(
                tracks: browser.tracks, folder: browser.selection, isReading: browser.isReading,
                playingID: player.currentTrack?.id, unplayable: player.unplayable,
                label: browser.selectedName ?? String(localized: "Files"), scrollTarget: browser.scrollTarget,
                play: { await app.play($0) }, reachedTarget: { browser.scrollTarget = nil }, scrolled: { browser.listScrolled(top: $0) }
            )
        }
        // A file that's gone (moved or deleted): the list is read again (§3).
        .onChange(of: player.lastFailure) { _, failure in if failure?.isMissing == true { browser.refresh() } }
    }
}
