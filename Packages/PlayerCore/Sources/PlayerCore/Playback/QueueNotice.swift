import Foundation

/// Something about a queue action the user needs to know that no song row can show, e.g. Add to Queue on a full
/// queue (deep pass OUR-QM-11). Set on ``PlayerController/queueNotice``; the app shows it in an alert.
public enum QueueNotice: Equatable, Sendable {
    /// A queue action failed and changed nothing: the queue is full, or the change couldn't be saved.
    case failed(message: String)
    /// A list longer than ``PlayQueue/maxItems`` was played: only the songs in `queued` (indices into the list,
    /// around the chosen song) of its `total` were queued.
    case listShortened(queued: Range<Int>, total: Int)

    /// The alert's title.
    public var title: String {
        switch self {
        case .failed: String(localized: "Couldn’t Change the Queue")
        case .listShortened: String(localized: "Not All Songs Were Added to the Queue")
        }
    }

    /// The alert's message.
    public var message: String {
        switch self {
        case .failed(let message): message
        case let .listShortened(queued, total) where queued.lowerBound == 0:
            String(localized: "A queue can hold up to \(PlayQueue.maxItems.formatted()) songs, so the first \(queued.count.formatted()) of these \(total.formatted()) songs were added.")
        case let .listShortened(queued, total):
            String(localized: "A queue can hold up to \(PlayQueue.maxItems.formatted()) songs, so songs \((queued.lowerBound + 1).formatted()) to \(queued.upperBound.formatted()) of these \(total.formatted()) were added, including the one you chose.")
        }
    }
}
