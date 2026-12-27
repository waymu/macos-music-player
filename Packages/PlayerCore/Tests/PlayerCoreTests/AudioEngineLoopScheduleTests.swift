import AVFoundation
import Testing
@testable import PlayerCore

/// Pure planning logic behind A-B repeat. Uses 10 frames per second so frame counts are readable.
@Suite("LoopSchedule")
struct LoopScheduleTests {
    private let timing = LoopSchedule.Timing(pauseFramesPerSecond: 10, pauseChunk: 10)

    private func plan(start: Double = 1, end: Double = 2, count: Int? = 2, between: Double = 0, after: Double = 0) throws -> LoopSchedule.Plan {
        try #require(LoopSchedule.Plan(LoopRegion(start: start, end: end, repeatCount: count, pauseBetweenRepeats: between, pauseAfter: after),
                                       sampleRate: 10, length: 100))
    }

    private func cursor(_ repeatNumber: Int, _ phase: LoopSchedule.Phase) -> LoopSchedule.Cursor {
        .init(repeatNumber: repeatNumber, phase: phase)
    }

    /// Appends steps until the region is fully scheduled.
    private func allSteps(_ schedule: inout LoopSchedule) -> [LoopSchedule.Step] {
        var token = 0
        while true {
            token += 1
            guard schedule.appendNextStep(token: token, timing: timing) != nil else { return schedule.steps }
        }
    }

    @Test func planSanitizesTheRegion() throws {
        #expect(LoopSchedule.Plan(LoopRegion(start: 2, end: 1, repeatCount: 1), sampleRate: 10, length: 100) == nil)
        #expect(LoopSchedule.Plan(LoopRegion(start: .nan, end: 1, repeatCount: 1), sampleRate: 10, length: 100) == nil)
        let sanitized = try #require(LoopSchedule.Plan(
            LoopRegion(start: -1, end: 50, repeatCount: 0, pauseBetweenRepeats: -3, pauseAfter: .infinity),
            sampleRate: 10, length: 100))
        #expect(sanitized.start == 0 && sanitized.end == 100)
        #expect(sanitized.repeatCount == 1)
        #expect(sanitized.pauseBetween == 0 && sanitized.pauseAfter == 0)
        let huge = try #require(LoopSchedule.Plan(
            LoopRegion(start: 1e300, end: 2e300, repeatCount: 1, pauseBetweenRepeats: 1e300, pauseAfter: 1e300),
            sampleRate: 10, length: 100))
        #expect(huge.start == 99 && huge.end == 100, "absurd times clamp instead of overflowing")
        #expect(huge.pauseBetween == 86_400 && huge.pauseAfter == 86_400)
        let tiny = try #require(LoopSchedule.Plan(LoopRegion(start: 5, end: 5.01, repeatCount: 1), sampleRate: 1_000, length: 10_000))
        #expect(tiny.end - tiny.start == 100, "extended to the minimum duration")
    }

    @Test func stepsAlternateRepeatsAndChunkedPauses() throws {
        var schedule = LoopSchedule(plan: try plan(between: 1.5, after: 0.5), cursor: cursor(1, .audio(from: 10)))
        let steps = allSteps(&schedule)
        #expect(steps.map(\.cursor) == [
            cursor(1, .audio(from: 10)), cursor(1, .pause(elapsed: 0)), cursor(1, .pause(elapsed: 10)),
            cursor(2, .audio(from: 10)), cursor(2, .pause(elapsed: 0)),
        ])
        #expect(steps.map(\.frameCount) == [10, 10, 5, 10, 5])
        #expect(steps.map(\.timelineStart) == [0, 10, 20, 25, 35])
        #expect(schedule.nextCursor == nil)
    }

    /// The user's example (v2 brief): each loop plays 3 times with 1 s between plays, then 2 s before the next loop.
    /// One 1 s loop: play, 1 s, play, 1 s, play, 2 s = 7 s on the timeline, sample-accurate.
    @Test func threePlaysOneSecondBetweenTwoSecondsAfter() throws {
        var schedule = LoopSchedule(plan: try plan(start: 1, end: 2, count: 3, between: 1, after: 2), cursor: cursor(1, .audio(from: 10)))
        let steps = allSteps(&schedule)
        #expect(steps.map(\.cursor) == [
            cursor(1, .audio(from: 10)), cursor(1, .pause(elapsed: 0)),
            cursor(2, .audio(from: 10)), cursor(2, .pause(elapsed: 0)),
            cursor(3, .audio(from: 10)), cursor(3, .pause(elapsed: 0)), cursor(3, .pause(elapsed: 10)),
        ])
        #expect(steps.map(\.frameCount) == [10, 10, 10, 10, 10, 10, 10])
        #expect(steps.map(\.timelineStart) == [0, 10, 20, 30, 40, 50, 60])
        #expect(schedule.nextCursor == nil)
    }

    @Test func zeroPausesScheduleRepeatsBackToBack() throws {
        var schedule = LoopSchedule(plan: try plan(count: 3), cursor: cursor(1, .audio(from: 15)))
        let steps = allSteps(&schedule)
        #expect(steps.map(\.cursor) == [cursor(1, .audio(from: 15)), cursor(2, .audio(from: 10)), cursor(3, .audio(from: 10))])
        #expect(steps.map(\.frameCount) == [5, 10, 10])
    }

    @Test func leadInPrecedesTheFirstRepeat() throws {
        var schedule = LoopSchedule(plan: try plan(count: 1), cursor: LoopSchedule.entry(at: 4, in: try plan(count: 1), repeatNumber: 1))
        let steps = allSteps(&schedule)
        #expect(steps.map(\.cursor) == [cursor(1, .leadIn(from: 4)), cursor(1, .audio(from: 10))])
        #expect(steps.map(\.frameCount) == [6, 10])
        #expect(schedule.status(at: 3, timing: timing) == LoopStatus(repeatNumber: 1, pauseRemaining: nil, isLeadIn: true))
        #expect(schedule.frame(at: 3) == 7)
    }

    @Test func entryRules() throws {
        let plan = try plan()
        #expect(LoopSchedule.entry(at: 3, in: plan, repeatNumber: 2) == cursor(1, .leadIn(from: 3)))
        #expect(LoopSchedule.entry(at: 12, in: plan, repeatNumber: 2) == cursor(2, .audio(from: 12)))
        #expect(LoopSchedule.entry(at: 20, in: plan, repeatNumber: 2) == cursor(2, .audio(from: 10)))
        #expect(LoopSchedule.entry(at: 12, in: plan, repeatNumber: 9) == cursor(2, .audio(from: 12)), "repeat within the count")
    }

    @Test func positionsMapThroughTheTimeline() throws {
        var schedule = LoopSchedule(plan: try plan(between: 1), cursor: cursor(1, .audio(from: 10)))
        _ = allSteps(&schedule) // audio(1) 0..<10, pause 10..<20, audio(2) 20..<30
        #expect(schedule.frame(at: 4) == 14)
        #expect(schedule.status(at: 4, timing: timing) == LoopStatus(repeatNumber: 1, pauseRemaining: nil))
        #expect(schedule.frame(at: 13) == 20, "pauses report the region end")
        #expect(schedule.status(at: 13, timing: timing) == LoopStatus(repeatNumber: 1, pauseRemaining: 0.7))
        #expect(schedule.frame(at: 25) == 15)
        #expect(schedule.location(at: 31) == .finished(repeatNumber: 2))
        schedule.markFinished()
        #expect(schedule.frame(at: 0) == 20)
        #expect(schedule.status(at: 0, timing: timing) == LoopStatus(repeatNumber: 2, pauseRemaining: nil))
    }

    @Test func lookaheadAndRenderTracking() throws {
        var schedule = LoopSchedule(plan: try plan(count: nil), cursor: cursor(1, .audio(from: 10)))
        #expect(schedule.needsMoreSteps(steps: 2, frames: 15))
        _ = schedule.appendNextStep(token: 1, timing: timing)
        _ = schedule.appendNextStep(token: 2, timing: timing)
        #expect(!schedule.needsMoreSteps(steps: 2, frames: 15))
        let known = schedule.markRendered(token: 1)
        let stale = schedule.markRendered(token: 99)
        #expect(known)
        #expect(!stale, "unknown tokens are stale")
        #expect(schedule.needsMoreSteps(steps: 2, frames: 15))
        #expect(schedule.hasUnrenderedStep(endingBy: 20))
        #expect(!schedule.hasUnrenderedStep(endingBy: 19))
        schedule.prune(before: 12)
        #expect(schedule.steps.map(\.token) == [2])
    }

    @Test func compatiblePlanChangesKeepScheduledSteps() throws {
        var schedule = LoopSchedule(plan: try plan(count: 2, between: 1), cursor: cursor(1, .audio(from: 10)))
        _ = schedule.appendNextStep(token: 1, timing: timing) // audio(1)
        _ = schedule.appendNextStep(token: 2, timing: timing) // pause(1)
        #expect(schedule.firstMismatch(from: 0, under: try plan(count: 5, between: 1), timing: timing) == nil)
        #expect(schedule.firstMismatch(from: 0, under: try plan(count: 2, between: 2), timing: timing) == nil,
                "a longer pause only adds chunks that aren't scheduled yet")
        #expect(schedule.firstMismatch(from: 0, under: try plan(count: 2, between: 0.5), timing: timing) == 1, "shorter pause")
        #expect(schedule.firstMismatch(from: 0, under: try plan(count: 1, between: 1, after: 0), timing: timing) == 1, "audio(1) became the last repeat")

        schedule.adopt(try plan(count: 5, between: 1), timing: timing)
        #expect(schedule.nextCursor == cursor(2, .audio(from: 10)))
    }
}
