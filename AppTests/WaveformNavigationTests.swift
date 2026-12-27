import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// The waveform's navigation math (docs/design/loop-waveform-editor.md §4.1, §4.5): elastic panning and animations.
@Suite("Waveform navigation")
struct WaveformNavigationTests {
    /// 100 s at 10 pt/s in a 200 pt view: 20 s visible, the start can go from 0 to 80 s.
    private var zoomed: WaveformViewport {
        var viewport = WaveformViewport(duration: 100, width: 200)
        viewport.zoom(toPointsPerSecond: 10, around: 0)
        return viewport
    }

    @Test func panningInsideTheSongMovesTheView() {
        let (viewport, overscroll) = LoopWaveformController.panned(zoomed, overscroll: 0, by: 50, elastic: true)
        #expect(viewport.startTime == 5)
        #expect(overscroll == 0)
    }

    @Test func panningPastAnEndStretchesTheRubberBandAndBackTakesItUp() {
        var (viewport, overscroll) = LoopWaveformController.panned(zoomed, overscroll: 0, by: -30, elastic: true)
        #expect(viewport.startTime == 0)
        #expect(overscroll == -30)
        (viewport, overscroll) = LoopWaveformController.panned(viewport, overscroll: overscroll, by: 40, elastic: true)
        #expect(overscroll == 0)
        #expect(viewport.startTime == 1) // 30 pt took up the band, 10 pt moved the view
        var end = zoomed
        end.scroll(toStartTime: 80)
        (viewport, overscroll) = LoopWaveformController.panned(end, overscroll: 0, by: 25, elastic: true)
        #expect(viewport.startTime == 80 && overscroll == 25)
    }

    @Test func aWheelNeverOverscrolls() {
        let (viewport, overscroll) = LoopWaveformController.panned(zoomed, overscroll: 0, by: -30, elastic: false)
        #expect(viewport.startTime == 0 && overscroll == 0)
    }

    @Test func theRubberBandFollowsLessAndLess() {
        let near = WaveformViewport.rubberBand(10, dimension: 200)
        let far = WaveformViewport.rubberBand(1000, dimension: 200)
        #expect(near > 0 && near < 10)
        #expect(far < 200)
    }

    @Test func animationsEaseFromStartToEnd() {
        let from = zoomed
        var to = from
        to.zoomToFit()
        let animation = ViewportAnimation(from: from, to: to, start: 10, duration: 0.2)
        let first = animation.viewport(at: 10).0
        #expect(abs(first.pointsPerSecond - from.pointsPerSecond) < 1e-9 && abs(first.startTime - from.startTime) < 1e-9)
        let (middle, middleDone) = animation.viewport(at: 10.1)
        #expect(!middleDone)
        #expect(middle.pointsPerSecond < from.pointsPerSecond && middle.pointsPerSecond > to.pointsPerSecond)
        let (end, done) = animation.viewport(at: 10.3)
        #expect(done && end == to)
    }
}
