import PlayerCore
import SwiftUI

/// Trailing panel with the Now Playing, Queue, Lyrics and Loops tabs (docs/research/android-ui.md B8, ab-repeat.md §5;
/// deep pass MP-9).
struct InspectorView: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        VStack(spacing: 0) {
            // Symbols, named by help tags and VoiceOver: four text labels need 271 pt, the inspector can be 236 pt
            // wide inside.
            Picker("Inspector", selection: $navigator.inspectorTab) {
                ForEach(InspectorTab.allCases, id: \.self) { tab in
                    Label(tab.title, systemImage: tab.symbol)
                        .labelStyle(.iconOnly)
                        .help(tab.title)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .accessibilityIdentifier("inspector.tabs")
            Divider()
            Group {
                switch navigator.inspectorTab {
                case .nowPlaying: NowPlayingView()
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
