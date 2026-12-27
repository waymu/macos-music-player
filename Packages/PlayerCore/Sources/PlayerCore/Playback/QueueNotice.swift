import Foundation

/// Something about a queue action the user needs to know that no song row can show, e.g. Add to Queue on a full
/// queue (deep pass OUR-QM-11). Set on ``PlayerController/queueNotice``; the app shows it in an alert.
public enum QueueNotice: Equatable, Sendable {
    /// A queue action failed and changed nothing: the queue is full, or the change couldn't be saved.
    case failed(message: String)

    /// The alert's title.
    public var title: String {
        switch self {
        case .failed: String(localized: "Couldn’t Change the Queue")
        }
    }

    /// The alert's message.
    public var message: String {
        switch self {
        case .failed(let message): message
        }
    }
}
