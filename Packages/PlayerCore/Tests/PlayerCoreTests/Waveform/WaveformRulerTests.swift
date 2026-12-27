import Foundation
import Testing
@testable import PlayerCore

/// Ruler tick steps (the §3.3 table at both label spacings) and label text.
@Suite("WaveformRuler")
struct WaveformRulerTests {
    /// The design's table, finest first.
    private static let rows: [(major: TimeInterval, minor: TimeInterval, format: WaveformRuler.LabelFormat)] = [
        (0.1, 0.02, .tenths), (0.2, 0.05, .tenths), (0.5, 0.1, .tenths),
        (1, 0.25, .seconds), (2, 0.5, .seconds), (5, 1, .seconds),
        (10, 2, .seconds), (15, 5, .seconds), (30, 10, .seconds),
        (60, 15, .seconds), (120, 30, .seconds), (300, 60, .seconds),
        (600, 120, .seconds), (900, 300, .seconds), (1_800, 600, .seconds),
        (3_600, 900, .seconds),
    ]
    private let posix = Locale(identifier: "en_US_POSIX")

    @Test(arguments: [WaveformRuler.panelLabelSpacing, WaveformRuler.windowLabelSpacing])
    func eachRowIsChosenFromWhereItsLabelsAreFarEnoughApart(spacing: Double) {
        let rows = Self.rows
        for (index, row) in rows.enumerated() {
            let threshold = spacing / row.major // labels exactly `spacing` apart
            let atThreshold = WaveformRuler.step(pointsPerSecond: threshold, minimumSpacing: spacing)
            #expect(atThreshold == WaveformRuler.Step(major: row.major, minor: row.minor, format: row.format), "row \(index)")
            // Up to the next finer row's threshold, this row stays.
            let finer = index > 0 ? spacing / rows[index - 1].major : threshold * 3
            #expect(WaveformRuler.step(pointsPerSecond: (threshold + finer) / 2, minimumSpacing: spacing).major == row.major)
            // Just below the threshold, labels would crowd: the next coarser row.
            if index + 1 < rows.count {
                #expect(WaveformRuler.step(pointsPerSecond: threshold * (1 - 1e-6), minimumSpacing: spacing).major == rows[index + 1].major)
            }
        }
    }

    @Test func typicalViews() {
        // A 2-minute song fitted in the narrowest panel strip (236 pt): 30 s labels, 10 s minor ticks.
        let panel = WaveformRuler.step(pointsPerSecond: 236.0 / 120, minimumSpacing: WaveformRuler.panelLabelSpacing)
        #expect(panel == WaveformRuler.Step(major: 30, minor: 10, format: .seconds))
        // A 3:25 song fitted in a 1,000 pt window: 15 s.
        #expect(WaveformRuler.step(pointsPerSecond: 1_000.0 / 205, minimumSpacing: WaveformRuler.windowLabelSpacing).major == 15)
        // The deepest zoom: 0.1 s labels (69 pt apart), 0.02 s minor ticks, in either surface.
        for spacing in [WaveformRuler.panelLabelSpacing, WaveformRuler.windowLabelSpacing] {
            let deepest = WaveformRuler.step(pointsPerSecond: WaveformViewport.defaultMaximumPointsPerSecond, minimumSpacing: spacing)
            #expect(deepest == WaveformRuler.Step(major: 0.1, minor: 0.02, format: .tenths))
        }
        // A 3-hour file fitted in the panel: 1 h labels, 15 min minor ticks.
        let long = WaveformRuler.step(pointsPerSecond: 236.0 / 10_800, minimumSpacing: WaveformRuler.panelLabelSpacing)
        #expect(long == WaveformRuler.Step(major: 3_600, minor: 900, format: .seconds))
    }

    @Test func minorTicksCloserThanSixPointsAreDropped() {
        // A 10-hour file in the panel is past the table: still 1 h, and 15 min ticks would be 5.9 pt apart.
        let past = WaveformRuler.step(pointsPerSecond: 236.0 / 36_000, minimumSpacing: WaveformRuler.panelLabelSpacing)
        #expect(past.major == 3_600 && past.minor == nil)
        // A tight custom spacing: 0.1 s labels 20 pt apart, so 0.02 s ticks would be 4 pt apart.
        #expect(WaveformRuler.step(pointsPerSecond: 200, minimumSpacing: 20) == WaveformRuler.Step(major: 0.1, minor: nil, format: .tenths))
        // Exactly 6 pt apart: drawn.
        #expect(WaveformRuler.step(pointsPerSecond: 300, minimumSpacing: 20).minor == 0.02)
    }

    @Test func extremeAndInvalidZooms() {
        let coarsest = WaveformRuler.Step(major: 3_600, minor: nil, format: .seconds)
        for nothing in [0, -5, Double.nan, -Double.infinity, 1e-300] {
            #expect(WaveformRuler.step(pointsPerSecond: nothing, minimumSpacing: 48) == coarsest, "\(nothing) pt/s")
        }
        let finest = WaveformRuler.Step(major: 0.1, minor: 0.02, format: .tenths)
        for huge in [1e4, 1e300, Double.infinity] {
            #expect(WaveformRuler.step(pointsPerSecond: huge, minimumSpacing: 48) == finest, "\(huge) pt/s")
        }
        // A spacing that's negative or NaN counts as 0: the finest row fits at any zoom.
        #expect(WaveformRuler.step(pointsPerSecond: 0.01, minimumSpacing: .nan).major == 0.1)
        #expect(WaveformRuler.step(pointsPerSecond: 0.01, minimumSpacing: -48).major == 0.1)
        #expect(WaveformRuler.step(pointsPerSecond: 100, minimumSpacing: .infinity).major == 3_600)
    }

    // MARK: Labels

    @Test func secondsLabels() {
        func label(_ time: TimeInterval, duration: TimeInterval = 300) -> String {
            WaveformRuler.label(for: time, format: .seconds, duration: duration, locale: posix)
        }
        #expect(label(0) == "0:00")
        #expect(label(65) == "1:05")
        #expect(label(600) == "10:00")
        #expect(label(59.999_999) == "1:00", "rounded, not truncated: tick times carry floating-point error")
        #expect(label(3_599, duration: 3_599) == "59:59")
        #expect(label(3_600, duration: 3_599) == "1:00:00", "never 60:00")
    }

    @Test func tracksOfAnHourOrMoreShowHoursOnEveryLabel() {
        func label(_ time: TimeInterval) -> String {
            WaveformRuler.label(for: time, format: .seconds, duration: 3_600, locale: posix)
        }
        #expect(label(30) == "0:00:30")
        #expect(label(1_800) == "0:30:00")
        #expect(label(3_600) == "1:00:00")
        #expect(label(7_265) == "2:01:05")
        #expect(WaveformRuler.label(for: 3_723.4, format: .tenths, duration: 4_000, locale: posix) == "1:02:03.4")
    }

    @Test func tenthsLabels() {
        func label(_ time: TimeInterval) -> String {
            WaveformRuler.label(for: time, format: .tenths, duration: 300, locale: posix)
        }
        #expect(label(0) == "0:00.0")
        #expect(label(0.1 + 0.2) == "0:00.3")
        #expect(label(12.3) == "0:12.3")
        #expect(label(59.96) == "1:00.0")
        // Ticks at multiples of 0.1 s, as the view computes them, all read exactly.
        for tick in 0..<3_000 {
            let tenths = tick % 10
            let seconds = tick / 10
            let expected = "\(seconds / 60):\(seconds % 60 < 10 ? "0" : "")\(seconds % 60).\(tenths)"
            #expect(label(Double(tick) * 0.1) == expected)
        }
        #expect(WaveformRuler.label(for: 12.3, format: .tenths, duration: 300, locale: Locale(identifier: "de_DE")) == "0:12,3")
    }

    @Test func invalidTimesReadAsZeroAndNeverTrap() {
        for time in [-1, -Double.infinity, Double.nan, .infinity] {
            #expect(WaveformRuler.label(for: time, format: .seconds, duration: 300, locale: posix) == "0:00")
        }
        #expect(!WaveformRuler.label(for: 1e300, format: .tenths, duration: .nan, locale: posix).isEmpty)
    }
}
