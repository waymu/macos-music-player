import Foundation
import Testing
@testable import PlayerCore

/// Deterministic RNG for shuffle tests.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("PlayQueue")
struct PlayQueueTests {
    func queue(_ tracks: [Track.ID], start: Int? = nil, shuffled: Bool = false) throws -> PlayQueue {
        var rng = SeededRandom(seed: 7)
        var q = PlayQueue()
        q.setShuffled(shuffled, using: &rng)
        try q.replace(with: tracks, startIndex: start, using: &rng)
        return q
    }

    var currentTrack: (PlayQueue) -> Track.ID? { { $0.currentItem?.trackID } }

    // MARK: Replace

    @Test func replaceKeepsListOrderAndStartsAtTappedItem() throws {
        let q = try queue([10, 20, 30], start: 1)
        #expect(q.items.map(\.trackID) == [10, 20, 30])
        #expect(currentTrack(q) == 20)
        #expect(q.currentIndex == 1)
    }

    @Test func replaceWithoutStartIndexStartsAtFirst() throws {
        let q = try queue([10, 20, 30])
        #expect(currentTrack(q) == 10)
    }

    @Test func replaceRejectsEmptyLists() throws {
        var q = PlayQueue()
        #expect(throws: QueueError.empty) { try q.replace(with: []) }
    }

    /// OUR-QM-11: a list longer than the limit queues the songs from the start item on, moved back near the end.
    @Test func windowOfALongListStartsAtTheStartItemAndStaysFull() {
        #expect(PlayQueue.window(count: 10, startingAt: 3, limit: 10) == 0..<10, "fits: all of it")
        #expect(PlayQueue.window(count: 10, startingAt: 3, limit: 4) == 3..<7)
        #expect(PlayQueue.window(count: 10, startingAt: 8, limit: 4) == 6..<10, "near the end: moved back, still full")
        #expect(PlayQueue.window(count: 10, startingAt: nil, limit: 4) == 0..<4, "no start: from the top")
        #expect(PlayQueue.window(count: 10, startingAt: 42, limit: 4) == 6..<10)
        #expect(PlayQueue.window(count: 10, startingAt: -1, limit: 4) == 0..<4)
    }

    @Test func replaceWithAListOverTheLimitQueuesItsWindow() throws {
        let tracks = (0...Int64(PlayQueue.maxItems)).map { $0 + 1 } // one too many
        var q = PlayQueue()
        let queued = try q.replace(with: tracks, startIndex: 1)
        #expect(queued == 1..<tracks.count)
        #expect(q.items.map(\.trackID) == Array(tracks.dropFirst()))
        #expect(currentTrack(q) == tracks[1])

        let shuffled = try queue(tracks, start: tracks.count - 1, shuffled: true)
        #expect(shuffled.count == PlayQueue.maxItems)
        #expect(shuffled.activeItems.first?.trackID == tracks.last, "the chosen song plays first")
        #expect(Set(shuffled.shuffledItems.map(\.trackID)) == Set(tracks.dropFirst()))
    }

    @Test func shuffledReplacePutsTappedItemFirstAndContainsEveryItemOnce() throws {
        let tracks = Array(Int64(1)...50)
        let q = try queue(tracks, start: 17, shuffled: true)
        #expect(q.activeItems.first?.trackID == 18)
        #expect(q.currentIndex == 0)
        #expect(q.activeItems.map(\.trackID).sorted() == tracks)
        #expect(q.activeItems.map(\.trackID) != tracks, "order should be shuffled")
    }

    @Test func duplicatesGetDistinctItemIDs() throws {
        let q = try queue([5, 5, 5])
        #expect(Set(q.items.map(\.id)).count == 3)
    }

    // MARK: Play next / append

    @Test func insertNextGoesRightAfterCurrentInBothOrders() throws {
        var q = try queue([1, 2, 3, 4], start: 1, shuffled: true)
        let currentShuffledIndex = try #require(q.currentIndex)
        try q.insertNext([8, 9])
        #expect(q.items.map(\.trackID) == [1, 2, 8, 9, 3, 4])
        #expect(Array(q.shuffledItems[currentShuffledIndex + 1...currentShuffledIndex + 2].map(\.trackID)) == [8, 9])
        #expect(currentTrack(q) == 2)
    }

    @Test func insertNextIntoEmptyQueueMakesFirstCurrent() throws {
        var q = PlayQueue()
        try q.insertNext([7, 8])
        #expect(q.items.map(\.trackID) == [7, 8])
        #expect(currentTrack(q) == 7)
    }

    @Test func appendAddsToEndOfBothOrders() throws {
        var q = try queue([1, 2], shuffled: true)
        try q.append([3])
        #expect(q.items.last?.trackID == 3)
        #expect(q.shuffledItems.last?.trackID == 3)
        var empty = PlayQueue()
        try empty.append([4, 5])
        #expect(currentTrack(empty) == 4)
    }

    // MARK: Shuffle

    @Test func enablingShuffleKeepsCurrentFirst() throws {
        var q = try queue(Array(1...20), start: 9)
        var rng = SeededRandom(seed: 42)
        q.setShuffled(true, using: &rng)
        #expect(q.isShuffled)
        #expect(q.activeItems.first?.trackID == 10)
        #expect(currentTrack(q) == 10)
    }

    @Test func disablingShuffleKeepsCurrentAndRestoresOriginalOrder() throws {
        var q = try queue(Array(1...20), start: 3, shuffled: true)
        var rng = SeededRandom(seed: 42)
        q.setShuffled(false, using: &rng)
        #expect(q.activeItems.map(\.trackID) == Array(1...20))
        #expect(currentTrack(q) == 4)
        #expect(q.currentIndex == 3)
    }

    // MARK: Navigation

    @Test func itemAfterCurrentWrapsAtEnd() throws {
        var q = try queue([1, 2, 3], start: 1)
        #expect(q.itemAfterCurrent()?.item.trackID == 3)
        #expect(q.itemAfterCurrent()?.wrapped == false)
        q.select(q.items[2].id)
        #expect(q.itemAfterCurrent()?.item.trackID == 1)
        #expect(q.itemAfterCurrent()?.wrapped == true)
    }

    @Test func itemBeforeCurrentSkipsUnplayableAndWrapsToLast() throws {
        let q = try queue([1, 2, 3, 4], start: 2)
        #expect(q.itemBeforeCurrent()?.trackID == 2)
        #expect(q.itemBeforeCurrent { $0.trackID != 2 }?.trackID == 1)
        #expect(q.itemBeforeCurrent { $0.trackID > 2 }?.trackID == 4, "no playable earlier item → wrap to last")
    }

    // MARK: Remove / restore

    @Test func removingCurrentSelectsFollowingItem() throws {
        var q = try queue([1, 2, 3], start: 1)
        q.remove([q.items[1].id])
        #expect(q.items.map(\.trackID) == [1, 3])
        #expect(currentTrack(q) == 3)
    }

    @Test func removingLastCurrentSelectsFirst() throws {
        var q = try queue([1, 2, 3], start: 2)
        q.remove([q.items[2].id])
        #expect(currentTrack(q) == 1)
    }

    @Test func removingEverythingClearsCurrent() throws {
        var q = try queue([1, 2])
        q.remove(Set(q.items.map(\.id)))
        #expect(q.isEmpty)
        #expect(q.currentItem == nil)
    }

    @Test func restoreReinsertsAtOriginalPlaces() throws {
        var q = try queue([1, 2, 3, 4, 5], start: 0, shuffled: true)
        let before = q
        let removed = q.remove([q.items[1].id, q.items[3].id])
        #expect(q.items.map(\.trackID) == [1, 3, 5])
        q.restore(removed)
        #expect(q.items == before.items)
        #expect(q.shuffledItems == before.shuffledItems)
    }

    @Test func removeTracksRemovesAllCopies() throws {
        var q = try queue([1, 2, 1, 3], start: 3)
        q.removeTracks([1])
        #expect(q.items.map(\.trackID) == [2, 3])
        #expect(currentTrack(q) == 3)
    }

    // MARK: Move

    @Test func moveAffectsOnlyActiveOrder() throws {
        var q = try queue([1, 2, 3, 4])
        let shuffledBefore = q.shuffledItems
        q.move(fromOffsets: [0], toOffset: 4)
        #expect(q.items.map(\.trackID) == [2, 3, 4, 1])
        #expect(q.shuffledItems == shuffledBefore)
    }

    // MARK: Restore from persistence

    @Test func persistedQueueIsRepairedWhenInconsistent() {
        let items = [QueueItem(id: 1, trackID: 10), QueueItem(id: 2, trackID: 20)]
        let q = PlayQueue(items: items, shuffledItems: [items[0]], currentItemID: 99, isShuffled: true)
        #expect(q.shuffledItems == items, "mismatched shuffled order falls back to original order")
        #expect(q.currentItemID == 1, "unknown current id falls back to first item")
    }

    @Test func newIDsDoNotCollideWithRestoredOnes() throws {
        var q = PlayQueue(items: [QueueItem(id: 41, trackID: 1)], shuffledItems: [QueueItem(id: 41, trackID: 1)], currentItemID: 41, isShuffled: false)
        let added = try q.append([2])
        #expect(added.first?.id == 42)
    }

    // MARK: Repeat

    @Test func repeatButtonCyclesOffAllOne() {
        #expect(RepeatMode.off.next == .all)
        #expect(RepeatMode.all.next == .one)
        #expect(RepeatMode.one.next == .off)
        #expect(RepeatMode.stopAfterCurrent.next == .off)
    }
}
