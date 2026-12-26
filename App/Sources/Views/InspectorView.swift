import PlayerCore
import SwiftUI

/// Trailing panel with the Queue, Lyrics and Loops tabs (docs/research/android-ui.md B8, ab-repeat.md §5).
struct InspectorView: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        VStack(spacing: 0) {
            Picker("Inspector", selection: $navigator.inspectorTab) {
                Text("Queue").tag(InspectorTab.queue)
                Text("Lyrics").tag(InspectorTab.lyrics)
                Text("Loops").tag(InspectorTab.loops)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .accessibilityIdentifier("inspector.tabs")
            Divider()
            Group {
                switch navigator.inspectorTab {
                case .queue: QueueView()
                case .lyrics: LyricsView()
                case .loops: LoopsPanel()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Stability guard: the inspector's content must not raise the split view's minimum size.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }
}
