import Foundation

/// Runs work with a time limit, for quitting: returns when the work finishes or the limit passes, whichever comes
/// first (task groups can't do this: they always wait for every child, even cancelled ones).
@MainActor
enum Deadline {
    static func run(atMost limit: Duration, _ work: @escaping @MainActor () async -> Void) async {
        let gate = Gate()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            gate.continuation = continuation
            Task { @MainActor in
                await work()
                gate.open()
            }
            Task { @MainActor in
                try? await Task.sleep(for: limit)
                gate.open()
            }
        }
    }

    /// Resumes the waiting caller once.
    private final class Gate {
        var continuation: CheckedContinuation<Void, Never>?

        func open() {
            continuation?.resume()
            continuation = nil
        }
    }
}
