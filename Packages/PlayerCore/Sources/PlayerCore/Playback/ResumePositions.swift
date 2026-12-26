import Foundation

/// Per-queue-item resume positions, so skipping away from a long track and coming back resumes it.
///
/// Mirrors the Android rules: at most ``capacity`` entries (oldest evicted), and positions near the
/// start or end of a track are stored as 0 when skipping.
public struct ResumePositions: Sendable, Codable, Equatable {
    public static let capacity = 7
    /// Positions earlier than this are saved as 0 when skipping away.
    public static let ignoreStart: TimeInterval = 15
    /// Positions within this distance of the end are saved as 0 when skipping away.
    public static let ignoreEnd: TimeInterval = 10

    struct Entry: Sendable, Codable, Equatable {
        var itemID: QueueItem.ID
        var position: TimeInterval
        var written: Date
    }

    private var entries: [Entry] = []

    public init() {}

    public func position(for itemID: QueueItem.ID) -> TimeInterval {
        entries.first { $0.itemID == itemID }?.position ?? 0
    }

    /// Saves the exact position (used on pause and seek).
    public mutating func save(_ position: TimeInterval, for itemID: QueueItem.ID, now: Date = .now) {
        entries.removeAll { $0.itemID == itemID }
        entries.append(Entry(itemID: itemID, position: max(0, position), written: now))
        if entries.count > Self.capacity {
            entries.sort { $0.written < $1.written }
            entries.removeFirst(entries.count - Self.capacity)
        }
    }

    /// Saves the position when skipping away, applying the start/end thresholds.
    public mutating func saveSkipping(_ position: TimeInterval, duration: TimeInterval, for itemID: QueueItem.ID, now: Date = .now) {
        let ignored = position < Self.ignoreStart || (duration > 0 && position > duration - Self.ignoreEnd)
        save(ignored ? 0 : position, for: itemID, now: now)
    }

    /// Drops entries for items no longer in the queue.
    public mutating func retain(only itemIDs: Set<QueueItem.ID>) {
        entries.removeAll { !itemIDs.contains($0.itemID) }
    }
}
