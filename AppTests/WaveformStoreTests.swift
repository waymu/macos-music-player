import Foundation
import os
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// The loop editor's waveform store: one analysis per song shared by its surfaces, cancelled when none shows it.
@Suite("Waveform store")
struct WaveformStoreTests {
    private let song = WaveformStore.Key(url: URL(fileURLWithPath: "/m/song.m4a"), stamp: FileStamp(size: 1, modifiedAt: .distantPast))
    private let other = WaveformStore.Key(url: URL(fileURLWithPath: "/m/other.m4a"), stamp: FileStamp(size: 2, modifiedAt: .distantPast))
    private let third = WaveformStore.Key(url: URL(fileURLWithPath: "/m/third.m4a"), stamp: FileStamp(size: 3, modifiedAt: .distantPast))

    @Test func twoSurfacesShareOneAnalysis() async throws {
        let fake = FakeUpdates()
        let store = WaveformStore(updates: fake.updates)
        var panel: [WaveformStore.State] = []
        var window: [WaveformStore.State] = []
        let a = store.subscribe(song) { panel.append($0) }
        let b = store.subscribe(song) { window.append($0) }
        #expect(fake.requests == [song.url])

        fake.yield(.partial(peaks(seconds: 1), fractionCompleted: 0.5), to: song.url)
        try await waitUntil { window.count == 2 }
        fake.yield(.complete(peaks(seconds: 2)), to: song.url)
        try await waitUntil { window.count == 3 }
        #expect(panel == window)
        #expect(panel.first == .loading(nil, fractionCompleted: 0))
        #expect(panel.last == .complete(peaks(seconds: 2)))
        a.cancel()
        b.cancel()
    }

    @Test func leavingBeforeItsDoneCancelsOnlyWhenNoSurfaceIsLeft() async throws {
        let fake = FakeUpdates()
        let store = WaveformStore(updates: fake.updates)
        let a = store.subscribe(song) { _ in }
        let b = store.subscribe(song) { _ in }
        a.cancel()
        try await Task.sleep(for: .milliseconds(50))
        #expect(fake.terminations == 0)

        b.cancel()
        try await waitUntil { fake.terminations == 1 }
        #expect(store.state(for: song) == nil)

        // Showing it again starts over.
        let c = store.subscribe(song) { _ in }
        #expect(fake.requests == [song.url, song.url])
        c.cancel()
    }

    @Test func aReleasedSubscriptionEndsToo() async throws {
        let fake = FakeUpdates()
        let store = WaveformStore(updates: fake.updates)
        var subscription: WaveformStore.Subscription? = store.subscribe(song) { _ in }
        #expect(subscription != nil)
        subscription = nil
        try await waitUntil { fake.terminations == 1 }
    }

    @Test func keepsTheLastTwoCompleteWaveforms() async throws {
        let fake = FakeUpdates()
        let store = WaveformStore(updates: fake.updates)
        for key in [song, other, third] {
            var state: WaveformStore.State?
            let subscription = store.subscribe(key) { state = $0 }
            fake.yield(.complete(peaks(seconds: 1)), to: key.url)
            try await waitUntil { state == .complete(peaks(seconds: 1)) }
            subscription.cancel()
        }
        #expect(store.state(for: song) == nil)
        #expect(store.state(for: other) == .complete(peaks(seconds: 1)))
        #expect(store.state(for: third) == .complete(peaks(seconds: 1)))

        // Back to the previous song: shown at once, no new analysis.
        var state: WaveformStore.State?
        let subscription = store.subscribe(other) { state = $0 }
        #expect(state == .complete(peaks(seconds: 1)))
        #expect(fake.requests.count == 3)
        subscription.cancel()

        store.dropUnshown()
        #expect(store.state(for: other) == nil)
    }

    @Test func aFailureReachesTheSurfaces() async throws {
        let fake = FakeUpdates()
        let store = WaveformStore(updates: fake.updates)
        var state: WaveformStore.State?
        let subscription = store.subscribe(song) { state = $0 }
        fake.finish(song.url, throwing: WaveformError.unsupportedFormat)
        try await waitUntil { state == .failed(.unsupportedFormat) }
        subscription.cancel()
    }

    @Test func testRunsCacheInTheirOwnTemporaryFolder() {
        var environment = LaunchEnvironment()
        environment.usesEphemeralDefaults = true
        let folder = WaveformStore.cacheDirectory(for: environment)
        #expect(folder.path.hasPrefix(URL(fileURLWithPath: NSTemporaryDirectory()).path))
        #expect(folder.path.contains("SimpleMusicPlayer-\(ProcessInfo.processInfo.processIdentifier)"))
        #expect(WaveformStore.cacheDirectory(for: LaunchEnvironment()).path.contains("/Caches/"))
    }

    private func peaks(seconds: Int) -> WaveformPeaks {
        WaveformPeaks(sampleRate: 256, frameCount: 256 * seconds, minimums: Array(repeating: -0.5, count: seconds),
                      maximums: Array(repeating: 0.5, count: seconds))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}

/// Update streams the test drives by hand, counting requests and ended streams.
private nonisolated final class FakeUpdates: Sendable {
    private struct State {
        var requests: [URL] = []
        var continuations: [URL: AsyncThrowingStream<WaveformUpdate, any Error>.Continuation] = [:]
        var terminations = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var requests: [URL] { state.withLock { $0.requests } }
    var terminations: Int { state.withLock { $0.terminations } }

    var updates: WaveformStore.Updates {
        { [self] url in
            let (stream, continuation) = AsyncThrowingStream.makeStream(of: WaveformUpdate.self)
            continuation.onTermination = { [self] _ in state.withLock { $0.terminations += 1 } }
            state.withLock {
                $0.requests.append(url)
                $0.continuations[url] = continuation
            }
            return stream
        }
    }

    func yield(_ update: WaveformUpdate, to url: URL) {
        _ = state.withLock { $0.continuations[url] }?.yield(update)
    }

    func finish(_ url: URL, throwing error: any Error) {
        state.withLock { $0.continuations[url] }?.finish(throwing: error)
    }
}
