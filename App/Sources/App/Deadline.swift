import Foundation

/// Runs work with a time limit, for quitting: returns when the work finishes or the limit passes, whichever comes
/// first (task groups can't do this: they always wait for every child, even cancelled ones).
@MainActor
enum Deadline {
    /// - Returns: `true` if the work finished within the limit.
    @discardableResult
    static func run(atMost limit: Duration, _ work: @escaping @MainActor () async -> Void) async -> Bool {
        let gate = Gate()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            gate.continuation = continuation
            Task { @MainActor in
                await work()
                gate.open(finished: true)
            }
            Task { @MainActor in
                try? await Task.sleep(for: limit)
                gate.open(finished: false)
            }
        }
    }

    /// Resumes the waiting caller once.
    private final class Gate {
        var continuation: CheckedContinuation<Bool, Never>?

        func open(finished: Bool) {
            continuation?.resume(returning: finished)
            continuation = nil
        }
    }
}
