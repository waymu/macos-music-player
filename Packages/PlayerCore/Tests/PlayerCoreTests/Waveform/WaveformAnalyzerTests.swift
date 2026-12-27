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

    /// What happened on the analysis queue, in order.
    private enum Event: Equatable {
        case buffer(frames: Int)
        case partial(frames: Int)

        var isPartial: Bool {
            if case .partial = self { return true }
            return false
        }
    }

}
