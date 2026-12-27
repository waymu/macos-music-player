import AVFoundation
import Foundation
import Testing
@testable import PlayerCore

/// Bad input never crashes and fails with a ``WaveformError``; cancellation stops decoding promptly.
@Suite("WaveformAnalyzer errors and cancellation")
struct WaveformAnalyzerFailureTests {
    private func expectError(_ url: URL, in expected: Set<WaveformError>, sourceLocation: SourceLocation = #_sourceLocation) async {
        do {
            let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
            Issue.record("expected an error, got \(peaks.frameCount) frames", sourceLocation: sourceLocation)
        } catch {
            #expect(expected.contains(error), "got \(error)", sourceLocation: sourceLocation)
        }
    }

    /// A valid file with bytes from `fraction` of the way in overwritten by a fixed pseudo-random pattern.
    private func damaged(_ url: URL, from fraction: Double, to end: Double = 1) throws -> URL {
        var data = try Data(contentsOf: url)
        var state: UInt32 = 0x1234_5678
        for index in Int(Double(data.count) * fraction)..<Int(Double(data.count) * end) {
            state = state &* 1_664_525 &+ 1_013_904_223
            data[index] = UInt8(truncatingIfNeeded: state >> 24)
        }
        try data.write(to: url)
        return url
    }

    @Test func missingFileOrFolder() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        await expectError(folder.file("nope.mp3"), in: [.fileNotFound])
        await expectError(folder.url, in: [.fileNotFound])
    }

    @Test func nonAudioFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try Data("not audio at all".utf8).write(to: folder.file("text.mp3"))
        try Data().write(to: folder.file("empty.flac"))
        await expectError(folder.file("text.mp3"), in: [.unsupportedFormat, .unreadableFile])
        await expectError(folder.file("empty.flac"), in: [.unsupportedFormat, .unreadableFile])
    }

    @Test func corruptFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let source = try await WaveformTestAudio.write(to: folder.file("source.m4a"), format: .aac, channels: 2, frames: 44_100,
                                                       sample: WaveformTestAudio.sine(frequency: 440, amplitude: 0.5))
        let data = try Data(contentsOf: source)
        // Truncated mid-stream.
        try data.prefix(data.count / 2).write(to: folder.file("truncated.m4a"))
        await expectError(folder.file("truncated.m4a"), in: [.unreadableFile, .unsupportedFormat])
        // Random bytes behind a plausible name.
        try Data((0..<20_000).map { UInt8(truncatingIfNeeded: $0 &* 7_919) }).write(to: folder.file("noise.wav"))
        await expectError(folder.file("noise.wav"), in: [.unreadableFile, .unsupportedFormat])
        // A FLAC whose frames are garbage.
        let flac = try await WaveformTestAudio.write(to: folder.file("garbled.flac"), format: .flac, channels: 2, frames: 44_100,
                                                     sample: WaveformTestAudio.sine(frequency: 440, amplitude: 0.5))
        await expectError(try damaged(flac, from: 0.25, to: 0.5), in: [.unreadableFile, .unsupportedFormat])
        // A WAV with only part of its header.
        let wav = try await WaveformTestAudio.write(to: folder.file("w.wav"), format: .int16WAV, frames: 1_000) { _, _ in 0.1 }
        try Data(contentsOf: wav).prefix(30).write(to: folder.file("header.wav"))
        await expectError(folder.file("header.wav"), in: [.unreadableFile, .unsupportedFormat])
    }

    @Test func fileWithoutFrames() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("empty.wav"), format: .int16WAV, frames: 0) { _, _ in 0 }
        await expectError(url, in: [.unreadableFile])
    }

    @Test func errorsHaveMessages() {
        for error in [WaveformError.fileNotFound, .unsupportedFormat, .unreadableFile, .cancelled] {
            #expect(error.errorDescription?.isEmpty == false)
        }
    }

    @Test func cancellingStopsDecodingWithinABuffer() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 1_000_000) { _, frame in Float(frame % 100) / 100 }
        let gate = DecodeGate()
        var analyzer = WaveformAnalyzer.testing(cache: cache)
        analyzer.afterEachBuffer = { gate.hook($0) }
        let task = Task { [analyzer] in try await analyzer.waveform(for: url) }
        await gate.waitUntilHeld()
        let cancelled = ContinuousClock.now
        task.cancel()
        gate.open()
        let result = await task.result
        let latency = ContinuousClock.now - cancelled
        #expect(throws: WaveformError.cancelled) { try result.get() }
        #expect(gate.callsAfterOpening.load(ordering: .sequentiallyConsistent) == 0, "stops before the next buffer")
        #expect(!FileManager.default.fileExists(atPath: cache.entryURL(for: url).path), "nothing cached")
        if !TestEnvironment.isCI, !TestEnvironment.isStrictPool {
            #expect(latency < .milliseconds(500))
        }
    }

    @Test func cancellingTheConsumerCancelsTheWork() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 1_000_000) { _, frame in Float(frame % 100) / 100 }
        let gate = DecodeGate()
        var analyzer = WaveformAnalyzer.testing(cache: cache)
        analyzer.afterEachBuffer = { gate.hook($0) }
        let (stream, producer) = analyzer.makeUpdates(for: url)
        // Like a view's `.task` iterating the stream, then going away.
        let consumer = Task {
            var updates = 0
            for try await _ in stream { updates += 1 }
            return updates
        }
        await gate.waitUntilHeld()
        consumer.cancel()
        _ = await consumer.result // its stream has terminated, so the work is cancelled…
        gate.open() // …before decoding continues
        await producer.value
        #expect(gate.callsAfterOpening.load(ordering: .sequentiallyConsistent) == 0)
        #expect(!FileManager.default.fileExists(atPath: cache.entryURL(for: url).path), "cancelled, so nothing cached")
    }

    @Test func droppingTheStreamCancelsTheWork() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let cache = WaveformCache(directory: folder.cacheDirectory)
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 1_000_000) { _, frame in Float(frame % 100) / 100 }
        let gate = DecodeGate()
        var analyzer = WaveformAnalyzer.testing(cache: cache)
        analyzer.afterEachBuffer = { gate.hook($0) }
        var made: (stream: AsyncThrowingStream<WaveformUpdate, any Error>, task: Task<Void, Never>)? = analyzer.makeUpdates(for: url)
        let producer = try #require(made?.task)
        await gate.waitUntilHeld()
        made = nil // never iterated: releasing the stream terminates it
        gate.open()
        await producer.value
        #expect(made == nil)
        #expect(gate.callsAfterOpening.load(ordering: .sequentiallyConsistent) == 0)
        #expect(!FileManager.default.fileExists(atPath: cache.entryURL(for: url).path), "cancelled, so nothing cached")
    }

    @Test func cancelledBeforeStartingDoesNoWork() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("short.caf"), frames: 10_000) { _, _ in 0.1 }
        let buffers = Recorder<Int>()
        var analyzer = WaveformAnalyzer.testing()
        analyzer.afterEachBuffer = { buffers.record($0) }
        let task = Task { [analyzer] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await analyzer.waveform(for: url)
        }
        await #expect(throws: WaveformError.cancelled) { try await task.value }
        #expect(buffers.values.isEmpty)
    }
}
