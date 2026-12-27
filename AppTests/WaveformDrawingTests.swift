import AppKit
import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// The loop editor's waveform drawing logic: label texts (§3.5), playhead smoothing (§7.4) and the envelope (§3.2).
@Suite("Waveform drawing")
struct WaveformDrawingTests {
    private let chorus = LoopSection(name: "Chorus", start: 10, end: 20, repeatCount: 3)

    // MARK: Labels

    @Test func idleLabelsGoFromNameToNumber() {
        #expect(WaveformLoopLabel.candidates(for: chorus, at: 1, phase: nil) == ["Chorus ×3", "2 ×3", "2"])
        var forever = chorus
        forever.repeatCount = nil
        #expect(WaveformLoopLabel.candidates(for: forever, at: 1, phase: nil) == ["Chorus ×∞", "2 ×∞", "2"])
        var once = chorus
        once.repeatCount = 1
        #expect(WaveformLoopLabel.candidates(for: once, at: 1, phase: nil) == ["Chorus", "2"])
        let unnamed = LoopSection(start: 0, end: 5, repeatCount: 2)
        #expect(WaveformLoopLabel.candidates(for: unnamed, at: 0, phase: nil) == ["Loop 1 ×2", "1 ×2", "1"])
    }

    @Test func liveTextsAppearOnlyOnTheirLoop() {
        let playing = LoopPhase.playing(index: 1, play: 2, total: 3)
        #expect(WaveformLoopLabel.candidates(for: chorus, at: 1, phase: playing) == ["Chorus · 2 of 3", "2 · 2 of 3", "2 of 3"])
        #expect(WaveformLoopLabel.candidates(for: chorus, at: 0, phase: playing) == ["Chorus ×3", "1 ×3", "1"])
        let again = LoopPhase.pauseBetweenPlays(index: 1, seconds: 2)
        #expect(WaveformLoopLabel.candidates(for: chorus, at: 1, phase: again).first == "Chorus · again in \(LoopPhase.seconds(2))")
        let next = LoopPhase.pauseBeforeNext(index: 0, next: 1, seconds: 3)
        #expect(WaveformLoopLabel.candidates(for: chorus, at: 1, phase: next).first == "Chorus · starts in \(LoopPhase.seconds(3))")
        #expect(WaveformLoopLabel.candidates(for: chorus, at: 0, phase: next) == ["Chorus ×3", "1 ×3", "1"])
    }

    @Test func theLongestFormThatFitsWins() {
        let forms = ["Chorus ×3", "2 ×3", "2"]
        let measure: (String) -> Double = { Double($0.count) * 6 }
        #expect(WaveformLoopLabel.fitting(forms, width: 100, measure: measure) == "Chorus ×3")
        #expect(WaveformLoopLabel.fitting(forms, width: 30, measure: measure) == "2 ×3")
        #expect(WaveformLoopLabel.fitting(forms, width: 6, measure: measure) == "2")
        #expect(WaveformLoopLabel.fitting(forms, width: 5, measure: measure) == nil)
    }

    // MARK: Playhead

    @Test func playheadExtrapolatesBetweenReadingsAndNeverStepsBack() {
        var clock = PlayheadClock()
        #expect(clock.time(reading: 10, at: 100, isAdvancing: true, rate: 1) == 10)
        #expect(abs(clock.time(reading: 10, at: 100.008, isAdvancing: true, rate: 1) - 10.008) < 1e-9)
        // At most 50 ms past a reading; then the reading again (readings stopped coming).
        #expect(clock.time(reading: 10, at: 100.2, isAdvancing: true, rate: 1) == 10)
        // A reading behind the extrapolation by a few ms holds still instead of stepping back.
        var smooth = PlayheadClock()
        _ = smooth.time(reading: 10, at: 0, isAdvancing: true, rate: 1)
        let ahead = smooth.time(reading: 10, at: 0.02, isAdvancing: true, rate: 1)
        #expect(smooth.time(reading: 10.015, at: 0.021, isAdvancing: true, rate: 1) == ahead)
    }

    @Test func playheadShowsJumpsAndStopsAtOnce() {
        var clock = PlayheadClock()
        _ = clock.time(reading: 20, at: 0, isAdvancing: true, rate: 1)
        _ = clock.time(reading: 20, at: 0.03, isAdvancing: true, rate: 1)
        #expect(clock.time(reading: 12, at: 0.031, isAdvancing: true, rate: 1) == 12) // loop wrap
        #expect(clock.time(reading: 12, at: 0.04, isAdvancing: false, rate: 1) == 12) // pause
        #expect(abs(clock.time(reading: 30, at: 1, isAdvancing: true, rate: 2) - 30) < 1e-9)
        #expect(abs(clock.time(reading: 30, at: 1.01, isAdvancing: true, rate: 2) - 30.02) < 1e-9) // double speed
    }

    // MARK: Envelope

    @Test func envelopeHasOneColumnPerPixelAndStopsAtTheDecodedPart() throws {
        // 10 s at 256 frames per second-long bucket: one bucket per second, the first half loud, the rest quiet.
        let peaks = WaveformPeaks(sampleRate: 256, frameCount: 256 * 10, minimums: [-1, -1, -1, -1, -1, -0.1, -0.1, -0.1, -0.1, -0.1],
                                  maximums: [1, 1, 1, 1, 1, 0.1, 0.1, 0.1, 0.1, 0.1])
        let viewport = WaveformViewport(duration: 20, width: 100) // the song is 20 s; 10 s decoded so far
        let (path, decodedEndX) = WaveformEnvelopePath.make(peaks: peaks, viewport: viewport, originX: 6, midY: 30, height: 40,
                                                            displayScale: 1, normalization: 1)
        #expect(decodedEndX == 56)
        let box = path.boundingBoxOfPath
        #expect(box.minX >= 6 && box.maxX <= 56.5)
        #expect(abs(box.minY - 10) < 0.01 && abs(box.maxY - 50) < 0.01) // full scale fills the given height
    }

    @Test func silenceStillDrawsALine() {
        let peaks = WaveformPeaks(sampleRate: 256, frameCount: 256 * 4, minimums: [0, 0, 0, 0], maximums: [0, 0, 0, 0])
        let viewport = WaveformViewport(duration: 4, width: 40)
        let (path, _) = WaveformEnvelopePath.make(peaks: peaks, viewport: viewport, originX: 0, midY: 20, height: 40,
                                                  displayScale: 2, normalization: WaveformEnvelopePath.normalization(of: peaks))
        #expect(abs(path.boundingBoxOfPath.height - 0.5) < 0.01) // one device pixel at 2x
        #expect(WaveformEnvelopePath.normalization(of: peaks) == 1)
    }

    @Test func quietSongsAreNormalizedToTheirPeak() {
        let peaks = WaveformPeaks(sampleRate: 256, frameCount: 512, minimums: [-0.25, -0.1], maximums: [0.2, 0.1])
        #expect(abs(WaveformEnvelopePath.normalization(of: peaks) - 0.25) < 0.001) // Int16 quantization
    }

    @Test func zoomLimitIsFourPointsPerBucket() {
        let peaks = WaveformPeaks(sampleRate: 44_100, frameCount: 44_100, minimums: [0], maximums: [0])
        #expect(abs(LoopWaveformController.maximumZoom(for: peaks) - 44_100.0 / 256 * 4) < 1e-9)
    }
}
