import AVFoundation

/// Pure planning for A-B repeat; ``AudioEngine`` does the actual scheduling.
///
/// A region plays as a sequence of steps on the player timeline:
/// `[leadIn] audio(1) pause(1) audio(2) pause(2) … audio(N) pauseAfter`. A lead-in plays from a
/// position before the region up to its start and isn't a repeat. Pauses are silence and are split
/// into chunks of at most ``Timing/pauseChunk`` frames. The engine appends steps a little ahead of
/// playback, and the next region's schedule right behind this one's last step (its timeline starts there);
/// this type maps player sample times back to positions in the region.
struct LoopSchedule {
    /// A sanitized ``LoopRegion`` in frames of the current item.
    struct Plan: Equatable {
        var start: AVAudioFramePosition
        var end: AVAudioFramePosition
        /// ≥ 1; `nil` repeats forever.
        var repeatCount: Int?
        /// Wall-clock seconds.
        var pauseBetween: TimeInterval
        var pauseAfter: TimeInterval

        /// Regions shorter than this are extended (very short loops would flood the main actor).
        static let minimumDuration: TimeInterval = 0.1

        /// `nil` when the region is empty or inverted.
        init?(_ region: LoopRegion, sampleRate: Double, length: AVAudioFramePosition) {
            guard region.start.isFinite, region.end.isFinite, region.end > region.start, length > 0 else { return nil }
            // Clamp in floating point first: converting a huge (finite) time to an integer would trap.
            func frame(_ time: TimeInterval) -> AVAudioFramePosition {
                AVAudioFramePosition((time * sampleRate).rounded().clamped(to: 0...Double(length)))
            }
            start = min(frame(region.start), length - 1)
            let minimumEnd = start + AVAudioFramePosition(Self.minimumDuration * sampleRate)
            end = max(frame(region.end), minimumEnd).clamped(to: (start + 1)...length)
            repeatCount = region.repeatCount.map { max(1, $0) }
            pauseBetween = Self.sanitize(region.pauseBetweenRepeats)
            pauseAfter = Self.sanitize(region.pauseAfter)
        }

        func isLast(_ repeatNumber: Int) -> Bool {
            repeatCount.map { repeatNumber >= $0 } ?? false
        }

        func pause(after repeatNumber: Int) -> TimeInterval {
            isLast(repeatNumber) ? pauseAfter : pauseBetween
        }

        /// Non-negative and finite; capped at a day so frame counts can't overflow.
        private static func sanitize(_ seconds: TimeInterval) -> TimeInterval {
            seconds.isFinite ? min(max(0, seconds), 86_400) : 0
        }
    }

    enum Phase: Equatable {
        /// Approaching the region from before its start (repeat number 1).
        case leadIn(from: AVAudioFramePosition)
        case audio(from: AVAudioFramePosition)
        /// The pause after the repeat; between repeats or after the last one, depending on the plan.
        case pause(elapsed: AVAudioFramePosition)
    }

    struct Cursor: Equatable {
        var repeatNumber: Int
        var phase: Phase
    }

    /// Converts pause seconds to player frames (pauses are wall-clock, so they scale with the rate).
    struct Timing {
        var pauseFramesPerSecond: Double
        var pauseChunk: AVAudioFramePosition

        func frames(_ seconds: TimeInterval) -> AVAudioFramePosition {
            AVAudioFramePosition((seconds * pauseFramesPerSecond).rounded())
        }
    }

    /// A step scheduled on the player.
    struct Step {
        let token: Int
        let cursor: Cursor
        let frameCount: AVAudioFramePosition
        let timelineStart: AVAudioFramePosition
        var timelineEnd: AVAudioFramePosition { timelineStart + frameCount }
    }

    enum Location: Equatable {
        case playing(Cursor)
        /// The final step has played.
        case finished(repeatNumber: Int)
    }

    private(set) var plan: Plan
    /// Scheduled steps in timeline order; fully played ones are pruned.
    private(set) var steps: [Step] = []
    /// Where the next step starts; `nil` once the final step is scheduled.
    private(set) var nextCursor: Cursor?
    /// Number of leading `steps` the player has rendered.
    private var renderedCount = 0
    var renderedStepCount: Int { renderedCount }
    private var lastRepeat: Int

    /// Where the first step starts on the player timeline.
    let timelineStart: AVAudioFramePosition

    /// A timeline starting at sample time `timelineStart` that plays `plan` from `cursor`.
    init(plan: Plan, cursor: Cursor, timelineStart: AVAudioFramePosition = 0) {
        self.plan = plan
        self.timelineStart = timelineStart
        let cursor = Self.normalized(cursor, in: plan)
        nextCursor = cursor
        lastRepeat = cursor.repeatNumber
    }

    // MARK: Scheduling

    /// Appends the step at ``nextCursor``, or returns `nil` when the region has nothing left.
    mutating func appendNextStep(token: Int, timing: Timing) -> Step? {
        guard let cursor = nextCursor, let next = Self.step(at: cursor, plan: plan, timing: timing) else {
            nextCursor = nil
            return nil
        }
        let step = Step(token: token, cursor: next.cursor, frameCount: next.frames,
                        timelineStart: steps.last?.timelineEnd ?? timelineStart)
        steps.append(step)
        nextCursor = next.following
        lastRepeat = step.cursor.repeatNumber
        return step
    }

    /// `true` while fewer than `steps` steps or `frames` frames are scheduled but not yet rendered.
    func needsMoreSteps(steps minimumSteps: Int, frames minimumFrames: AVAudioFramePosition) -> Bool {
        guard nextCursor != nil else { return false }
        let pending = steps[renderedCount...]
        return pending.count < minimumSteps || pending.reduce(0) { $0 + $1.frameCount } < minimumFrames
    }

    /// Records that the step with `token` (and every step before it) has been rendered.
    /// - Returns: `false` if the token doesn't belong to this timeline.
    mutating func markRendered(token: Int) -> Bool {
        guard let index = steps.firstIndex(where: { $0.token == token }) else { return false }
        renderedCount = max(renderedCount, index + 1)
        return true
    }

    /// `true` if a step that ends by sample time `time` hasn't been reported rendered yet.
    func hasUnrenderedStep(endingBy time: AVAudioFramePosition) -> Bool {
        steps[renderedCount...].contains { $0.timelineEnd <= time }
    }

    /// All steps, including the final one, have been rendered.
    var hasRenderedEverything: Bool {
        nextCursor == nil && renderedCount == steps.count
    }

    /// Where the final step ends on the timeline, once it's scheduled.
    var timelineEnd: AVAudioFramePosition? {
        nextCursor == nil ? steps.last?.timelineEnd : nil
    }

    /// Drops steps that ended before sample time `time`, keeping the last one.
    mutating func prune(before time: AVAudioFramePosition) {
        let count = min(steps.prefix { $0.timelineEnd <= time }.count, steps.count - 1)
        guard count > 0 else { return }
        steps.removeFirst(count)
        renderedCount = max(0, renderedCount - count)
    }

    // MARK: Plan changes (same range)

    /// Index of the first scheduled step, from `index` on, that `newPlan` would schedule differently.
    /// `nil` means every scheduled step stays valid and ``adopt(_:timing:)`` can switch plans seamlessly.
    func firstMismatch(from index: Int, under newPlan: Plan, timing: Timing) -> Int? {
        guard steps.indices.contains(index) else { return nil }
        var cursor: Cursor? = Self.normalized(steps[index].cursor, in: newPlan)
        for position in index..<steps.count {
            guard let current = cursor,
                  let expected = Self.step(at: current, plan: newPlan, timing: timing),
                  expected.cursor == steps[position].cursor, expected.frames == steps[position].frameCount
            else { return position }
            cursor = expected.following
        }
        return nil
    }

    /// Uses `newPlan` for the steps not scheduled yet. Only valid when ``firstMismatch(from:under:timing:)`` is `nil`.
    mutating func adopt(_ newPlan: Plan, timing: Timing) {
        plan = newPlan
        if let count = newPlan.repeatCount { lastRepeat = min(lastRepeat, count) }
        if let last = steps.last {
            nextCursor = Self.step(at: last.cursor, plan: newPlan, timing: timing)?.following
        } else if let cursor = nextCursor {
            nextCursor = Self.normalized(cursor, in: newPlan)
        }
    }

    /// The rate changed at `time` by `factor` (new / old). A pause playing then rendered its frames so far at the old
    /// rate, so its elapsed frames are rescaled; the rest of it plays at the new rate. Silence already scheduled stays
    /// as it is: a chunk or two (half a second or so) of the pause is off by the rate change.
    mutating func rescalePause(at time: AVAudioFramePosition, by factor: Double) {
        guard let index = steps.lastIndex(where: { $0.timelineStart <= time }), time < steps[index].timelineEnd else { return }
        let playing = steps[index].cursor.advanced(by: time - steps[index].timelineStart)
        guard case .pause(let rendered) = playing.phase, case .pause(let rescaled) = playing.rescaledPause(by: factor).phase else { return }
        let shift = rescaled - rendered
        let repeatNumber = playing.repeatNumber
        let shifted = { (cursor: Cursor) -> Cursor in
            guard cursor.repeatNumber == repeatNumber, case .pause = cursor.phase else { return cursor }
            return cursor.advanced(by: shift)
        }
        for i in index..<steps.count {
            let step = steps[i]
            steps[i] = Step(token: step.token, cursor: shifted(step.cursor), frameCount: step.frameCount, timelineStart: step.timelineStart)
        }
        nextCursor = nextCursor.map(shifted)
    }

    // MARK: Position

    func location(at time: AVAudioFramePosition) -> Location {
        guard let index = steps.lastIndex(where: { $0.timelineStart <= time }) else {
            if let first = steps.first { return .playing(first.cursor) }
            return nextCursor.map(Location.playing) ?? .finished(repeatNumber: lastRepeat)
        }
        let step = steps[index]
        let offset = time - step.timelineStart
        if offset < step.frameCount { return .playing(step.cursor.advanced(by: offset)) }
        // Past everything scheduled: either the region is over or the player ran dry.
        return nextCursor.map(Location.playing) ?? .finished(repeatNumber: step.cursor.repeatNumber)
    }

    /// Index of the step playing at `time` (the last one if playback is past all of them).
    func stepIndex(at time: AVAudioFramePosition) -> Int? {
        steps.lastIndex { $0.timelineStart <= time } ?? (steps.isEmpty ? nil : 0)
    }

    /// Item frame at `time`; pauses and the finished state report the region's end.
    func frame(at time: AVAudioFramePosition) -> AVAudioFramePosition {
        guard case .playing(let cursor) = location(at: time) else { return plan.end }
        switch cursor.phase {
        case .leadIn(let frame), .audio(let frame): return frame
        case .pause: return plan.end
        }
    }

    func status(at time: AVAudioFramePosition, timing: Timing) -> LoopStatus {
        let cursor: Cursor
        switch location(at: time) {
        case .finished(let repeatNumber): return LoopStatus(repeatNumber: repeatNumber, pauseRemaining: nil)
        case .playing(let playing): cursor = playing
        }
        switch cursor.phase {
        case .leadIn:
            return LoopStatus(repeatNumber: 1, pauseRemaining: nil, isLeadIn: true)
        case .audio:
            return LoopStatus(repeatNumber: cursor.repeatNumber, pauseRemaining: nil)
        case .pause(let elapsed):
            let total = timing.frames(plan.pause(after: cursor.repeatNumber))
            let remaining = Double(max(0, total - elapsed)) / timing.pauseFramesPerSecond
            return LoopStatus(repeatNumber: cursor.repeatNumber, pauseRemaining: remaining)
        }
    }

    // MARK: Planning

    /// The step starting at `cursor` and the cursor following it (`nil` = it's the final step).
    /// `nil` when nothing plays from `cursor` (an exhausted final pause).
    private static func step(
        at cursor: Cursor, plan: Plan, timing: Timing
    ) -> (cursor: Cursor, frames: AVAudioFramePosition, following: Cursor?)? {
        let repeatNumber = cursor.repeatNumber
        let nextRepeat = plan.isLast(repeatNumber) ? nil : Cursor(repeatNumber: repeatNumber + 1, phase: .audio(from: plan.start))
        let pauseFrames = timing.frames(plan.pause(after: repeatNumber))
        switch cursor.phase {
        case .leadIn(let from):
            return (cursor, plan.start - from, Cursor(repeatNumber: 1, phase: .audio(from: plan.start)))
        case .audio(let from):
            let following = pauseFrames > 0 ? Cursor(repeatNumber: repeatNumber, phase: .pause(elapsed: 0)) : nextRepeat
            return (cursor, plan.end - from, following)
        case .pause(let elapsed):
            guard elapsed < pauseFrames else {
                return nextRepeat.flatMap { step(at: $0, plan: plan, timing: timing) }
            }
            let chunk = min(pauseFrames - elapsed, timing.pauseChunk)
            let following = elapsed + chunk < pauseFrames
                ? Cursor(repeatNumber: repeatNumber, phase: .pause(elapsed: elapsed + chunk))
                : nextRepeat
            return (cursor, chunk, following)
        }
    }

    /// Fits `cursor` into `plan`: repeat number within the count, audio position within the range,
    /// a lead-in only before the start.
    static func normalized(_ cursor: Cursor, in plan: Plan) -> Cursor {
        var cursor = cursor
        cursor.repeatNumber = max(1, plan.repeatCount.map { min(cursor.repeatNumber, $0) } ?? cursor.repeatNumber)
        switch cursor.phase {
        case .leadIn(let frame) where frame >= 0 && frame < plan.start:
            cursor.repeatNumber = 1
        case .leadIn(let frame), .audio(let frame):
            cursor.phase = .audio(from: frame.clamped(to: plan.start...(plan.end - 1)))
        case .pause:
            break
        }
        return cursor
    }

    /// Where playback enters `plan` from item `frame`: a lead-in before the start, the given repeat
    /// inside the region, and the start of that repeat at or after the end.
    static func entry(at frame: AVAudioFramePosition, in plan: Plan, repeatNumber: Int) -> Cursor {
        if frame < plan.start { return Cursor(repeatNumber: 1, phase: .leadIn(from: max(0, frame))) }
        let from = frame < plan.end ? frame : plan.start
        return normalized(Cursor(repeatNumber: repeatNumber, phase: .audio(from: from)), in: plan)
    }
}

extension LoopSchedule.Cursor {
    func advanced(by frames: AVAudioFramePosition) -> Self {
        switch phase {
        case .leadIn(let from): Self(repeatNumber: repeatNumber, phase: .leadIn(from: from + frames))
        case .audio(let from): Self(repeatNumber: repeatNumber, phase: .audio(from: from + frames))
        case .pause(let elapsed): Self(repeatNumber: repeatNumber, phase: .pause(elapsed: elapsed + frames))
        }
    }

    /// After a rate change by `factor` (new / old): a pause's elapsed frames at the new rate. Audio positions are item
    /// frames and stay.
    func rescaledPause(by factor: Double) -> Self {
        guard case .pause(let elapsed) = phase else { return self }
        return Self(repeatNumber: repeatNumber, phase: .pause(elapsed: AVAudioFramePosition((Double(elapsed) * factor).rounded())))
    }
}
