import AVFoundation
import Foundation
import Testing
@testable import PlayerCore

/// On-demand sample reads and snapping to zero crossings.
@Suite("Waveform samples and zero crossings")
struct WaveformSamplesTests {
    private func samples(_ values: [Float], startFrame: Int = 0, sampleRate: Double = 1_000) -> WaveformSamples {
        WaveformSamples(sampleRate: sampleRate, startFrame: startFrame, values: values)
    }

    @Test func findsTheNearestCrossingFrame() {
        //                       frame: 100   101  102  103   104   105  106
        let stretch = samples([0.5, 0.4, 0.3, -0.1, -0.5, -0.2, 0.4], startFrame: 100)
        // Crossings: 102→103 (103 is closer to 0) and 105→106 (105).
        #expect(stretch.nearestZeroCrossing(to: 0.100, within: 0.01) == 0.103)
        #expect(stretch.nearestZeroCrossing(to: 0.104, within: 0.01) == 0.103, "a tie goes to the earlier frame")
        #expect(stretch.nearestZeroCrossing(to: 0.106, within: 0.01) == 0.105)
        #expect(stretch.nearestZeroCrossing(to: 0.100, within: 0.002) == nil, "outside the window")
        #expect(stretch.nearestZeroCrossing(to: 0.100, within: 0.003) == 0.103)
    }

    @Test func exactZerosAndSilence() {
        #expect(samples([0.2, 0.1, 0, 0.1]).nearestZeroCrossing(to: 0, within: 0.01) == 0.002)
        #expect(samples([0, 0, 0, 0, 0]).nearestZeroCrossing(to: 0.003, within: 0.01) == 0.003, "silence: right here")
        #expect(samples([0.3, 0.2, 0.25, 0.4]).nearestZeroCrossing(to: 0.001, within: 0.01) == nil, "DC: none")
        #expect(samples([]).nearestZeroCrossing(to: 0, within: 1) == nil)
        #expect(samples([0]).nearestZeroCrossing(to: .nan, within: 1) == nil)
        #expect(samples([0]).nearestZeroCrossing(to: 0, within: -1) == nil)
    }

    @Test func readsTheMonoMixAtExactFrames() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // Left holds the frame index / 1e5, right the negated index / 2e5: the mix is index / 4e5.
        let url = try await WaveformTestAudio.write(to: folder.file("ramp.caf"), channels: 2, frames: 44_100) { channel, frame in
            channel == 0 ? Float(frame) / 100_000 : -Float(frame) / 200_000
        }
        let read = try await WaveformAnalyzer.testing().samples(of: url, in: 0.5...0.51)
        #expect(read.sampleRate == 44_100)
        #expect(read.startFrame == 22_050)
        #expect((441...442).contains(read.values.count), "0.51 s rounds up to a whole frame")
        for (offset, value) in read.values.enumerated() {
            #expect(abs(value - Float(22_050 + offset) / 400_000) < 1e-6)
        }
    }

    @Test func readsAreClampedToTheTrack() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("short.caf"), frames: 1_000) { _, _ in 0.25 }
        let analyzer = WaveformAnalyzer.testing()
        let tail = try await analyzer.samples(of: url, in: 0.02...5) // past the end: up to the end
        #expect(tail.startFrame == 882 && tail.values.count == 118)
        let beyond = try await analyzer.samples(of: url, in: 3...4) // wholly past the end: the last frame, no crash
        #expect(beyond.startFrame == 999 && beyond.values.count == 1)
        let before = try await analyzer.samples(of: url, in: -2 ... -1)
        #expect(before.startFrame == 0 && before.values.count <= 1)
        let backwards = try await analyzer.samples(of: url, in: 0.01...0.01)
        #expect(backwards.values.count <= 1)
    }

    @Test func longReadsAreCapped() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("long.wav"), format: .int16WAV, sampleRate: 8_000, frames: 8_000 * 15) { _, _ in 0 }
        let read = try await WaveformAnalyzer.testing().samples(of: url, in: 0...15)
        #expect(read.values.count == Int(WaveformAnalyzer.maximumSampleDuration * 8_000))
    }

    @Test func snapsLoopEdgesToZeroCrossingsOfASine() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // 441 Hz at 44.1 kHz: crossings at every multiple of 50 frames, crests at 25 mod 100 (0.25 s is frame 11,025).
        let url = try await WaveformTestAudio.write(to: folder.file("sine.caf"), channels: 2, frames: 44_100,
                                                    sample: WaveformTestAudio.sine(frequency: 441, amplitude: 0.8))
        let analyzer = WaveformAnalyzer.testing()
        for (frame, expected) in [(11_035, 11_050), (11_055, 11_050), (11_015, 11_000), (22_050, 22_050)] {
            let snapped = try await analyzer.zeroCrossing(near: Double(frame) / 44_100, in: url)
            #expect(abs(snapped * 44_100 - Double(expected)) < 1e-6, "frame \(frame) → \(snapped * 44_100)")
        }
        // A window too small to reach a crossing leaves the time as is.
        #expect(try await analyzer.zeroCrossing(near: 0.25, in: url, within: 5 / 44_100.0) == 0.25)
    }

    @Test func snappingAtTheEndsAndOnBadFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try await WaveformTestAudio.write(to: folder.file("dc.caf"), frames: 4_410) { _, _ in 0.5 }
        let analyzer = WaveformAnalyzer.testing()
        #expect(try await analyzer.zeroCrossing(near: 0.05, in: url) == 0.05, "no crossing in DC")
        #expect(try await analyzer.zeroCrossing(near: 99, in: url) == 99, "past the end: unchanged, no crash")
        #expect(try await analyzer.zeroCrossing(near: .infinity, in: url) == .infinity)
        await #expect(throws: WaveformError.fileNotFound) {
            try await analyzer.zeroCrossing(near: 1, in: folder.file("missing.wav"))
        }
        try Data("text".utf8).write(to: folder.file("text.wav"))
        do {
            _ = try await analyzer.samples(of: folder.file("text.wav"), in: 0...1)
            Issue.record("expected an error")
        } catch {
            #expect(error == .unsupportedFormat || error == .unreadableFile)
        }
    }
}
