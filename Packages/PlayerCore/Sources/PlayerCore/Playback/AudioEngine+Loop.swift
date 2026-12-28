import AVFoundation

/// A-B repeat: each region's repeats and pauses are planned by ``LoopSchedule`` and scheduled on the player a few
/// steps ahead of playback, from `.dataRendered` callbacks. The next region in the cycle (after the last, the first) is
/// scheduled right behind the last step of the one playing, so the player never stops between them and playback never
/// leaves the loops (§2.1, decision 43).
extension AudioEngine {
    /// Real-time, the change is applied in the next pass after the frame (its reschedule waits for the render thread,
    /// §8), in order with the other calls; until then the position reads as the jump's target and there's no loop status
    /// (the new loop's first play). Offline (tests) it's applied at once.
    public func setLoops(_ sequence: LoopSequence?, from time: TimeInterval?) {
        guard defersWork else { return applyLoops(sequence, from: time) }
        enqueue(.loops(sequence, from: time))
    }

    func applyLoops(_ sequence: LoopSequence?, from time: TimeInterval?) {
        guard let item else { return }
        // A jump replaces whatever is scheduled, so it doesn't settle first: settling could report the next loop to the
        // controller after it set the state it's jumping to. Neither does going back to normal playback.
        let jump = time.map { Self.frame(for: $0, in: item) }
        guard let sequence, sequence.regions.indices.contains(sequence.index) else {
            guard loop != nil || jump != nil else { return }
            let frame = jump ?? currentFrame
            clearLoops()
            startSegment(from: frame)
            return
        }
        let plans = sequence.regions.compactMap { LoopSchedule.Plan($0, sampleRate: item.sampleRate, length: item.length) }
        guard plans.count == sequence.regions.count else {
            Log.playback.error("Ignoring loops with an invalid region (\(sequence.regions.count) regions)")
            return
        }
        if let jump {
            loopIndex = sequence.index
            loopPlans = plans
            return startLoop(plans[sequence.index], at: LoopSchedule.entry(at: jump, in: plans[sequence.index], repeatNumber: 1))
        }
        let reported = loop == nil ? nil : loopIndex
        settleLoops(at: timelinePosition)
        var index = sequence.index
        if let reported, index == reported, loop == nil || loopIndex != reported {
            // An update of the loop that was playing, but playback went on to the next one (or past the last) before
            // the controller heard of it; it just has, through the delegate. The update applies from where playback is.
            guard loop != nil else { return }
            index = min(loopIndex, plans.count - 1)
        }
        let plan = plans[index]
        loopIndex = index
        guard let loop, loop.plan.start == plan.start, loop.plan.end == plan.end else {
            loopPlans = plans
            return startLoop(plan, at: LoopSchedule.entry(at: currentFrame, in: plan, repeatNumber: 1))
        }
        guard plans == loopPlans else {
            // The other loops changed. If the next one is already on the player, reschedule from here.
            loopPlans = plans
            if queuedLoop != nil {
                return replanLoop(plan, at: timelinePosition)
            }
            return updateLoop(to: plan)
        }
        updateLoop(to: plan)
    }

    /// Applies new counts/pauses to the playing region without interrupting what's playing when possible:
    /// seamlessly if the scheduled steps stay valid, at the start of the next pause if only that pause
    /// changes, otherwise right away from the current position.
    func updateLoop(to plan: LoopSchedule.Plan) {
        guard let loop else { return }
        let time = timelinePosition
        guard let index = loop.stepIndex(at: time) else {
            self.loop?.adopt(plan, timing: loopTiming)
            return
        }
        switch loop.firstMismatch(from: index, under: plan, timing: loopTiming) {
        case nil:
            deferredLoopPlan = nil
            self.loop?.adopt(plan, timing: loopTiming)
            if queuedLoop != nil, self.loop?.nextCursor != nil {
                // It plays more often now, but what came after its old last play is on the player already.
                return replanLoop(plan, at: time)
            }
            topUpLoop()
        case let mismatch? where mismatch > index && loop.steps[mismatch].cursor.isPause && queuedLoop == nil:
            deferredLoopPlan = (plan, loop.steps[mismatch - 1].token)
        default:
            replanLoop(plan, at: time)
        }
    }

    /// The plan in effect for `loop`. A deferred same-range update counts as applied whenever playback
    /// restarts (seek, resume, device or speed change); otherwise the restart would drop it.
    func effectivePlan(for loop: LoopSchedule) -> LoopSchedule.Plan {
        deferredLoopPlan?.plan ?? loop.plan
    }

    func replanLoop(_ plan: LoopSchedule.Plan, at time: AVAudioFramePosition) {
        guard let loop, case .playing(let cursor) = loop.location(at: time) else { return }
        startLoop(plan, at: cursor)
    }

    func startLoop(_ plan: LoopSchedule.Plan, at cursor: LoopSchedule.Cursor) {
        haltPlayer()
        segment = nil
        hasFinished = false
        queuedLoop = nil
        loop = LoopSchedule(plan: plan, cursor: cursor)
        topUpLoop()
        restartTimeline()
    }

    /// Drops the loops (back to normal playback).
    func clearLoops() {
        loop = nil
        queuedLoop = nil
        loopPlans = []
        loopIndex = 0
    }

    /// Schedules loop steps until a little audio is queued ahead of what the player has rendered; once the playing
    /// region's final step is scheduled, the next region in the cycle goes right behind it (after the last, the first; a
    /// single region follows itself). A region that plays forever never gets there.
    func topUpLoop() {
        guard let item, loop != nil else { return }
        let timing = loopTiming
        let minimumFrames = AVAudioFramePosition(0.5 * item.sampleRate)
        for _ in 0..<16 where loop?.needsMoreSteps(steps: 2, frames: minimumFrames) == true {
            lastToken += 1
            guard let step = loop?.appendNextStep(token: lastToken, timing: timing) else { break }
            scheduleLoopStep(step, of: item)
        }
        if queuedLoop == nil, let end = loop?.timelineEnd, !loopPlans.isEmpty {
            let next = loopPlans[(loopIndex + 1) % loopPlans.count]
            queuedLoop = LoopSchedule(plan: next, cursor: .init(repeatNumber: 1, phase: .audio(from: next.start)), timelineStart: end)
        }
        for _ in 0..<16 where queuedLoop?.needsMoreSteps(steps: 2, frames: minimumFrames) == true {
            lastToken += 1
            guard let step = queuedLoop?.appendNextStep(token: lastToken, timing: timing) else { break }
            scheduleLoopStep(step, of: item)
        }
        if loop?.hasRenderedEverything == true { advanceLoops() }
    }

    func scheduleLoopStep(_ step: LoopSchedule.Step, of item: Item) {
        let frameCount = AVAudioFrameCount(clamping: step.frameCount)
        let completion = completionHandler(token: step.token)
        switch step.cursor.phase {
        case .leadIn(let from), .audio(let from):
            graph.player.scheduleSegment(item.file, startingFrame: from, frameCount: frameCount, at: nil,
                                         completionCallbackType: .dataRendered, completionHandler: completion)
        case .pause:
            guard let silence = graph.silence(frameCount: frameCount) else {
                Log.playback.fault("Can't allocate silence for a loop pause")
                return
            }
            graph.player.scheduleBuffer(silence, at: nil, options: [],
                                        completionCallbackType: .dataRendered, completionHandler: completion)
        }
    }

    func loopStepDidRender(token: Int) {
        if queuedLoop?.markRendered(token: token) == true {
            // Completions arrived out of order: playback is in the next region already.
            return advanceLoops()
        }
        guard loop?.markRendered(token: token) == true else { return }
        if let deferred = deferredLoopPlan, deferred.token == token {
            deferredLoopPlan = nil
            replanLoop(deferred.plan, at: timelinePosition)
            return
        }
        loop?.prune(before: timelinePosition)
        topUpLoop()
    }

    /// The playing region has rendered everything: playback is in the next region of the cycle.
    func advanceLoops() {
        guard let next = queuedLoop else { return }
        queuedLoop = nil
        loop = next
        loopIndex = (loopIndex + 1) % max(1, loopPlans.count)
        delegate?.audioOutputDidStartLoop(at: loopIndex)
        topUpLoop()
    }

    /// Before playback restarts from a position (seek, pause, speed or device change, new loops): the next region, if
    /// playback has already reached it, becomes the playing one.
    func settleLoops(at time: AVAudioFramePosition) {
        while loop != nil, let next = queuedLoop, let first = next.steps.first, time >= first.timelineStart {
            advanceLoops()
        }
    }

    var loopTiming: LoopSchedule.Timing {
        let sampleRate = graph.sampleRate
        return .init(pauseFramesPerSecond: sampleRate * Double(appliedRate),
                     pauseChunk: AVAudioFramePosition((sampleRate * AudioEngineGraph.silenceChunk).rounded()))
    }

    /// The region schedule playing at `time`: the next one once playback has reached its first step.
    func loopSchedule(at time: AVAudioFramePosition) -> LoopSchedule? {
        if let next = queuedLoop, let first = next.steps.first, time >= first.timelineStart { return next }
        return loop
    }

    func currentRepeatNumber(in loop: LoopSchedule) -> Int {
        switch loop.location(at: timelinePosition) {
        case .playing(let cursor): cursor.repeatNumber
        case .finished(let repeatNumber): repeatNumber
        }
    }
}

private extension LoopSchedule.Cursor {
    var isPause: Bool {
        if case .pause = phase { true } else { false }
    }
}
