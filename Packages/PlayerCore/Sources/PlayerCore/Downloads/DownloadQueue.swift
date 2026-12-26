import DownloadCore
import Foundation

/// Runs download jobs one at a time, first in first out (polite to YouTube and less likely to trigger bot checks),
/// and reports every phase change through ``events``. Cancelled and stale job ids are ignored.
public actor DownloadQueue {
    public struct Event: Sendable, Equatable {
        public let id: UUID
        public let phase: DownloadPhase
    }

    public nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let pipeline: DownloadPipeline
    private var pending: [DownloadRequest] = []
    private var active: (id: UUID, task: Task<Void, Never>)?

    public init(pipeline: DownloadPipeline) {
        self.pipeline = pipeline
        (events, continuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
    }

    deinit {
        continuation.finish()
    }

    /// Number of queued and running jobs.
    public var unfinishedCount: Int { pending.count + (active == nil ? 0 : 1) }

    public func enqueue(_ request: DownloadRequest) {
        pending.append(request)
        continuation.yield(Event(id: request.id, phase: .queued))
        startNextIfIdle()
    }

    public func cancel(_ id: UUID) {
        if let index = pending.firstIndex(where: { $0.id == id }) {
            pending.remove(at: index)
            continuation.yield(Event(id: id, phase: .cancelled))
        } else if active?.id == id {
            active?.task.cancel()
        }
    }

    public func cancelAll() {
        for request in pending { continuation.yield(Event(id: request.id, phase: .cancelled)) }
        pending.removeAll()
        active?.task.cancel()
    }

    /// Waits until the running job (if any) has finished, e.g. after ``cancelAll()`` at quit.
    public func waitUntilIdle() async {
        while let task = active?.task { await task.value }
    }

    private func startNextIfIdle() {
        guard active == nil, !pending.isEmpty else { return }
        let request = pending.removeFirst()
        let pipeline = self.pipeline
        let continuation = self.continuation
        let task = Task { [weak self] in
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Downloading a song")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let final: DownloadPhase
            do throws(DownloadError) {
                let url = try await pipeline.run(request) { phase in continuation.yield(Event(id: request.id, phase: phase)) }
                final = .done(url) // saved, even if a cancel arrived at the very end
            } catch {
                final = error.isCancellation || Task.isCancelled ? .cancelled : .failed(error)
                if !error.isCancellation { Log.downloads.error("Download failed (\(error.kind.rawValue, privacy: .public)): \(error.details.stderrTail.suffix(300), privacy: .private)") }
            }
            continuation.yield(Event(id: request.id, phase: final))
            await self?.finished(request.id)
        }
        active = (request.id, task)
    }

    private func finished(_ id: UUID) {
        guard active?.id == id else { return }
        active = nil
        startNextIfIdle()
    }
}
