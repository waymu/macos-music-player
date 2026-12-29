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
        let remaining = Double(segment.item.length - currentFrame) / segment.item.sampleRate / Double(appliedRate)
        let delay = remaining - preloadLeadTime
        guard delay > 0 else { return preloadNext() }
        preloadTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.preloadNext()
        }
    }

    func preloadNext() {
        preloadTask = nil
        guard loop == nil, segment != nil, upcoming == nil, let url = nextURL else { return }
        guard !graph.isOffline else { return scheduleUpcoming(url) }
        // Opening a file can block on slow or network volumes: try it off the main actor first, then
        // open it here, by which time the file system has it cached.
        preloadTask = Task { [weak self] in
            let readable = await Task.detached(priority: .utility) { (try? AudioEngineError.openFile(url)) != nil }.value
            guard readable, !Task.isCancelled else { return }
            self?.scheduleUpcoming(url)
        }
    }

    /// Opens `url` and schedules it right behind the current segment if it still applies.
    private func scheduleUpcoming(_ url: URL) {
        preloadTask = nil
        guard loop == nil, let segment, upcoming == nil, nextURL == url else { return }
        // On failure the controller surfaces the error when it loads the item after this one ends.
        guard let file = try? AudioEngineError.openFile(url) else { return }
        guard file.processingFormat.sampleRate == graph.sampleRate else {
            Log.playback.debug("Next item has a different sample rate; no gapless transition")
            return
        }
        upcoming = schedule(Item(url: url, file: file), from: 0, timelineStart: segment.timelineEnd)
    }

    func segmentDidFinish(token: Int) {
        guard graphWork == nil else { return } // what was scheduled before the graph work: all of it is scheduled again
        guard pendingItem == nil else { return } // the old item's: it's being replaced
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

/// A file opened off the main actor (or why it couldn't be), handed to it once (nothing else holds it).
struct OpenedFile: @unchecked Sendable {
    let url: URL
    let result: Result<AVAudioFile, AudioEngineError>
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
