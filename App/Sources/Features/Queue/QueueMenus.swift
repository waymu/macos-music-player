import AppKit
import PlayerCore
import SwiftUI

/// Controls › Queues (docs/design/queues.md): the recent queues (checkmark on the active one), New Queue,
/// Show All Queues, and Rename / Delete for the active queue. Takes plain objects: it lives in the menu bar.
struct QueueMenuItems: View {
    let app: AppModel
    let player: PlayerController
    let navigator: Navigator
    static let recentCount = 10

    var body: some View {
        ForEach(player.recentQueues.prefix(Self.recentCount)) { queue in
            Toggle(queue.name, isOn: Binding(
                get: { queue.id == player.activeQueueID },
                set: { if $0 { Task { await player.switchQueue(to: queue.id) } } }
            ))
        }
        Divider()
        Button("New Queue") { Task { await player.newQueue() } }
            .keyboardShortcut("n", modifiers: [.command, .option])
        Button("Show All Queues") { navigator.showQueueList() }
        Divider()
        Button("Rename Queue…") { navigator.queueToRename = player.activeQueue }
            .disabled(player.activeQueue == nil)
        // Also in the queue header's "…": the menu bar has every action (UI polish #10).
        Button("Save Queue as Playlist…") { Task { await app.saveQueueAsPlaylist(player.activeQueueID) } }
            .disabled(player.queue.activeItems.isEmpty)
        Button("Clear Queue") {
            QueueEdits.removeItems(
                Set(player.queue.activeItems.map(\.id)), actionName: String(localized: "Clear Queue"),
                player: player, undoManager: NSApp.keyWindow?.undoManager
            )
        }
        .disabled(player.queue.activeItems.isEmpty)
        Button("Delete Queue") {
            QueueEdits.delete([player.activeQueueID], player: player, undoManager: NSApp.keyWindow?.undoManager)
        }
    }
}

/// Queue deletes, merges and item removals with Undo/Redo (the edits themselves are in PlayerCore).
enum QueueEdits {
    /// Removes items from the active queue ("Remove from Queue", "Clear Queue"). Undo restores them and registers a
    /// redo that removes them again (which registers its own undo), so undo and redo can alternate any number of times.
    static func removeItems(_ ids: Set<QueueItem.ID>, actionName: String, player: PlayerController, undoManager: UndoManager?) {
        guard !ids.isEmpty else { return }
        let removed = player.removeFromQueue(ids)
        guard let undoManager else { return }
        registerUndo(of: removed, ids: ids, actionName: actionName, player: player, undoManager: undoManager)
    }

    private static func registerUndo(
        of removed: RemovedQueueItems, ids: Set<QueueItem.ID>, actionName: String,
        player: PlayerController, undoManager: UndoManager
    ) {
        undoManager.registerUndo(withTarget: player) { player in
            player.restoreQueueItems(removed)
            undoManager.registerUndo(withTarget: player) { player in
                let again = player.removeFromQueue(ids)
                registerUndo(of: again, ids: ids, actionName: actionName, player: player, undoManager: undoManager)
            }
            undoManager.setActionName(actionName)
        }
        undoManager.setActionName(actionName)
    }

    static func delete(_ ids: Set<QueueSummary.ID>, player: PlayerController, undoManager: UndoManager?) {
        let name = ids.count == 1 ? String(localized: "Delete Queue") : String(localized: "Delete Queues")
        perform(name, player: player, undoManager: undoManager) { await player.deleteQueues(ids) }
    }

    /// Merges `sources` into `target` (the first-selected queue, or the one dropped onto).
    static func merge(_ sources: [QueueSummary.ID], into target: QueueSummary.ID, player: PlayerController, undoManager: UndoManager?) {
        perform(String(localized: "Merge Queues"), player: player, undoManager: undoManager) {
            await player.mergeQueues(sources, into: target)
        }
    }

    /// Runs `edit`, then registers its undo; undoing registers a redo that runs the edit again.
    private static func perform(
        _ name: String, player: PlayerController, undoManager: UndoManager?,
        edit: @escaping @MainActor () async -> QueueEditUndo?
    ) {
        Task {
            guard let undo = await edit(), let undoManager else { return }
            undoManager.registerUndo(withTarget: player) { player in
                // Registered while undoing, so this becomes the redo.
                undoManager.registerUndo(withTarget: player) { player in
                    perform(name, player: player, undoManager: undoManager, edit: edit)
                }
                undoManager.setActionName(name)
                Task { await player.undoQueueEdit(undo) }
            }
            undoManager.setActionName(name)
        }
    }
}

extension View {
    /// Hosts the Rename Queue sheet requested through the navigator.
    func queueManagementDialogs(player: PlayerController, navigator: Navigator) -> some View {
        modifier(QueueManagementDialogs(player: player, navigator: navigator))
    }
}

private struct QueueManagementDialogs: ViewModifier {
    let player: PlayerController
    @Bindable var navigator: Navigator

    func body(content: Content) -> some View {
        content
            .sheet(item: $navigator.queueToRename) { queue in
                QueueRenameSheet(name: queue.name) { name in
                    Task { await player.renameQueue(queue.id, to: name) }
                }
            }
    }
}

/// "Rename Queue" sheet: one text field; Rename is disabled while the name is blank.
private struct QueueRenameSheet: View {
    @State var name: String
    let rename: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename Queue")
                .font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(commit)
                .accessibilityIdentifier("queue.renameField")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isBlank)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    private var isBlank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func commit() {
        guard !isBlank else { return }
        rename(name)
        dismiss()
    }
}
