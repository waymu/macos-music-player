import AVFoundation

/// Normal playback: the current item as one segment, and gapless scheduling of its successor.
extension AudioEngine {
    /// Restarts normal playback of the current item at `frame`; re-arms the successor if playing.
    func startSegment(from frame: AVAudioFramePosition) {
        guard let item else { return }
        haltPlayer()
        segment = schedule(item, from: min(frame, item.length - 1), timelineStart: 0)
        hasFinished = false
        restartTimeline()
        schedulePreload()
    }

    func schedule(_ item: Item, from startFrame: AVAudioFramePosition, timelineStart: AVAudioFramePosition) -> Segment {
        lastToken += 1
        let frameCount = AVAudioFrameCount(clamping: item.length - startFrame)
        graph.player.scheduleSegment(item.file, startingFrame: startFrame, frameCount: frameCount, at: nil,
                                     completionCallbackType: graph.completionCallbackType,
                                     completionHandler: completionHandler(token: lastToken))
        return Segment(item: item, token: lastToken, startFrame: startFrame,
                       frameCount: AVAudioFramePosition(frameCount), timelineStart: timelineStart)
    }

    /// Arms the timer that schedules the successor shortly before the current item ends.
    func schedulePreload() {
        cancelPreload()
        guard isPlaying, loop == nil, let segment, upcoming == nil, nextURL != nil else { return }
        let remaining = Double(segment.item.length - currentFrame) / segment.item.sampleRate / Double(rate)
        let delay = remaining - preloadLeadTime
        guard delay > 0 else { return preloadNext() }
        preloadTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.preloadNext()
        }
    }

    func preloadNext() {
        preloadTask = nil
        guard loop == nil, let segment, upcoming == nil, let url = nextURL else { return }
        // On failure the controller surfaces the error when it loads the item after this one ends.
        guard let file = try? AudioEngineError.openFile(url) else { return }
        guard file.processingFormat.sampleRate == graph.sampleRate else {
            Log.playback.debug("Next item has a different sample rate; no gapless transition")
            return
        }
        upcoming = schedule(Item(url: url, file: file), from: 0, timelineStart: segment.timelineEnd)
    }

    func segmentDidFinish(token: Int) {
        if loop != nil { return loopStepDidRender(token: token) }
        if token == segment?.token {
            if let upcoming { advance(to: upcoming) } else { finishItem() }
        } else if let upcoming, token == upcoming.token {
            // Completions arrived out of order: both the current item and its successor ended.
            advance(to: upcoming)
            if segment?.token == token { finishItem() }
        }
        // Any other token belongs to a segment that was stopped or replaced.
    }

    func advance(to next: Segment) {
        item = next.item
        segment = next
        upcoming = nil
        nextURL = nil
        delegate?.audioOutputDidFinishItem(startedNext: true)
    }

    func finishItem() {
        haltPlayer()
        segment = nil
        hasFinished = true
        stopRendering()
        delegate?.audioOutputDidFinishItem(startedNext: false)
    }
}

extension AudioEngine {
    /// A file opened for playback.
    struct Item {
        let url: URL
        let file: AVAudioFile
        var length: AVAudioFramePosition { file.length }
        var sampleRate: Double { file.processingFormat.sampleRate }
        var duration: TimeInterval { Double(length) / sampleRate }
    }

    /// An item (or its tail) scheduled on the player node during normal playback.
    struct Segment {
        let item: Item
        /// Identifies this segment's completion callback.
        let token: Int
        /// First frame of the file that's played.
        let startFrame: AVAudioFramePosition
        let frameCount: AVAudioFramePosition
        /// Player sample time at which the segment starts.
        let timelineStart: AVAudioFramePosition
        var timelineEnd: AVAudioFramePosition { timelineStart + frameCount }
    }
}
