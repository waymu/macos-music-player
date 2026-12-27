import PlayerCore
import SwiftUI

extension FocusedValues {
    /// Songs selected in the focused song list (song tables, folder table, queue). File › Get Info (⌘I) and
    /// Show in Finder (⇧⌘R) act on them, falling back to the current song, so the shortcuts shown in song
    /// context menus do what the menu says.
    @Entry var selectedSongs: [Track.ID]?
    /// The focused list's Move to Trash confirmation, for Song › Move to Trash… (⌘⌫): the same alert as its
    /// context menu.
    @Entry var trashSongs: TrashAction?
    /// The loop editor's waveform in the key window (the Loops panel's strip or the Edit Loops window), for the Loops
    /// menu (docs/design/loop-waveform-editor.md §5.1).
    @Entry var loopWaveform: LoopWaveformController?
}
