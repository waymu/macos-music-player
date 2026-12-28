import AVFoundation

/// A-B repeat: each region's repeats and pauses are planned by ``LoopSchedule`` and scheduled on the player a few
/// steps ahead of playback, from `.dataRendered` callbacks. The next region is scheduled right behind the last step of
/// the one playing, and the rest of the item behind the last region, so the player never stops between them.
extension AudioEngine {
    /// Real-time, the change is applied in a later main-actor turn, after the UI has updated: its reschedule (the
    /// player's stop waits for the render thread) isn't part of the same busy period (§8). Until then the position
    /// reads as the jump's target and there's no loop status (the new loop's first play); any other call applies it
    /// first, so nothing acts on a stale state. Offline (tests) it's applied at once.
    public func setLoops(_ sequence: LoopSequence?, from time: TimeInterval?) {
        if pendingLoad == nil { applyPendingLoops() } // with an item to come, its loops replace any pending ones
        guard !graph.isOffline else { return applyLoops(sequence, from: time) }
        pendingLoops = (sequence, time)
        applyPendingSoon()
    }

    /// Applies a loops change that's waiting for its turn, if any.
    func applyPendingLoops() {
        guard let pending = pendingLoops else { return }
        pendingLoops = nil
        applyLoops(pending.sequence, from: pending.time)
    }

    private func applyLoops(_ sequence: LoopSequence?, from time: TimeInterval?) {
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
            followingLoops = Array(plans[(sequence.index + 1)...])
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
        let following = Array(plans[(index + 1)...])
        loopIndex = index
        guard let loop, loop.plan.start == plan.start, loop.plan.end == plan.end else {
            followingLoops = following
            return startLoop(plan, at: LoopSchedule.entry(at: currentFrame, in: plan, repeatNumber: 1))
        }
        guard following == followingLoops else {
            // What comes after this loop changed. If it's already on the player, reschedule from here.
            followingLoops = following
            if queuedLoop != nil || tail != nil {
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
            if queuedLoop != nil || tail != nil, self.loop?.nextCursor != nil {
                // It plays more often now, but what came after its old last play is on the player already.
                return replanLoop(plan, at: time)
            }
            topUpLoop()
        case let mismatch? where mismatch > index && loop.steps[mismatch].cursor.isPause && queuedLoop == nil && tail == nil:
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
        tail = nil
        loop = LoopSchedule(plan: plan, cursor: cursor)
        topUpLoop()
        restartTimeline()
    }

    /// Drops the loops (back to normal playback).
    func clearLoops() {
        loop = nil
        queuedLoop = nil
        tail = nil
        followingLoops = []
        loopIndex = 0
    }

    /// Schedules loop steps until a little audio is queued ahead of what the player has rendered; once the playing
    /// region's final step is scheduled, what follows it (the next region, or the rest of the item) goes right behind.
    func topUpLoop() {
        guard let item, loop != nil else { return }
        let timing = loopTiming
        let minimumFrames = AVAudioFramePosition(0.5 * item.sampleRate)
        for _ in 0..<16 where loop?.needsMoreSteps(steps: 2, frames: minimumFrames) == true {
            lastToken += 1
            guard let step = loop?.appendNextStep(token: lastToken, timing: timing) else { break }
            scheduleLoopStep(step, of: item)
        }
        if queuedLoop == nil, tail == nil, let end = loop?.timelineEnd {
            if let next = followingLoops.first {
                queuedLoop = LoopSchedule(plan: next, cursor: .init(repeatNumber: 1, phase: .audio(from: next.start)), timelineStart: end)
            } else if let last = loop?.plan, last.end < item.length {
                tail = schedule(item, from: last.end, timelineStart: end)
            }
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
        if token == tail?.token {
            // The rest of the item ended before its loop's last completion arrived.
            advanceLoops()
            return segmentDidFinish(token: token)
        }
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

    /// The playing region has rendered everything: playback is in the next region, or in the rest of the item, or (a
    /// region that ends with the item) at its end.
    func advanceLoops() {
        if let next = queuedLoop {
            queuedLoop = nil
            loop = next
            loopIndex += 1
            if !followingLoops.isEmpty { followingLoops.removeFirst() }
            delegate?.audioOutputDidStartLoop(at: loopIndex)
            topUpLoop()
        } else if let rest = tail {
            clearLoops()
            segment = rest
            delegate?.audioOutputDidFinishLoops()
            schedulePreload()
        } else if loop?.hasRenderedEverything == true {
            scheduleLoopFinish()
        }
    }

    /// Before playback restarts from a position (seek, pause, speed or device change, new loops): a region or the rest
    /// of the item that playback has already reached becomes the playing one.
    func settleLoops(at time: AVAudioFramePosition) {
        while loop != nil {
            if let next = queuedLoop, let first = next.steps.first, time >= first.timelineStart {
                advanceLoops()
            } else if let rest = tail, time >= rest.timelineStart {
                advanceLoops()
            } else {
                return
            }
        }
    }

    /// The last region ended with the item: report it once it has been heard (after the output latency, the
    /// time-pitch buffer if in use, and a margin for the I/O buffer), so stopping doesn't clip the end.
    func scheduleLoopFinish() {
        guard loopFinishTask == nil else { return }
        guard !graph.isOffline else { return finishLoopsWithItem() }
        let latency = graph.outputLatency + (graph.usesTimePitch ? 0.15 : 0.05)
        loopFinishTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(latency)) } catch { return }
            self?.finishLoopsWithItem()
        }
    }

    /// The last region ended with the item: the loops are done and so is the item (Play starts it again, from its
    /// start, without loops).
    func finishLoopsWithItem() {
        loopFinishTask = nil
        guard loop != nil, pendingLoad == nil else { return } // with an item to come, the old one's end doesn't count
        haltPlayer()
        clearLoops()
        segment = nil
        hasFinished = true
        stopRendering()
        pausedSampleTime = 0
        delegate?.audioOutputDidFinishLoops()
        delegate?.audioOutputDidFinishItem(startedNext: false)
    }

    var loopTiming: LoopSchedule.Timing {
        let sampleRate = graph.sampleRate
        return .init(pauseFramesPerSecond: sampleRate * Double(rate),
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
