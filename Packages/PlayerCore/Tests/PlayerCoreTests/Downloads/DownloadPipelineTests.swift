@preconcurrency import AVFoundation
import DownloadCore
import DownloadMetadata
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import PlayerCore

// Uses FakeDownloadEngine, which is Debug-only (release test runs, e.g. the perf suite, skip this file).
#if DEBUG

@Suite("Downloads – pipeline and queue")
struct DownloadPipelineTests {
    /// A pipeline with its own staging and destination folders.
    struct Harness {
        let root: URL
        let staging: URL
        let destination: URL
        let pipeline: DownloadPipeline

        init(_ scenario: FakeDownloadEngine.Scenario = .success, artwork: Data? = nil) throws {
            root = FileManager.default.temporaryDirectory.appending(path: "smp-pipeline-\(UUID().uuidString)")
            staging = root.appending(path: "staging")
            destination = root.appending(path: "Music")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            pipeline = DownloadPipeline(engine: FakeDownloadEngine(scenario: scenario), stagingRoot: staging) { _ in artwork }
        }

        func request(_ tags: DownloadTags = DownloadTags(title: "Test Song", artist: "Test Artist", album: "Tests", year: 2024, trackNumber: 3, genres: ["Pop"]),
                     url: String = "https://www.youtube.com/watch?v=dQw4w9WgXcQ", artwork: Data? = nil, infers: Bool = false) -> DownloadRequest {
            DownloadRequest(url: url, isMusicLink: false, tags: tags, infersItemTags: infers, artwork: artwork,
                            fetchesArtwork: artwork == nil, destination: .url(destination))
        }

        var leftovers: [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? []
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func fullJobSavesATaggedFile() async throws {
        let harness = try Harness()
        defer { harness.remove() }
        let phases = PhaseLog()
        let jpeg = try #require(ArtworkCropper.squareJPEG(from: try TestImage.png(width: 300, height: 200)))
        let saved = try await harness.pipeline.run(harness.request(artwork: jpeg)) { phases.add($0) }

        #expect(saved.lastPathComponent == "Test Artist - Test Song.m4a")
        #expect(saved.deletingLastPathComponent().standardizedFileURL == harness.destination.standardizedFileURL)
        let metadata = try await MetadataReader().read(saved)
        #expect(metadata.title == "Test Song")
        #expect(metadata.artist == "Test Artist")
        #expect(metadata.album == "Tests")
        #expect(metadata.year == 2024)
        #expect(metadata.trackNumber == 3)
        #expect(metadata.genres == ["Pop"])
        #expect(metadata.comment == "https://www.youtube.com/watch?v=dQw4w9WgXcQ") // filled from the info
        #expect(metadata.hasArtwork)
        #expect(abs(metadata.duration - 3) < 0.5)
        // The saved file is a standard m4a TagWriter can edit again (Get Info).
        try await TagWriter().write(TagEdit(title: "Edited"), to: saved)
        #expect(try await MetadataReader().read(saved).title == "Edited")
        // Phases in order, no staging left, no hidden temporary file in the destination.
        #expect(phases.names == ["preparing", "downloading", "processing", "saving"])
        #expect(harness.leftovers.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: harness.destination.path) == ["Test Artist - Test Song.m4a"])
    }

    @Test func neverOverwrites() async throws {
        let harness = try Harness()
        defer { harness.remove() }
        let existing = harness.destination.appending(path: "Test Artist - Test Song.m4a")
        try Data("keep me".utf8).write(to: existing)
        let saved = try await harness.pipeline.run(harness.request()) { _ in }
        #expect(saved.lastPathComponent == "Test Artist - Test Song (2).m4a")
        #expect(try Data(contentsOf: existing) == Data("keep me".utf8))
    }

    @Test func missingFolderFailsCleanly() async throws {
        let harness = try Harness()
        defer { harness.remove() }
        try FileManager.default.removeItem(at: harness.destination)
        do {
            _ = try await harness.pipeline.run(harness.request()) { _ in }
            Issue.record("expected a failure")
        } catch {
            #expect(error.kind == .folderUnavailable)
        }
        #expect(harness.leftovers.isEmpty)
    }

    @Test func engineErrorsPassThrough() async throws {
        let harness = try Harness(.privateVideo)
        defer { harness.remove() }
        do {
            _ = try await harness.pipeline.run(harness.request()) { _ in }
            Issue.record("expected a failure")
        } catch {
            #expect(error.kind == .privateVideo)
            #expect(error.details.stderrTail.contains("Private video"))
        }
        #expect(harness.leftovers.isEmpty)
    }

    @Test func playlistItemsInferTitleAndArtist() async throws {
        let harness = try Harness()
        defer { harness.remove() }
        let saved = try await harness.pipeline.run(
            harness.request(DownloadTags(album: "Test Album", albumArtist: "Test Artist", trackNumber: 2), infers: true)
        ) { _ in }
        let metadata = try await MetadataReader().read(saved)
        #expect(metadata.title == "Test Song") // from "Test Artist - Test Song (Official Video)"
        #expect(metadata.artist == "Test Artist")
        #expect(metadata.album == "Test Album")
        #expect(metadata.trackNumber == 2)
    }

    @Test func queueRunsInOrderAndCancels() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "smp-queue-\(UUID().uuidString)")
        let destination = root.appending(path: "Music")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = DownloadPipeline(engine: FakeDownloadEngine(scenario: .slow), stagingRoot: root.appending(path: "staging")) { _ in nil }
        let queue = DownloadQueue(pipeline: pipeline)
        let first = DownloadRequest(url: "https://youtu.be/aaaaaaaaaa1", isMusicLink: false, tags: DownloadTags(title: "One"), destination: .url(destination))
        let second = DownloadRequest(url: "https://youtu.be/aaaaaaaaaa2", isMusicLink: false, tags: DownloadTags(title: "Two"), destination: .url(destination))
        let firstIsDownloading = TestFlag()
        let collector = Task { () -> [DownloadQueue.Event] in
            var events: [DownloadQueue.Event] = []
            var finished: Set<UUID> = []
            for await event in queue.events {
                events.append(event)
                if event.id == first.id, case .downloading = event.phase { firstIsDownloading.set() }
                if event.phase.isFinished { finished.insert(event.id) }
                if finished.count == 2 { break }
            }
            return events
        }
        await queue.enqueue(first)
        await queue.enqueue(second)
        #expect(await queue.unfinishedCount == 2)
        await queue.cancel(second.id) // still queued
        // Wait for the first job to be downloading (no fixed delay: a starved pool can be slow to get there).
        for _ in 0..<400 where !firstIsDownloading.isSet { try await Task.sleep(for: .milliseconds(25)) }
        #expect(firstIsDownloading.isSet)
        await queue.cancel(first.id) // running
        let events = await collector.value
        await queue.waitUntilIdle()
        #expect(events.contains(DownloadQueue.Event(id: second.id, phase: .cancelled)))
        #expect(events.last { $0.id == first.id }?.phase == .cancelled)
        #expect(events.contains { $0.id == first.id && { if case .downloading = $0.phase { true } else { false } }($0) })
        #expect(!events.contains { $0.id == second.id && $0.phase == .preparing }) // never started
        #expect(await queue.unfinishedCount == 0)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "staging").path)) ?? []).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    @Test func remuxesFragmentedM4AAndTagsIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smp-remux-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plain = folder.appending(path: "plain.m4a")
        try FakeDownloadEngine.writeTone(to: plain, seconds: 4)
        let fragmented = folder.appending(path: "fragmented.m4a")
        try await FragmentedFixture.write(from: plain, to: fragmented)
        #expect(try FragmentedFixture.isFragmented(fragmented))
        // TagWriter refuses fragmented MP4 (which is why the pipeline remuxes first).
        await #expect(throws: TagWriterError.unsupportedFormat) { try await TagWriter().write(TagEdit(title: "x"), to: fragmented) }

        let remuxed = folder.appending(path: "remuxed.m4a")
        try await M4ARemuxer.remux(fragmented, to: remuxed)
        #expect(try !FragmentedFixture.isFragmented(remuxed))
        let duration = try await M4ARemuxer.validate(remuxed, expectedDuration: 4)
        #expect(abs(duration - 4) < 0.5)
        try await TagWriter().write(TagEdit(title: "Remuxed", year: 2020), to: remuxed)
        let metadata = try await MetadataReader().read(remuxed)
        #expect(metadata.title == "Remuxed" && metadata.year == 2020)
        // Validation rejects a duration that doesn't match YouTube's.
        await #expect(throws: DownloadError.self) { try await M4ARemuxer.validate(remuxed, expectedDuration: 60) }
        // YouTube's durations are rounded: the tolerance is 2 s, or 2 % for long videos.
        #expect(M4ARemuxer.durationTolerance(for: 60) == 2)
        #expect(M4ARemuxer.durationTolerance(for: 600) == 12)
    }
}

final class PhaseLog: @unchecked Sendable {
    // Safe: only touched under `lock`.
    private let lock = NSLock()
    private var phases: [DownloadPhase] = []
    func add(_ phase: DownloadPhase) { lock.withLock { phases.append(phase) } }
    /// Distinct phase names in order.
    var names: [String] {
        lock.withLock {
            phases.map { phase -> String in
                switch phase {
                case .queued: "queued"
                case .preparing: "preparing"
                case .downloading: "downloading"
                case .processing: "processing"
                case .saving: "saving"
                case .done: "done"
                case .failed: "failed"
                case .cancelled: "cancelled"
                }
            }.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        }
    }
}

/// Writes a fragmented MP4 like YouTube's DASH audio (ftyp + moov/mvex, then moof/mdat pairs): AVAssetWriter's
/// segment output (fMP4, 1 s segments), concatenated.
enum FragmentedFixture {
    static func write(from source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw CocoaError(.featureUnsupported) }
        let formats = try await track.load(.formatDescriptions)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        let writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: 1, preferredTimescale: 1)
        writer.initialSegmentStartTime = .zero
        let segments = SegmentCollector()
        writer.delegate = segments
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: formats.first)
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw writer.error ?? CocoaError(.featureUnsupported) }
        writer.startSession(atSourceTime: .zero)
        // Copy samples on a GCD queue, never on the cooperative pool: on macOS 26.7+ the reader can need a pool thread
        // to produce the next sample, so copying from async code deadlocks a small pool (CI, core-strict).
        await FixturePump(output: output, input: input).run()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.featureUnsupported) }
        try segments.data.write(to: destination)
    }

    static func isFragmented(_ url: URL) throws -> Bool {
        let data = try Data(contentsOf: url)
        var offset = 0
        while offset + 8 <= data.count {
            let size = Int(data[offset]) << 24 | Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            let type = String(decoding: data[(offset + 4)..<(offset + 8)], as: UTF8.self)
            if type == "moof" { return true }
            guard size >= 8 else { return false }
            offset += size
        }
        return false
    }
}

/// Feeds the reader's samples to the writer on the writer's callback queue.
private final class FixturePump: @unchecked Sendable {
    // Safe: `output`, `input` and `finished` are only touched on `queue` once `run` starts.
    private let output: AVAssetReaderTrackOutput
    private let input: AVAssetWriterInput
    private let queue = DispatchQueue(label: "dev.simplemusicplayer.tests.fixture")
    private var finished = false

    init(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput) {
        self.output = output
        self.input = input
    }

    func run() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) { [self] in
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let buffer = output.copyNextSampleBuffer(), input.append(buffer) else { // blocking-ok: the pump's GCD queue
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }
}

private final class SegmentCollector: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
    // Safe: only touched under `lock`.
    private let lock = NSLock()
    private var collected = Data()
    var data: Data { lock.withLock { collected } }

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segmentData: Data, segmentType: AVAssetSegmentType) {
        lock.withLock { collected.append(segmentData) }
    }
}

/// A thread-safe one-way flag.
final class TestFlag: @unchecked Sendable {
    // Safe: `value` is only touched under `lock`.
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
#endif
