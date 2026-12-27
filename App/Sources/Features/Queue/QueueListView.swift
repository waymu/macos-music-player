import CoreTransferable
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// All queues, in the Queue inspector (docs/design/queues.md): the playing one first, then the most recently
/// used. Double-click plays a queue; ⌫ deletes; select several for Merge Queues, or drag one queue onto
/// another to merge it in. Deletes and merges are undoable.
struct QueueListView: View {
    /// The active queue's total length (the header computes it from the live queue).
    let activeDuration: TimeInterval

    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var navigator
    @Environment(\.undoManager) private var undoManager
    @State private var selection: Set<QueueSummary.ID> = []
    /// The selection in the order queues were selected: the first one is the merge target.
    @State private var selectionOrder: [QueueSummary.ID] = []

    var body: some View {
        // Read observable state here, never inside rows (stability rule 1).
        let queues = player.recentQueues
        let activeID = player.activeQueueID
        let isPlaying = player.isPlaying
        let activeCount = player.queue.count
        List(selection: $selection) {
            ForEach(queues) { queue in
                let isActive = queue.id == activeID
                QueueListRow(
                    name: queue.name,
                    summary: Formatting.queueSummary(
                        count: isActive ? activeCount : queue.songCount, duration: isActive ? activeDuration : queue.totalDuration,
                        isEdited: queue.isEdited
                    ),
                    isActive: isActive, isPlaying: isActive && isPlaying
                )
                .draggable(QueueDragPayload(queueID: queue.id))
                .dropDestination(for: QueueDragPayload.self) { payloads, _ in
                    let sources = payloads.map(\.queueID).filter { $0 != queue.id }
                    guard !sources.isEmpty else { return false }
                    QueueEdits.merge(sources, into: queue.id, player: player, undoManager: undoManager)
                    return true
                }
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: QueueSummary.ID.self) { ids in
            menu(for: ids)
        } primaryAction: { ids in
            guard ids.count == 1, let id = ids.first else { return }
            play(id)
        }
        .onDeleteCommand { delete(selection) }
        .onChange(of: selection) { old, new in
            selectionOrder.removeAll { !new.contains($0) }
            selectionOrder += queues.map(\.id).filter { new.contains($0) && !old.contains($0) }
        }
        .task { await player.refreshQueues() } // counts of the other queues as saved
        .accessibilityIdentifier("queue.allQueues")
    }

    @ViewBuilder
    private func menu(for ids: Set<QueueSummary.ID>) -> some View {
        let chosen = player.recentQueues.filter { ids.contains($0.id) }
        if chosen.count == 1, let queue = chosen.first {
            Button("Play", systemImage: "play") { play(queue.id) }
            Button("Rename…", systemImage: "pencil") { navigator.queueToRename = queue }
            Button("Save as Playlist…", systemImage: "text.badge.plus") { Task { await app.saveQueueAsPlaylist(queue.id) } }
            Button("Show in Library", systemImage: "arrow.forward.circle") { app.showInLibrary(queue) }
                .disabled(QueueSource.destination(forKey: queue.source) == nil)
            Divider()
            Button("Delete Queue", systemImage: "trash") { delete(ids) }
        } else if chosen.count > 1 {
            Button("Merge Queues", systemImage: "arrow.triangle.merge") { merge(ids) }
            Divider()
            Button("Delete Queues", systemImage: "trash") { delete(ids) }
        }
    }

    /// Makes the queue active and plays it from where it was left, then shows its songs.
    private func play(_ id: QueueSummary.ID) {
        Task {
            if id == player.activeQueueID { player.resume() } else { await player.switchQueue(to: id, autoplay: true) }
            navigator.showsQueueList = false
        }
    }

    private func delete(_ ids: Set<QueueSummary.ID>) {
        guard !ids.isEmpty else { return }
        QueueEdits.delete(ids, player: player, undoManager: undoManager)
        selection.subtract(ids)
    }

    /// The first-selected queue is the target; the others are merged into it in selection order.
    private func merge(_ ids: Set<QueueSummary.ID>) {
        let ordered = selectionOrder.filter(ids.contains) + player.recentQueues.map(\.id).filter { ids.contains($0) && !selectionOrder.contains($0) }
        guard let target = ordered.first else { return }
        QueueEdits.merge(Array(ordered.dropFirst()), into: target, player: player, undoManager: undoManager)
        selection = [target]
    }
}

/// One queue: speaker glyph on the active queue, name, "12 songs · 45 min". Plain values only.
private struct QueueListRow: View {
    let name: String
    let summary: String
    let isActive: Bool
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
                .frame(width: 16)
                .opacity(isActive ? 1 : 0)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .fontWeight(isActive ? .semibold : .regular)
                    .lineLimit(1)
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 36)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isActive ? Text(isPlaying ? "Now Playing" : "Current Queue") : Text(""))
    }
}

extension UTType {
    /// In-app drag payload: a queue, dropped onto another queue to merge it in (declared in Info.plist).
    nonisolated static let queueID = UTType(exportedAs: "dev.simplemusicplayer.queue-id")
}

/// A queue being dragged onto another one in the queue list.
nonisolated struct QueueDragPayload: Codable, Transferable {
    var queueID: QueueSummary.ID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .queueID)
    }
}
