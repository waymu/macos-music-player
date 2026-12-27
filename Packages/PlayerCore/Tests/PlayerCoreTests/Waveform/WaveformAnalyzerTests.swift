import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import PlayerCore

/// Decoding synthesized audio: peak values, mixdown, lengths and progressive delivery.
@Suite("WaveformAnalyzer")
struct WaveformAnalyzerTests {
    /// One normalized LSB of the Int16 peaks, plus float rounding.
    private let lsb: Float = 1.5 / 32767

    @Test func sinePeaksMatchItsAmplitude() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // 441 Hz at 44.1 kHz: a period of exactly 100 frames, so every 256-frame bucket holds both crests.
        let url = try await WaveformTestAudio.write(to: folder.file("sine.caf"), frames: 44_100,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
        #expect(peaks.sampleRate == 44_100)
        #expect(peaks.frameCount == 44_100)
        #expect(peaks.bucketSize == 256)
        #expect(peaks.levels[0].count == 173) // ⌈44100 / 256⌉
        for (index, peak) in peaks.levels[0].peaks.enumerated() where index < 172 {
            #expect(abs(peak.max - 0.5) <= lsb && abs(peak.min + 0.5) <= lsb, "bucket \(index): \(peak)")
        }
    }

    @Test func peaksFollowTheEnvelopeInTime() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // A 441 Hz sine fading in linearly over 2 s: each bucket's peak is the envelope at its loudest crest.
        let frames = 88_200
        let url = try await WaveformTestAudio.write(to: folder.file("fade.caf"), frames: frames) { _, frame in
            Float(frame) / Float(frames) * Float(sin(2 * Double.pi * 441 * Double(frame) / 44_100))
        }
        let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
        let level = peaks.levels[0]
        for bucket in 0..<(level.count - 1) {
            let lastCrest = Float(bucket * 256 + 255) / Float(frames)
            // The envelope rises 100/88200 per period: the loudest crest is within one period of the bucket end.
            #expect(abs(level[bucket].max - lastCrest) <= 100 / Float(frames) + lsb, "bucket \(bucket)")
            #expect(level[bucket].min <= -level[bucket].max + 100 / Float(frames) + lsb)
        }
    }

    @Test func silenceGivesZeros() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("silence.wav"), format: .int16WAV, channels: 2, frames: 10_000) { _, _ in 0 }
        let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
        #expect(peaks.frameCount == 10_000)
        for level in peaks.levels {
            #expect(level.minimums.allSatisfy { $0 == 0 } && level.maximums.allSatisfy { $0 == 0 })
        }
    }

    @Test func fullScaleAndClippedSamplesPinToFullScale() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // A square wave at full scale, then one at ±1.5 (float files can exceed full scale), then ∞.
        let url = try await WaveformTestAudio.write(to: folder.file("square.caf"), frames: 3 * 2_560) { _, frame in
            let sign: Float = (frame / 10).isMultiple(of: 2) ? 1 : -1
            switch frame / 2_560 {
            case 0: return sign
            case 1: return 1.5 * sign
            default: return .infinity * sign
            }
        }
        let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
        #expect(peaks.levels[0].count == 30)
        #expect(peaks.levels[0].maximums.allSatisfy { $0 == 32767 })
        #expect(peaks.levels[0].minimums.allSatisfy { $0 == -32767 })
        #expect(peaks.levels.last?[0] == WaveformPeak(min: -1, max: 1))
    }

    @Test(arguments: [
        (left: Float(0.6), right: Float(-0.6), expected: Float(0)), // opposite phase cancels
        (left: 0.6, right: 0.6, expected: 0.6),
        (left: 0.6, right: 0, expected: 0.3),
        (left: -0.8, right: 0.2, expected: -0.3),
    ])
    func stereoIsMixedToTheAverage(left: Float, right: Float, expected: Float) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // Constant channels: every bucket's min and max is the mix itself.
        let url = try await WaveformTestAudio.write(to: folder.file("stereo.caf"), channels: 2, frames: 5_000) { channel, _ in
            channel == 0 ? left : right
        }
        let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
        for peak in peaks.levels[0].peaks {
            #expect(abs(peak.min - expected) <= lsb && abs(peak.max - expected) <= lsb)
        }
    }

    @Test func multichannelIsMixedToTheAverage() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // 5.1: channel c holds 0.1 × (c + 1) → average 0.35.
        let url = try await WaveformTestAudio.write(to: folder.file("surround.caf"), channels: 6, frames: 4_096) { channel, _ in
            0.1 * Float(channel + 1)
        }
        let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
        #expect(peaks.frameCount == 4_096)
        for peak in peaks.levels[0].peaks {
            #expect(abs(peak.max - 0.35) <= lsb && abs(peak.min - 0.35) <= lsb)
        }
    }

    @Test(arguments: [1, 100, 255, 256, 257])
    func veryShortFiles(frames: Int) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("short.caf"), frames: frames) { _, frame in
            frame == frames - 1 ? 0.75 : -0.25
        }
        let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
        #expect(peaks.frameCount == frames)
        #expect(peaks.levels[0].count == (frames + 255) / 256)
        #expect(peaks.levels.last?.count == 1)
        // The last frame lands in the last (partial) bucket.
        #expect(abs(peaks.levels[0][peaks.levels[0].count - 1].max - 0.75) <= lsb)
        #expect(abs(peaks.levels.last![0].min - (frames == 1 ? 0.75 : -0.25)) <= lsb)
    }

    @Test func anHourLongFileStaysSmall() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // 60 minutes at 8 kHz mono (the lowest WAV rate AVAudioFile writes) keeps the test fast. Peaks grow with
        // the frame count: at 44.1 kHz, 5.5× this (about 5 MB).
        let frames = 3_600 * 8_000
        let url = try await WaveformTestAudio.write(to: folder.file("hour.wav"), format: .int16WAV, sampleRate: 8_000, frames: frames) { _, frame in
            frame % 40 < 20 ? 0.5 : -0.5
        }
        let peaks = try await WaveformAnalyzer.testing(partialInterval: .milliseconds(100)).waveform(for: url)
        #expect(peaks.sampleRate == 8_000)
        #expect(peaks.duration == 3_600)
        #expect(peaks.levels[0].count == 112_500)
        #expect(peaks.levels.count == 18) // 112,500 → 56,250 → … → 1
        #expect(peaks.byteCount < 1_000_000)
        #expect(abs((peaks.levels.last?[0].max ?? 0) - 0.5) < 0.001)
    }

    @Test(arguments: [WaveformTestAudio.Format.aac, .flac, .int16WAV])
    func compressedAndIntegerFormatsAlignWithTheEngine(format: WaveformTestAudio.Format) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // Silence with one loud burst at 0.5 s: its bucket shows where the decoder puts frame 22,050.
        let url = try await WaveformTestAudio.write(to: folder.file("burst.\(format.fileExtension)"), format: format, channels: 2, frames: 44_100) { _, frame in
            (22_050..<22_050 + 512).contains(frame) ? 0.8 * Float(sin(Double(frame) * 0.3)) : 0
        }
        let peaks = try await WaveformAnalyzer.testing().waveform(for: url)
        // The frame count is the playback engine's (AVAudioFile) length: no decoder padding (FLAC adds some).
        let engineLength = try AVAudioFile(forReading: url).length
        #expect(peaks.frameCount == Int(engineLength))
        let loudest = try #require(peaks.levels[0].maximums.indices.max { peaks.levels[0].maximums[$0] < peaks.levels[0].maximums[$1] })
        #expect((86...88).contains(loudest), "burst at 22050 → bucket 86–87, got \(loudest)")
        #expect(peaks.levels[0][loudest].max > 0.6)
    }

    @Test func partialUpdatesGrowAndEndWithTheCompleteWaveform() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 200_000,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        let analyzer = WaveformAnalyzer.testing()
        let partials = Recorder<(WaveformPeaks, Double)>()
        let complete = try await analyzer.analyze(url) { partials.record(($0, $1)) }
        #expect(complete.frameCount == 200_000)
        let recorded = partials.values
        #expect(recorded.count >= 5, "a partial after each buffer")
        var previous = 0
        for (partial, fraction) in recorded {
            #expect(partial.frameCount > previous && partial.frameCount <= complete.frameCount)
            #expect(partial.frameCount == partial.levels[0].count * 256, "only complete buckets")
            #expect(Array(complete.levels[0].maximums.prefix(partial.levels[0].count)) == partial.levels[0].maximums)
            #expect(abs(fraction - Double(partial.frameCount) / 200_000) < 0.05)
            previous = partial.frameCount
        }
    }

    /// What happened on the analysis queue, in order.
    private enum Event: Equatable {
        case buffer(frames: Int)
        case partial(frames: Int)

        var isPartial: Bool {
            if case .partial = self { return true }
            return false
        }
    }

    @Test func theFirstPartialComesWithTheFirstBufferThenWaitsForTheInterval() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 200_000,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        let events = Recorder<Event>()
        var analyzer = WaveformAnalyzer.testing(partialInterval: .seconds(3_600), firstPartialDelay: .zero)
        analyzer.afterEachBuffer = { events.record(.buffer(frames: $0)) }
        let complete = try await analyzer.analyze(url) { peaks, _ in events.record(.partial(frames: peaks.frameCount)) }
        let recorded = events.values
        // Sent while handling the first buffer (just before its hook), then nothing until the hour is up.
        guard recorded.count > 1, case .partial(let frames) = recorded[0], case .buffer(let firstBuffer) = recorded[1] else {
            Issue.record("expected a partial, then the first buffer: \(recorded.prefix(3))")
            return
        }
        #expect(frames > 0 && frames <= firstBuffer)
        #expect(recorded.filter { $0.isPartial }.count == 1)
        #expect(recorded.count > 3 && complete.frameCount == 200_000)
    }

    @Test func theFirstPartialIsDueThirtyMillisecondsAfterTheFirstBuffer() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 200_000,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        // The shipping schedule (30 ms, then every 100 ms). The first buffer's hook takes 40 ms, so the partial is
        // due by the second buffer however fast or slow the machine is; counted from the start of the analysis
        // (opening the file included), as before, it could come later.
        let events = Recorder<Event>()
        let buffersSeen = Atomic<Int>(0)
        var analyzer = WaveformAnalyzer(cache: nil, bucketSize: 256, partialInterval: WaveformAnalyzer.defaultPartialInterval)
        #expect(analyzer.firstPartialDelay == .milliseconds(30))
        analyzer.afterEachBuffer = { frames in
            events.record(.buffer(frames: frames))
            if buffersSeen.add(1, ordering: .relaxed).newValue == 1 {
                Thread.sleep(forTimeInterval: 0.04) // blocking-ok: test hook on the analyzer's dispatch queue
            }
        }
        _ = try await analyzer.analyze(url) { peaks, _ in events.record(.partial(frames: peaks.frameCount)) }
        let recorded = events.values
        let partialIndex = recorded.firstIndex { $0.isPartial }
        let firstPartial = try #require(partialIndex, "a partial before the complete waveform")
        let buffers = recorded.indices.filter { !recorded[$0].isPartial }
        #expect(buffers.count >= 3)
        #expect(firstPartial < buffers[1], "by the second buffer: \(recorded.prefix(4))")
    }

    @Test func streamEndsWithCompleteAfterGrowingPartials() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("long.caf"), frames: 200_000,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.5))
        // A busy consumer may see only some partials (newer ones replace unread ones), but always the complete one, last.
        let updates = try await collect(WaveformAnalyzer.testing().updates(for: url))
        let last = try #require(updates.last)
        #expect(last.isComplete && last.peaks.frameCount == 200_000)
        #expect(updates.dropLast().allSatisfy { !$0.isComplete })
        let frameCounts = updates.map(\.peaks.frameCount)
        #expect(frameCounts == frameCounts.sorted())
    }
}
