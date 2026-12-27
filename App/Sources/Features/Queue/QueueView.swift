import PlayerCore
import SwiftUI

/// The play queue in the inspector (docs/research/android-ui.md B8.1): active order, current item
/// highlighted and followed, double-click to play, reorder, drop songs in, remove with undo. The stack button
/// switches to the list of all queues (docs/design/queues.md).
struct QueueView: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(AppSettings.self) private var settings
    @Environment(Navigator.self) private var navigator
    @Environment(\.undoManager) private var undoManager
    @State private var selection: Set<QueueItem.ID> = []
    /// When the user last scrolled the list; auto-follow waits 3 s after that.
    @State private var lastUserScroll = Date.distantPast
    @State private var trashRequest: [Track.ID]?
    /// Total length of the queue, recomputed only when the queue or library changes (not per render).
    @State private var totalDuration: TimeInterval = 0

    var body: some View {
        let items = player.queue.activeItems
        VStack(spacing: 0) {
            header(items)
            Divider()
            if navigator.showsQueueList {
                QueueListView(activeDuration: totalDuration)
            } else if items.isEmpty {
                ContentUnavailableView(
                    "Queue Is Empty", systemImage: "list.bullet",
                    description: Text("Double-click a song, or use Play Next or Add to Queue.")
                )
                .frame(maxHeight: .infinity)
                .dropDestination(for: TrackDragPayload.self) { payloads, _ in
                    insert(payloads, at: 0)
                }
            } else {
                list(items)
            }
        }
    }

    // MARK: Header

    private func header(_ items: [QueueItem]) -> some View {
        let showsList = navigator.showsQueueList
        return HStack(spacing: 8) {
            Button { navigator.showsQueueList.toggle() } label: {
                Image(systemName: "square.stack")
                    .foregroundStyle(showsList ? Color.accentColor : .secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help(showsList ? "Show the Playing Queue" : "Show All Queues")
            .accessibilityLabel("All Queues")
            .accessibilityValue(showsList ? "Shown" : "Hidden")
            .accessibilityIdentifier("queue.showAll")
            VStack(alignment: .leading, spacing: 2) {
                Text(showsList ? String(localized: "Queues") : player.activeQueue?.name ?? QueueSummary.firstQueueName)
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityIdentifier("queue.name")
                Text(showsList ? Formatting.queueCount(player.queues.count)
                     : Formatting.queueSummary(count: items.count, duration: totalDuration, isEdited: player.activeQueue?.isEdited == true))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("queue.summary")
            }
            Spacer()
            if showsList {
                Button { Task { await player.newQueue() } } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("New Queue")
                    .accessibilityLabel("New Queue")
            } else {
                Menu {
                    Button("Save as Playlist…", systemImage: "text.badge.plus") {
                        let trackIDs = items.map(\.trackID)
                        Task { await app.newPlaylist(with: trackIDs) }
                    }
                    .disabled(items.isEmpty)
                    Button("Rename Queue…", systemImage: "pencil") { navigator.queueToRename = player.activeQueue }
                    Button("Show in Library", systemImage: "arrow.forward.circle") { app.showInLibrary(player.activeQueue) }
                        .disabled(QueueSource.destination(forKey: player.activeQueue?.source) == nil)
                    Divider()
                    Button("Clear Queue", systemImage: "xmark.bin") { remove(Set(items.map(\.id)), actionName: "Clear Queue") }
                        .disabled(items.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Queue Actions")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .task(id: SummaryKey(
            generation: player.queueGeneration, count: items.count, first: items.first?.id, last: items.last?.id,
            libraryCount: app.library.tracksByID.count
        )) {
            totalDuration = items.reduce(0) { $0 + (app.track($1.trackID)?.duration ?? 0) }
        }
    }

    /// Cheap fingerprint of the queue and library for refreshing the cached total.
    private struct SummaryKey: Hashable {
        let generation: Int
        let count: Int
        let first: QueueItem.ID?
        let last: QueueItem.ID?
        let libraryCount: Int
    }

    // MARK: List

    private func list(_ items: [QueueItem]) -> some View {
        ScrollViewReader { proxy in
            // Observable environment objects are read here, never inside rows: List cells can be
            // rendered without them.
            let currentID = player.currentItem?.id
            let isPlaying = player.isPlaying
            let showsArtwork = settings.showsArtworkInLists
            let unplayable = player.unplayableTrackIDs
            let favorites = playlists.favoriteTrackIDs
            List(selection: $selection) {
                ForEach(items) { item in
                    let track = app.track(item.trackID)
                    QueueRow(
                        track: track,
                        isCurrent: item.id == currentID,
                        isPlaying: item.id == currentID && isPlaying, // other rows don't change on play/pause
                        showsArtwork: showsArtwork,
                        isUnplayable: track.map { unplayable.contains($0.id) || $0.isMissing } ?? true,
                        isFavorite: favorites.contains(item.trackID)
                    )
                        .swipeActions(edge: .trailing) {
                            Button("Remove", systemImage: "minus.circle", role: .destructive) { remove([item.id]) }
                        }
                }
                .onMove { source, destination in player.moveQueueItems(fromOffsets: source, toOffset: destination) }
                .dropDestination(for: TrackDragPayload.self) { payloads, index in
                    insert(payloads, at: index)
                }
            }
            .listStyle(.inset)
            .alternatingRowBackgrounds(.disabled)
            .contextMenu(forSelectionType: QueueItem.ID.self) { ids in
                SongContextMenu(
                    trackIDs: orderedItems(ids).map(\.trackID), context: .queue,
                    onPlay: { playFirst(ids) }, onRemove: { remove(ids) }
                )
                .menuEnvironment(app, trash: TrashAction { trashRequest = $0 })
            } primaryAction: { ids in
                play(ids)
            }
            .trashConfirmation($trashRequest)
            .focusedValue(\.selectedSongs, selection.isEmpty ? nil : orderedItems(selection).map(\.trackID))
            .onDeleteCommand { remove(selection) }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating || phase == .tracking { lastUserScroll = .now }
            }
            .onAppear { scrollToCurrent(proxy, animated: false, force: true) }
            .onChange(of: player.currentItem?.id) { scrollToCurrent(proxy, animated: true) }
            .onChange(of: player.queueGeneration) { scrollToCurrent(proxy, animated: false, force: true) }
            .accessibilityIdentifier("queue.list")
        }
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy, animated: Bool, force: Bool = false) {
        guard let current = player.currentItem?.id else { return }
        guard force || Date.now.timeIntervalSince(lastUserScroll) > 3 else { return }
        let anchor = UnitPoint(x: 0.5, y: 0.25)
        if animated {
            withAnimation { proxy.scrollTo(current, anchor: anchor) }
        } else {
            proxy.scrollTo(current, anchor: anchor)
        }
    }

    // MARK: Actions

    /// The given items in queue order.
    private func orderedItems(_ ids: Set<QueueItem.ID>) -> [QueueItem] {
        player.queue.activeItems.filter { ids.contains($0.id) }
    }

    /// Double-click / Return: jump to the item (toggles play/pause on the current one).
    private func play(_ ids: Set<QueueItem.ID>) {
        guard let id = orderedItems(ids).first?.id else { return }
        if id == player.currentItem?.id {
            player.togglePlayPause()
        } else {
            player.skip(to: id)
        }
    }

    /// Menu "Play": jump to the first chosen item and play.
    private func playFirst(_ ids: Set<QueueItem.ID>) {
        guard let id = orderedItems(ids).first?.id else { return }
        if id != player.currentItem?.id { player.skip(to: id) }
        if !player.isPlaying { player.resume() }
    }

    /// Removes items with undo ("Undo Remove from Queue" / "Undo Clear Queue").
    private func remove(_ ids: Set<QueueItem.ID>, actionName: LocalizedStringResource = "Remove from Queue") {
        guard !ids.isEmpty else { return }
        let removed = player.removeFromQueue(ids)
        selection.subtract(ids)
        if let undoManager {
            Self.registerUndo(of: removed, ids: ids, actionName: String(localized: actionName), player: player, undoManager: undoManager)
        }
    }

    /// Undo restores the items and registers a redo that removes them again (which registers its own
    /// undo), so undo/redo can alternate any number of times.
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

    /// Appends dropped songs, then moves them to the drop position.
    private func insert(_ payloads: [TrackDragPayload], at index: Int) {
        let trackIDs = payloads.flatMap(\.trackIDs)
        guard !trackIDs.isEmpty else { return }
        let before = player.queue.activeItems.count
        player.addToQueue(trackIDs)
        let after = player.queue.activeItems.count
        guard after > before, index < before else { return }
        player.moveQueueItems(fromOffsets: IndexSet(before..<after), toOffset: index)
    }
}

/// One queue row: artwork, title, "Artist · 3:25". The current item is tinted, with a playing glyph.
/// Takes plain values only (no observable environment objects inside List cells).
private struct QueueRow: View {
    let track: Track?
    let isCurrent: Bool
    let isPlaying: Bool
    let showsArtwork: Bool
    let isUnplayable: Bool
    let isFavorite: Bool

    var body: some View {
        HStack(spacing: 8) {
            if showsArtwork {
                ArtworkView(track: track, size: 32, cornerRadius: 4)
                    .overlay {
                        if isCurrent {
                            ZStack {
                                Color.black.opacity(0.35)
                                Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white)
                            }
                            .clipShape(.rect(cornerRadius: 4))
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(track?.displayTitle ?? String(localized: "Unknown Song"))
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .lineLimit(1)
                    if isFavorite { FavoriteMark() }
                }
                Text(Formatting.subtitle(Formatting.artistName(track?.artist), track.map { Formatting.duration($0.duration) }))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isUnplayable {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help("This song can’t be played.")
                    .accessibilityLabel("Can’t be played")
            }
        }
        .frame(height: 44)
        .listRowBackground(
            isCurrent ? RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.12)).padding(.horizontal, 6) : nil
        )
        .accessibilityElement(children: .combine)
        .accessibilityValue(isCurrent ? Text(isPlaying ? "Now Playing" : "Paused") : Text(""))
    }
}
