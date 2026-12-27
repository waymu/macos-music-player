import Foundation
import Synchronization

/// A cancellation flag that blocking code on a dispatch queue can poll (it can't see Swift task cancellation).
final class WaveformCancellation: Sendable {
    private let state = Atomic<Bool>(false)

    var isCancelled: Bool { state.load(ordering: .relaxed) }

    func cancel() {
        state.store(true, ordering: .relaxed)
    }
}

extension DispatchQueue {
    /// Runs `work` on this queue and suspends until it's done, without holding a Swift concurrency thread.
    ///
    /// For blocking calls (AVFoundation decoding, file I/O): GCD adds threads when its threads block, the
    /// cooperative pool can't. Three tests blocked in `copyNextSampleBuffer` at once took every concurrency
    /// thread of a 3-core CI runner and deadlocked the suite (see `AudioPayload.compressedSamples` in the tests).
    ///
    /// `work` is `sending`, so it may capture non-Sendable AVFoundation objects (an `AVAssetTrack`) that the caller
    /// hands over and doesn't touch again.
    func perform<T: Sendable>(_ work: sending @escaping () throws(WaveformError) -> T) async throws(WaveformError) -> T {
        // Safe: `work` and everything it captures were sent here (the caller can't use them any more), and only
        // the queue calls it, once.
        nonisolated(unsafe) let work = work
        let result: Result<T, WaveformError> = await withCheckedContinuation { continuation in
            async {
                continuation.resume(returning: Result(catching: work))
            }
        }
        return try result.get()
    }
}
