import PlayerCore
import SwiftUI

/// The scrolling list of loops (spec §5.2): single selection, Return / double-click plays, ⌫ deletes,
/// context menu, trailing swipe to delete, and auto-follow of the playing loop.
struct LoopsList: View {
    /// Loops in list order (kept while an editor is open; see ``LoopsPanel``).
    let sections: [LoopSection]
    @Binding var selection: LoopSection.ID?
    let target: LoopEditTarget
    let focus: FocusState<LoopField?>.Binding
    let confirmDeleteAll: () -> Void

    @Environment(PlayerController.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollMemory = ScrollMemory()

    var body: some View {
        let loops = player.currentLoops
        let activeID = player.activeLoopSectionID
        let liveID = nextLoopID(after: activeID, in: loops)
        let playbackIndex = Dictionary(uniqueKeysWithValues: (loops?.sections ?? []).enumerated().map { ($1.id, $0) })
        ScrollViewReader { proxy in
            List(selection: $selection) {
                ForEach(Array(sections.enumerated()), id: \.element.id) { offset, section in
                    LoopRow(
                        section: section,
                        index: offset,
                        name: LoopText.name(of: section, position: offset + 1),
                        defaultName: LoopText.defaultName(position: offset + 1),
                        playbackIndex: playbackIndex[section.id] ?? offset,
                        isSelected: selection == section.id,
                        isActive: activeID == section.id,
                        isLive: activeID == section.id || liveID == section.id,
                        target: target,
                        focus: focus,
                        rename: { rename(section.id) }
                    )
                    .listRowBackground(activeID == section.id ? playingBackground : nil)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) { delete(section.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .animation(reduceMotion ? nil : .default, value: selection)
            .contextMenu(forSelectionType: LoopSection.ID.self) { ids in
                if let id = ids.first {
                    Button("Play Loop") { target.actions.play(id) }
                    Button("Rename") { rename(id) }
                    Divider()
                    Button("Delete Loop", role: .destructive) { delete(id) }
                    Button("Delete All Loops…", role: .destructive, action: confirmDeleteAll)
                }
            } primaryAction: { ids in
                if let id = ids.first { target.actions.play(id) }
            }
            .onDeleteCommand {
                if let selection { delete(selection) }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .tracking || phase == .decelerating {
                    scrollMemory.lastUserScroll = .now
                }
            }
            .onChange(of: activeID) { _, id in
                // Auto-follow (B8.1): bring the playing loop into view unless the user just scrolled.
                guard let id, Date.now.timeIntervalSince(scrollMemory.lastUserScroll) > 3 else { return }
                if reduceMotion {
                    proxy.scrollTo(id)
                } else {
                    withAnimation { proxy.scrollTo(id) }
                }
            }
        }
    }

    private var playingBackground: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.accentColor.opacity(0.12))
            .padding(.horizontal, 10)
    }

    /// The loop after the playing one (the first one with Repeat One), whose row counts down the pause.
    private func nextLoopID(after id: LoopSection.ID?, in loops: TrackLoops?) -> LoopSection.ID? {
        guard let id, let loops, let index = loops.index(of: id) else { return nil }
        if index + 1 < loops.sections.count { return loops.sections[index + 1].id }
        return player.repeatMode == .one && loops.sections.count > 1 ? loops.sections[0].id : nil
    }

    private func delete(_ id: LoopSection.ID) {
        if selection == id { selection = nil }
        target.actions.delete(id)
    }

    /// Opens the editor and focuses its name field.
    private func rename(_ id: LoopSection.ID) {
        selection = id
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            focus.wrappedValue = .name(id)
        }
    }
}

/// When the user last scrolled the list (not observed, so scrolling doesn't re-render the list).
private final class ScrollMemory {
    var lastUserScroll = Date.distantPast
}
