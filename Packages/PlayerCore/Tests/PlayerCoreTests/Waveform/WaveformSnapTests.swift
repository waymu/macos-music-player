import Foundation
import Testing
@testable import PlayerCore

/// The zoom-dependent drag step and snapping a time to it.
@Suite("WaveformSnap")
struct WaveformSnapTests {
    @Test func dragStepTiers() {
        for pointsPerSecond in [0.5, 1, 10, 19.999] {
            #expect(WaveformSnap.dragStep(pointsPerSecond: pointsPerSecond) == 0.1, "\(pointsPerSecond) pt/s")
        }
        for pointsPerSecond in [20.0, 50, 199.9, 200] {
            #expect(WaveformSnap.dragStep(pointsPerSecond: pointsPerSecond) == 0.01, "\(pointsPerSecond) pt/s")
        }
        for pointsPerSecond in [200.001, 500, WaveformViewport.defaultMaximumPointsPerSecond, Double.infinity] {
            #expect(WaveformSnap.dragStep(pointsPerSecond: pointsPerSecond) == nil, "\(pointsPerSecond) pt/s")
        }
        for invalid in [0, -5, Double.nan, -Double.infinity] {
            #expect(WaveformSnap.dragStep(pointsPerSecond: invalid) == 0.1, "\(invalid) pt/s")
        }
    }

    @Test func snapsToTheNearestMultiple() {
        #expect(WaveformSnap.snapped(0.34, step: 0.1) == 0.3)
        #expect(WaveformSnap.snapped(0.36, step: 0.1) == 0.4)
        #expect(WaveformSnap.snapped(12.3449, step: 0.01) == 12.34)
        #expect(WaveformSnap.snapped(12.3451, step: 0.01) == 12.35)
        #expect(WaveformSnap.snapped(1.13, step: 0.25) == 1.25)
        #expect(WaveformSnap.snapped(1.12, step: 0.25) == 1)
        #expect(WaveformSnap.snapped(7.4, step: 2) == 8)
        #expect(abs(WaveformSnap.snapped(1, step: 0.3) - 0.9) < 1e-12)
    }

    @Test func decimalStepsGiveTheNearestDouble() {
        // 0.3, not 0.30000000000000004: the value prints and compares like the decimal the user sees.
        for tenths in 0..<20_000 {
            #expect(WaveformSnap.snapped(Double(tenths) / 10 + 0.03, step: 0.1) == Double(tenths) / 10)
        }
        for hundredths in 0..<20_000 {
            #expect(WaveformSnap.snapped(Double(hundredths) / 100 - 0.003, step: 0.01) == Double(hundredths) / 100)
        }
    }

    @Test func noStepOrNoTimeLeavesTheTime() {
        for step in [nil, 0, -0.1, .nan, .infinity] as [TimeInterval?] {
            #expect(WaveformSnap.snapped(1.234, step: step) == 1.234, "\(String(describing: step))")
        }
        #expect(WaveformSnap.snapped(.nan, step: 0.1).isNaN)
        #expect(WaveformSnap.snapped(.infinity, step: 0.1) == .infinity)
        #expect(WaveformSnap.snapped(1e308, step: 0.1) == 1e308, "no overflow to infinity")
        // The step at the current zoom feeds straight in.
        #expect(WaveformSnap.snapped(1.234, step: WaveformSnap.dragStep(pointsPerSecond: 500)) == 1.234)
    }
}
