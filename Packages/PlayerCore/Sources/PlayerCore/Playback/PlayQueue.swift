import Foundation

/// One entry of the play queue. The same track may be queued several times; each copy has its own id.
public struct QueueItem: Identifiable, Hashable, Sendable, Codable {
    public typealias ID = Int64
    public let id: ID
    public let trackID: Track.ID

    public init(id: ID, trackID: Track.ID) {
        self.id = id
        self.trackID = trackID
    }
}

/// What happens when a track ends.
public enum RepeatMode: Int, Sendable, Codable, CaseIterable {
    /// Play through the queue once, then stop at the first item.
    case off = 0
    /// Loop the whole queue.
    case all = 1
    /// Loop the current track.
    case one = 2
    /// Stop after the current track ("play once").
    case stopAfterCurrent = 3

    /// Next mode for the repeat button: off → all → one → off.
    /// "Stop after current" is chosen explicitly (Controls menu); the button turns it off.
    public var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one, .stopAfterCurrent: .off
        }
    }
}

/// The play queue: items in their original order plus an independent shuffled order.
///
/// A pure value type — all playback-independent queue rules live here so they can be unit tested.
/// The active order is ``shuffledItems`` when ``isShuffled`` is on, else ``items``.
public struct PlayQueue: Sendable, Equatable {
    /// Songs per queue: twice the library size we design for (50,000), so playing a whole library fits. Longer
    /// lists play a window (``window(count:startingAt:limit:)``). Sizing: docs/design/queues.md, "Song limit".
    public static let maxItems = 100_000

    /// Items in original (list) order.
    public private(set) var items: [QueueItem]
    /// The same items in shuffled order.
    public private(set) var shuffledItems: [QueueItem]
    public private(set) var currentItemID: QueueItem.ID?
    public private(set) var isShuffled: Bool
    private var lastIssuedID: QueueItem.ID

    public init() {
        self.init(items: [], shuffledItems: [], currentItemID: nil, isShuffled: false)
    }

    /// Restores a persisted queue. Invalid input (mismatched orders, unknown current id) is repaired.
    public init(items: [QueueItem], shuffledItems: [QueueItem], currentItemID: QueueItem.ID?, isShuffled: Bool) {
        self.items = items
        self.shuffledItems = Set(shuffledItems.map(\.id)) == Set(items.map(\.id)) && shuffledItems.count == items.count
            ? shuffledItems : items
        self.isShuffled = isShuffled
        self.lastIssuedID = items.map(\.id).max() ?? 0
        self.currentItemID = items.contains { $0.id == currentItemID } ? currentItemID : items.first?.id
    }

    // MARK: Queries

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    /// Items in the order they will play.
    public var activeItems: [QueueItem] { isShuffled ? shuffledItems : items }

    public var currentItem: QueueItem? {
        guard let currentItemID else { return nil }
        return items.first { $0.id == currentItemID }
    }

    /// Index of the current item in ``activeItems``.
    public var currentIndex: Int? {
        guard let currentItemID else { return nil }
        return activeItems.firstIndex { $0.id == currentItemID }
    }

    /// The item after the current one in the active order, wrapping to the first.
    /// `wrapped` is `true` when the result is at the start because the end was passed.
    public func itemAfterCurrent() -> (item: QueueItem, wrapped: Bool)? {
        let active = activeItems
        guard let index = currentIndex, !active.isEmpty else { return active.first.map { ($0, false) } }
        let nextIndex = index + 1
        return nextIndex < active.count ? (active[nextIndex], false) : (active[0], true)
    }

    /// The closest earlier item for which `isPlayable` is true; wraps to the last item when none.
    public func itemBeforeCurrent(where isPlayable: (QueueItem) -> Bool = { _ in true }) -> QueueItem? {
        let active = activeItems
        guard let index = currentIndex else { return active.last }
        if let previous = active[..<index].last(where: isPlayable) { return previous }
        return active.last
    }

    // MARK: Mutations

    /// The part of a list of `count` songs that fits in a queue (OUR-QM-11): all of it, or the `limit` songs from
    /// `start` on, moved back when `start` is near the end so the window stays full. Without `start`, the first
    /// `limit` songs.
    public static func window(count: Int, startingAt start: Int?, limit: Int = maxItems) -> Range<Int> {
        guard count > limit else { return 0..<count }
        let lower = min(max(start ?? 0, 0), count - limit)
        return lower..<(lower + limit)
    }

    /// Replaces the queue with `trackIDs` (in the given order) and makes the item at `startIndex` current.
    ///
    /// With shuffle on, a fresh shuffled order is generated and the start item is moved to its front,
    /// so the chosen track plays first and every other track follows exactly once.
    /// With `startIndex == nil`, playback starts at the first item of the active order.
    /// A list longer than ``maxItems`` isn't an error: only its ``window(count:startingAt:limit:)`` around
    /// `startIndex` is queued.
    /// - Returns: The range of `trackIDs` that was queued.
    @discardableResult
    public mutating func replace<R: RandomNumberGenerator>(
        with trackIDs: [Track.ID], startIndex: Int? = nil, using rng: inout R
    ) throws(QueueError) -> Range<Int> {
        guard !trackIDs.isEmpty else { throw .empty }
        let window = Self.window(count: trackIDs.count, startingAt: startIndex)
        items = makeItems(trackIDs[window])
        shuffledItems = items.shuffled(using: &rng)
        if let startIndex, window.contains(startIndex) {
            currentItemID = items[startIndex - window.lowerBound].id
            moveCurrentToShuffledFront()
        } else {
            currentItemID = activeItems.first?.id
        }
        return window
    }

    @discardableResult
    public mutating func replace(with trackIDs: [Track.ID], startIndex: Int? = nil) throws(QueueError) -> Range<Int> {
        var rng = SystemRandomNumberGenerator()
        return try replace(with: trackIDs, startIndex: startIndex, using: &rng)
    }

    /// Inserts tracks right after the current item in both orders ("Play Next").
    /// With an empty queue the first inserted item becomes current.
    @discardableResult
    public mutating func insertNext(_ trackIDs: [Track.ID]) throws(QueueError) -> [QueueItem] {
        guard !trackIDs.isEmpty else { throw .empty }
        guard items.count + trackIDs.count <= Self.maxItems else { throw .tooManyItems }
        let newItems = makeItems(trackIDs)
        if let current = currentItemID,
           let index = items.firstIndex(where: { $0.id == current }),
           let shuffledIndex = shuffledItems.firstIndex(where: { $0.id == current }) {
            items.insert(contentsOf: newItems, at: index + 1)
            shuffledItems.insert(contentsOf: newItems, at: shuffledIndex + 1)
        } else {
            items.insert(contentsOf: newItems, at: 0)
            shuffledItems.insert(contentsOf: newItems, at: 0)
            currentItemID = newItems.first?.id
        }
        return newItems
    }

    /// Appends tracks to the end of both orders ("Add to Queue").
    /// With an empty queue the first added item becomes current.
    @discardableResult
    public mutating func append(_ trackIDs: [Track.ID]) throws(QueueError) -> [QueueItem] {
        guard !trackIDs.isEmpty else { throw .empty }
        guard items.count + trackIDs.count <= Self.maxItems else { throw .tooManyItems }
        let newItems = makeItems(trackIDs)
        items.append(contentsOf: newItems)
        shuffledItems.append(contentsOf: newItems)
        if currentItemID == nil { currentItemID = newItems.first?.id }
        return newItems
    }

    /// Turning shuffle on reshuffles everything and puts the current item first; turning it off keeps
    /// playing from the current item in original order.
    public mutating func setShuffled<R: RandomNumberGenerator>(_ shuffled: Bool, using rng: inout R) {
        if shuffled {
            shuffledItems = items.shuffled(using: &rng)
            moveCurrentToShuffledFront()
        }
        isShuffled = shuffled
    }

    public mutating func setShuffled(_ shuffled: Bool) {
        var rng = SystemRandomNumberGenerator()
        setShuffled(shuffled, using: &rng)
    }

    /// Makes `id` the current item. Returns `false` if it is not in the queue.
    @discardableResult
    public mutating func select(_ id: QueueItem.ID) -> Bool {
        guard items.contains(where: { $0.id == id }) else { return false }
        currentItemID = id
        return true
    }

    /// Removes items. If the current item is removed, the item that followed it (in the active order)
    /// becomes current, else the first remaining item.
    /// - Returns: Information to undo the removal with ``restore(_:)``.
    @discardableResult
    public mutating func remove(_ ids: Set<QueueItem.ID>) -> RemovedQueueItems {
        let removed = RemovedQueueItems(
            items: items.enumerated().filter { ids.contains($0.element.id) }.map { .init(item: $0.element, index: $0.offset) },
            shuffled: shuffledItems.enumerated().filter { ids.contains($0.element.id) }.map { .init(item: $0.element, index: $0.offset) },
            previousCurrentItemID: currentItemID
        )
        guard !removed.items.isEmpty else { return removed }

        if let current = currentItemID, ids.contains(current) {
            let active = activeItems
            let index = active.firstIndex { $0.id == current } ?? 0
            currentItemID = active[index...].first { !ids.contains($0.id) }?.id
                ?? active.first { !ids.contains($0.id) }?.id
        }
        items.removeAll { ids.contains($0.id) }
        shuffledItems.removeAll { ids.contains($0.id) }
        return removed
    }

    /// Removes every item referring to one of `trackIDs` (e.g. tracks deleted from the library).
    @discardableResult
    public mutating func removeTracks(_ trackIDs: Set<Track.ID>) -> RemovedQueueItems {
        remove(Set(items.filter { trackIDs.contains($0.trackID) }.map(\.id)))
    }

    /// Re-inserts items removed by ``remove(_:)`` at their original places.
    public mutating func restore(_ removed: RemovedQueueItems) {
        let present = Set(items.map(\.id))
        items = Self.merging(items, with: removed.items.filter { !present.contains($0.item.id) })
        shuffledItems = Self.merging(shuffledItems, with: removed.shuffled.filter { !present.contains($0.item.id) })
        if currentItemID == nil {
            currentItemID = removed.previousCurrentItemID ?? items.first?.id
        }
    }

    /// Reorders items in the active order only (`Array.moveElements` semantics).
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        if isShuffled {
            shuffledItems.moveElements(fromOffsets: source, toOffset: destination)
        } else {
            items.moveElements(fromOffsets: source, toOffset: destination)
        }
    }

    public mutating func clear() {
        items = []
        shuffledItems = []
        currentItemID = nil
    }

    // MARK: Private

    /// Re-inserts entries at their original indices in one linear pass (entries sorted by index).
    private static func merging(_ remaining: [QueueItem], with entries: [RemovedQueueItems.Entry]) -> [QueueItem] {
        guard !entries.isEmpty else { return remaining }
        let sorted = entries.sorted { $0.index < $1.index }
        var result: [QueueItem] = []
        result.reserveCapacity(remaining.count + sorted.count)
        var next = sorted.startIndex
        var source = remaining.makeIterator()
        var pending = source.next()
        while next < sorted.endIndex || pending != nil {
            if next < sorted.endIndex, sorted[next].index <= result.count || pending == nil {
                result.append(sorted[next].item)
                next += 1
            } else if let item = pending {
                result.append(item)
                pending = source.next()
            }
        }
        return result
    }

    private mutating func makeItems(_ trackIDs: some Collection<Track.ID>) -> [QueueItem] {
        trackIDs.map { trackID in
            lastIssuedID += 1
            return QueueItem(id: lastIssuedID, trackID: trackID)
        }
    }

    private mutating func moveCurrentToShuffledFront() {
        guard let current = currentItemID, let index = shuffledItems.firstIndex(where: { $0.id == current }) else { return }
        shuffledItems.swapAt(0, index)
    }
}

public enum QueueError: Error, Equatable, LocalizedError {
    case empty
    case tooManyItems

    public var errorDescription: String? {
        switch self {
        case .empty: String(localized: "There are no songs to play.")
        case .tooManyItems: String(localized: "A queue can hold up to \(PlayQueue.maxItems.formatted()) songs.")
        }
    }
}

/// Undo information for removed queue items.
public struct RemovedQueueItems: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let item: QueueItem
        public let index: Int
    }
    public let items: [Entry]
    public let shuffled: [Entry]
    public let previousCurrentItemID: QueueItem.ID?
}
