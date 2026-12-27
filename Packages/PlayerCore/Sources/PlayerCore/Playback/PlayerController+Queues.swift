import Foundation

/// Multiple queues (docs/design/queues.md). Playing from a list plays in that list's queue, creating it the
/// first time; one queue is active, and switching saves it where it is and loads the other where it was left.
/// Play Next, Add to Queue, reorder and the rest work on the active queue.
public extension PlayerController {
    /// The active queue's summary.
    var activeQueue: QueueSummary? { queues.first { $0.id == activeQueueID } }

    /// Queues for display: the active one first, then the most recently used.
    var recentQueues: [QueueSummary] {
        queues.filter { $0.id == activeQueueID } + queues.filter { $0.id != activeQueueID }.sorted { $0.dateUsed > $1.dateUsed }
    }

    /// Plays a list (album, folder, playlist, Songs, …) in its own queue (docs/design/queues.md, Decisions 1a–1c).
    ///
    /// - The list's **unedited** queue (found by `source.key`; the active one first) becomes active. If it holds
    ///   exactly the list as it is now, playback jumps to the chosen song and the queue keeps its order, shuffled
    ///   or not. Otherwise it's refilled from `trackIDs`, keeping its shuffle mode.
    /// - A queue the user **edited** is never refilled: the list gets a new queue and the edited one stays as it
    ///   is (deep pass QM-6; user decision 12).
    /// - With no unedited queue for the list, an empty active queue is filled, or a new queue named
    ///   `source.name` is created.
    /// - Parameter index: The chosen song; `nil` plays from the start (shuffled: a fresh random order).
    func play(_ trackIDs: [Track.ID], startingAt index: Int? = nil, in source: QueueSource, shuffled: Bool = false) async {
        // Checked before any queue is created or switched, so playing can't stop or leave an empty queue behind
        // (OUR-QM-11): an empty list is the only list that can't be queued; a list longer than the limit plays
        // the songs around the chosen one (PlayQueue.window).
        let known = knownTracks(trackIDs)
        guard !known.isEmpty else { return }
        if let key = source.key, let existing = recentQueues.first(where: { $0.source == key && !$0.isEdited }) {
            if existing.id != activeQueueID { await switchQueue(to: existing.id, autoplay: false) }
            guard activeQueueID == existing.id else { return }
            if !shuffled, jumpIfUnchanged(known, list: trackIDs, at: index) { return }
        } else if queue.isEmpty, let active = activeQueue {
            let name = Self.isDefaultQueueName(active.name) || active.source != nil ? source.name : active.name
            do {
                try await database.retargetQueue(active.id, name: name, source: source.key)
                if let i = queues.firstIndex(where: { $0.id == active.id }) {
                    queues[i].name = name
                    queues[i].source = source.key
                    queues[i].dateModified = nil
                }
            } catch {
                reportQueueFailure(error)
            }
        } else {
            guard await createQueue(named: source.name, source: source.key, activate: true) != nil else { return }
        }
        if shuffled { shuffleAndPlay(trackIDs) } else { play(trackIDs, startingAt: index) }
    }

    /// Makes another queue active. `autoplay` `nil` keeps the play state: if music was playing, the other queue
    /// plays on from where it was left. Switches are serialized; ids that no longer exist are ignored.
    func switchQueue(to id: QueueSummary.ID, autoplay: Bool? = nil) async {
        let previous = queueSwitchTask
        let task = Task { [weak self] in
            await previous?.value
            await self?.performSwitch(to: id, autoplay: autoplay)
        }
        queueSwitchTask = task
        await task.value
    }

    /// Creates an empty queue ("Queue N" unless named) and makes it active.
    @discardableResult
    func newQueue(named name: String? = nil) async -> QueueSummary.ID? {
        await createQueue(named: Self.cleanQueueName(name) ?? Self.defaultQueueName(existing: queues.map(\.name)), source: nil, activate: true)
    }

    /// Renames a queue; blank names are ignored.
    func renameQueue(_ id: QueueSummary.ID, to name: String) async {
        guard let name = Self.cleanQueueName(name), queues.contains(where: { $0.id == id }) else { return }
        do {
            try await database.renameQueue(id, to: name)
            if let index = queues.firstIndex(where: { $0.id == id }) { queues[index].name = name }
        } catch {
            reportQueueFailure(error)
        }
    }

    /// Reloads the queue list with song counts and durations as saved.
    func refreshQueues() async {
        await flushQueueSave()
        do {
            queues = try await database.fetchQueues()
        } catch {
            Log.playback.error("Failed to load the queue list: \(error, privacy: .public)")
        }
    }

    // MARK: Naming

    /// "Queue 2", "Queue 3", …: the lowest number not already used by a queue named that way.
    static func defaultQueueName(existing: [String]) -> String {
        let taken = Set(existing)
        var number = 2
        while taken.contains(String(localized: "Queue \(number)")) { number += 1 }
        return String(localized: "Queue \(number)")
    }

    /// Names the app gave a queue itself (not the user): the migrated queue's and "Queue N".
    static func isDefaultQueueName(_ name: String) -> Bool {
        name == QueueSummary.firstQueueName || name.wholeMatch(of: /Queue \d+/) != nil
    }

    /// Trimmed name, or `nil` when blank.
    static func cleanQueueName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

extension PlayerController {
    /// If the active queue holds exactly the list (the same songs in the same order), plays the chosen song in it
    /// (the current song resumes) and returns `true`. A list's Play
    /// button (`index` `nil`) always starts the list afresh.
    private func jumpIfUnchanged(_ known: [Track.ID], list trackIDs: [Track.ID], at index: Int?) -> Bool {
        guard let index, trackIDs.indices.contains(index), tracks[trackIDs[index]] != nil,
              queue.items.map(\.trackID) == known
        else { return false }
        let position = trackIDs[..<index].reduce(0) { count, id in tracks[id] != nil ? count + 1 : count }
        let item = queue.items[position] // the chosen row itself, even when the list has a song twice
        if item.id == queue.currentItemID, loadedItemID == item.id {
            if !isPlaying { resume() }
        } else {
            skip(to: item.id)
        }
        return true
    }

    /// Creates a queue; with `activate`, switches to it (an empty queue: playback stops). It starts with the
    /// playing queue's shuffle mode, so a list played next shuffles with the chosen song first (user decision 14;
    /// deep pass QM-17).
    func createQueue(named name: String, source: String?, activate: Bool) async -> QueueSummary.ID? {
        do {
            let id = try await database.createQueue(named: name, source: source, isShuffled: queue.isShuffled)
            queues.append(QueueSummary(id: id, name: name, dateCreated: .now, dateUsed: .now, source: source, songCount: 0, totalDuration: 0))
            Log.playback.notice("Created queue \(id, privacy: .public)")
            if activate { await switchQueue(to: id, autoplay: false) }
            return id
        } catch {
            reportQueueFailure(error)
            return nil
        }
    }

    /// The switch itself. All in-memory changes happen in one main-actor step after the incoming queue has
    /// been read, so a crash or an interleaved edit can't leave two queues mixed (docs/design/queues.md).
    private func performSwitch(to id: QueueSummary.ID, autoplay: Bool?) async {
        guard id != activeQueueID, queues.contains(where: { $0.id == id }) else { return }
        // Pending saves land first. One that's scheduled during the switch still goes to its own queue's rows
        // (saves carry their queue id), so nothing can mix two queues.
        await flushQueueSave()
        guard id != activeQueueID else { return }
        let wasPlaying = isPlaying
        if let loaded = loadedItemID { resumePositions.save(output.currentTime, for: loaded) }
        let outgoing = StoredQueue(queueID: activeQueueID, items: queue.items, shuffledItems: queue.shuffledItems)
        let outgoingState = SavedQueueState(currentItemID: queue.currentItemID, isShuffled: queue.isShuffled, resumePositions: resumePositions)
        let incoming: (queue: StoredQueue, state: SavedQueueState)
        do {
            guard let switched = try await database.switchQueue(parking: outgoing, state: outgoingState, to: id) else {
                queues.removeAll { $0.id == id }
                return
            }
            incoming = switched
        } catch {
            reportQueueFailure(error)
            return
        }
        let now = Date.now
        if let index = queues.firstIndex(where: { $0.id == outgoing.queueID }) {
            queues[index].dateUsed = now
            queues[index].songCount = outgoing.items.count
        }
        if let index = queues.firstIndex(where: { $0.id == id }) { queues[index].dateUsed = now }
        activeQueueID = id
        state.activeQueueID = id
        install(incoming.queue, state: incoming.state)
        prepareCurrent(autoplay: autoplay ?? wasPlaying)
        let count = queue.count
        Log.playback.notice("Switched to queue \(id, privacy: .public): \(count, privacy: .public) songs")
    }

    /// Puts a queue's items and saved state in place as the active queue (without loading the output).
    func install(_ stored: StoredQueue, state saved: SavedQueueState) {
        queue = PlayQueue(items: stored.items, shuffledItems: stored.shuffledItems, currentItemID: saved.currentItemID, isShuffled: saved.isShuffled)
        resumePositions = saved.resumePositions
        queueGeneration += 1
        persistPlayerState()
        dropUnknownTracksFromQueue()
    }
}
