import AVFoundation

/// A-B repeat: region repeats and pauses are planned by ``LoopSchedule`` and scheduled on the player
/// a few steps ahead of playback, from `.dataRendered` callbacks.
extension AudioEngine {
    public func setLoopRegion(_ region: LoopRegion?) {
        guard let item else { return }
        guard let region else {
            guard let loop else { return }
            let frame = loop.frame(at: timelinePosition)
            self.loop = nil
            startSegment(from: frame)
            return
        }
        guard let plan = LoopSchedule.Plan(region, sampleRate: item.sampleRate, length: item.length) else {
            Log.playback.error("Ignoring invalid loop region \(region.start)–\(region.end)")
            return
        }
        if let loop, loop.plan.start == plan.start, loop.plan.end == plan.end {
            updateLoop(to: plan)
        } else {
            startLoop(plan, at: LoopSchedule.entry(at: currentFrame, in: plan, repeatNumber: 1))
        }
    }

    /// Applies new counts/pauses to the active region without interrupting what's playing when possible:
    /// seamlessly if the scheduled steps stay valid, at the start of the next pause if only that pause
    /// changes, otherwise right away from the current position.
    func updateLoop(to plan: LoopSchedule.Plan) {
        guard let loop else { return }
        let time = timelinePosition
        guard !loop.isFinished, let index = loop.stepIndex(at: time) else {
            self.loop?.adopt(plan, timing: loopTiming)
            return
        }
        switch loop.firstMismatch(from: index, under: plan, timing: loopTiming) {
        case nil:
            deferredLoopPlan = nil
            self.loop?.adopt(plan, timing: loopTiming)
            topUpLoop()
        case let mismatch? where mismatch > index && loop.steps[mismatch].cursor.isPause:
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
        loop = LoopSchedule(plan: plan, cursor: cursor)
        topUpLoop()
        restartTimeline()
    }

    /// Schedules loop steps until a little audio is queued ahead of what the player has rendered.
    func topUpLoop() {
        guard let item, loop != nil else { return }
        let timing = loopTiming
        let minimumFrames = AVAudioFramePosition(0.5 * item.sampleRate)
        for _ in 0..<16 where loop?.needsMoreSteps(steps: 2, frames: minimumFrames) == true {
            lastToken += 1
            guard let step = loop?.appendNextStep(token: lastToken, timing: timing) else { break }
            scheduleLoopStep(step, of: item)
        }
        if loop?.hasRenderedEverything == true { scheduleLoopFinish() }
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
        guard loop?.markRendered(token: token) == true else { return }
        if let deferred = deferredLoopPlan, deferred.token == token {
            deferredLoopPlan = nil
            replanLoop(deferred.plan, at: timelinePosition)
            return
        }
        loop?.prune(before: timelinePosition)
        topUpLoop()
    }

    /// The final step was rendered; report the region finished once it has been heard: after the
    /// output latency, the time-pitch buffer if in use, and a margin for the I/O buffer, so pausing
    /// the engine doesn't clip the end.
    func scheduleLoopFinish() {
        guard loopFinishTask == nil else { return }
        guard !graph.isOffline else { return finishLoopRegion() }
        let latency = graph.outputLatency + (graph.usesTimePitch ? 0.15 : 0.05)
        loopFinishTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(latency)) } catch { return }
            self?.finishLoopRegion()
        }
    }

    func finishLoopRegion() {
        loopFinishTask = nil
        guard loop?.isFinished == false else { return }
        haltPlayer()
        loop?.markFinished()
        stopRendering()
        pausedSampleTime = 0
        delegate?.audioOutputDidFinishLoopRegion()
    }

    var loopTiming: LoopSchedule.Timing {
        let sampleRate = graph.sampleRate
        return .init(pauseFramesPerSecond: sampleRate * Double(rate), pauseChunk: AVAudioFramePosition(sampleRate))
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
