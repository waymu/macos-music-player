import Foundation
import SwiftUI
import Testing
@testable import SimpleMusicPlayer

@Suite("Playback clock schedule")
struct PlaybackClockScheduleTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000.3)

    @Test func ticksOnTheSharedGridAfterTheStart() {
        let ticks = Array(PlaybackClockSchedule(interval: 0.5, paused: false).entries(from: start, mode: .normal).prefix(4))
        #expect(ticks.map(\.timeIntervalSinceReferenceDate) == [1000.3, 1000.5, 1001.0, 1001.5])
    }

    @Test func aStartOnTheGridDoesNotRepeat() {
        let onGrid = Date(timeIntervalSinceReferenceDate: 1001)
        let ticks = Array(PlaybackClockSchedule(interval: 1, paused: false).entries(from: onGrid, mode: .normal).prefix(3))
        #expect(ticks.map(\.timeIntervalSinceReferenceDate) == [1001, 1002, 1003])
    }

    @Test func pausedHasOnlyTheStart() {
        #expect(Array(PlaybackClockSchedule(interval: 0.25, paused: true).entries(from: start, mode: .normal)) == [start])
    }

    @Test func lowFrequencyTicksAtMostOnceASecond() {
        let ticks = Array(PlaybackClockSchedule(interval: 0.25, paused: false).entries(from: start, mode: .lowFrequency).prefix(3))
        #expect(ticks.map(\.timeIntervalSinceReferenceDate) == [1000.3, 1001.0, 1002.0])
    }
}
