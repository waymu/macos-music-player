import Foundation

/// What a queue delete or merge changed, for ⌘Z (docs/design/queues.md).
public struct QueueEditUndo: Sendable, Equatable {
    /// The queues the edit touched, as they were before it (removed queues and a merge target).
    let snapshots: [QueueSnapshot]
    /// The active queue before the edit.
    let activeQueueID: QueueSummary.ID
}

/// Deleting and merging queues, both undoable.
public extension PlayerController {
    /// Deletes queues. Deleting the playing queue stops playback and makes the most recently used remaining
    /// queue active, paused. The last queue can't be deleted: if `ids` covers every queue, the active one is
    /// kept and emptied. Returns what ``undoQueueEdit(_:)`` needs, or `nil` if nothing changed.
    @discardableResult
    func deleteQueues(_ ids: Set<QueueSummary.ID>) async -> QueueEditUndo? {
        var doomed = queues.map(\.id).filter(ids.contains)
        guard !doomed.isEmpty else { return nil }
        let emptied: QueueSummary.ID? = doomed.count == queues.count ? activeQueueID : nil
        doomed.removeAll { $0 == emptied }
        guard let snapshots = await snapshots(of: doomed + (emptied.map { [$0] } ?? [])) else { return nil }
        let undo = QueueEditUndo(snapshots: snapshots, activeQueueID: activeQueueID)

        if doomed.contains(activeQueueID), let fallback = recentQueues.first(where: { !doomed.contains($0.id) }) {
            await switchQueue(to: fallback.id, autoplay: false)
        }
        if emptied != nil { clearQueue() }
        await removeQueues(doomed)
        Log.playback.notice("Deleted \(doomed.count, privacy: .public) queue(s)")
        return undo
    }

    /// Merges `sourceIDs` into `targetID`: their songs are appended to the target in play order, skipping songs
    /// the target already has, and the merged queues are removed. The target keeps its name, current song and
    /// position. If the playing queue is merged away, playback stops and the target becomes active.
    @discardableResult
    func mergeQueues(_ sourceIDs: [QueueSummary.ID], into targetID: QueueSummary.ID) async -> QueueEditUndo? {
        var sources: [QueueSummary.ID] = []
        for id in sourceIDs where id != targetID && !sources.contains(id) && queues.contains(where: { $0.id == id }) {
            sources.append(id)
        }
        guard !sources.isEmpty, queues.contains(where: { $0.id == targetID }),
              let snapshots = await snapshots(of: [targetID] + sources)
        else { return nil }
        let undo = QueueEditUndo(snapshots: snapshots, activeQueueID: activeQueueID)

        var have = Set(snapshots[0].queue.items.map(\.trackID))
        var added: [Track.ID] = []
        for source in snapshots.dropFirst() {
            let order = source.state.isShuffled ? source.queue.shuffledItems : source.queue.items
            for item in order where tracks[item.trackID] != nil && have.insert(item.trackID).inserted {
                added.append(item.trackID)
            }
        }
        guard snapshots[0].queue.items.count + added.count <= PlayQueue.maxItems else {
            reportQueueFailure(QueueError.tooManyItems)
            return nil
        }

        if sources.contains(activeQueueID) { await switchQueue(to: targetID, autoplay: false) }
        if activeQueueID == targetID {
            if !added.isEmpty { addToQueue(added) }
        } else if !added.isEmpty {
            var target = snapshots[0]
            var nextID = target.queue.items.map(\.id).max() ?? 0 // ids are per queue
            let items = added.map { trackID in
                nextID += 1
                return QueueItem(id: nextID, trackID: trackID)
            }
            target.queue.items += items
            target.queue.shuffledItems += items
            target.dateModified = .now // a merge edits its target
            do {
                try await database.restoreQueues([target])
            } catch {
                reportQueueFailure(error)
                return nil
            }
        }
        await removeQueues(sources)
        Log.playback.notice("Merged \(sources.count, privacy: .public) queue(s) into queue \(targetID, privacy: .public): \(added.count, privacy: .public) songs added")
        return undo
    }

    /// Puts back the queues a delete or merge changed, and the queue that was active (paused).
    func undoQueueEdit(_ undo: QueueEditUndo) async {
        await flushQueueSave()
        do {
            try await database.restoreQueues(undo.snapshots)
        } catch {
            reportQueueFailure(error)
            return
        }
        await refreshQueues()
        // Restore the active queue in memory first, so a switch below parks the restored state, not the edited one.
        if let active = undo.snapshots.first(where: { $0.id == activeQueueID }) {
            let loaded = loadedItemID
            install(active.queue, state: active.state)
            if queue.currentItemID != loaded { prepareCurrent(autoplay: isPlaying) } else { updateNextItem() }
        }
        if activeQueueID != undo.activeQueueID {
            await switchQueue(to: undo.activeQueueID, autoplay: false)
        }
    }
}

extension PlayerController {
    /// Each queue as it is now: the active one from memory, the others from the database.
    private func snapshots(of ids: [QueueSummary.ID]) async -> [QueueSnapshot]? {
        await flushQueueSave()
        var result: [QueueSnapshot] = []
        for id in ids {
            if id == activeQueueID, let summary = activeQueue {
                var positions = resumePositions
                if let loaded = loadedItemID { positions.save(output.currentTime, for: loaded) }
                result.append(QueueSnapshot(
                    id: id, name: summary.name, dateCreated: summary.dateCreated, dateUsed: .now, source: summary.source,
                    queue: StoredQueue(queueID: id, items: queue.items, shuffledItems: queue.shuffledItems),
                    state: SavedQueueState(currentItemID: queue.currentItemID, isShuffled: queue.isShuffled, resumePositions: positions),
                    dateModified: summary.dateModified
                ))
            } else {
                do {
                    guard let snapshot = try await database.loadQueueSnapshot(id) else { continue }
                    result.append(snapshot)
                } catch {
                    reportQueueFailure(error)
                    return nil
                }
            }
        }
        return result
    }

    /// Deletes inactive queues from the database and the list.
    private func removeQueues(_ ids: [QueueSummary.ID]) async {
        let ids = ids.filter { $0 != activeQueueID }
        await flushQueueSave() // a switch's parking write must land before the delete
        do {
            try await database.deleteQueues(ids)
        } catch {
            reportQueueFailure(error)
        }
        await refreshQueues()
    }
}
