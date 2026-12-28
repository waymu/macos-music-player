import Foundation
@testable import PlayerCore

enum FakeAudioError: Error { case unplayable, notLoaded }

/// Scriptable in-memory `AudioOutput` for controller tests.
@MainActor
final class FakeAudioOutput: AudioOutput {
    weak var delegate: (any AudioOutputDelegate)?

    private(set) var isPlaying = false
    var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var loadedURL: URL?
    private(set) var nextURL: URL?
    /// The loops given with ``setLoops(_:from:)``; ``loopRegion`` is the one playing.
    private(set) var loops: LoopSequence?
    var loopRegion: LoopRegion? { loops.map { $0.regions[$0.index] } }
    var loopStatus: LoopStatus?
    var volume: Float = 1
    var rate: Float = 1

    /// URLs whose `load` throws.
    var failingURLs: Set<URL> = []
    /// What their `load` throws.
    var loadFailure: (URL) -> any Error = { _ in FakeAudioError.unplayable }
    /// Per-URL durations (default 180 s).
    var durations: [URL: TimeInterval] = [:]
    private(set) var loadCount = 0

    func load(_ url: URL, at time: TimeInterval) throws {
        loadCount += 1
        if failingURLs.contains(url) { throw loadFailure(url) }
        loadedURL = url
        duration = durations[url] ?? 180
        currentTime = time
        nextURL = nil
        loops = nil
        isPlaying = false
    }

    func setNext(_ url: URL?) { nextURL = url }

    func play() throws {
        guard loadedURL != nil else { throw FakeAudioError.notLoaded }
        isPlaying = true
    }

    func pause() { isPlaying = false }

    func stop() {
        loadedURL = nil
        nextURL = nil
        loops = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    /// The calls that make the engine reschedule its player (stop it and start it again: the cost behind the stall
    /// budget): seeks, jumps, going back to normal playback, and another range for the loop playing.
    var reschedules = 0

    /// Follows the loop-region seek rules: inside or before (lead-in) keeps the target, at/after the
    /// end moves to the start.
    func seek(to time: TimeInterval) {
        reschedules += 1
        guard let region = loopRegion else {
            currentTime = time
            return
        }
        currentTime = time >= region.end ? region.start : time
        loopStatus?.isLeadIn = currentTime < region.start
    }

    private(set) var loopRegionChanges = 0

    /// With `time`, a jump: playback goes there and the loop starts at play 1.
    func setLoops(_ sequence: LoopSequence?, from time: TimeInterval?) {
        loopRegionChanges += 1
        let region = sequence.map { $0.regions[$0.index] }
        let sameRange = time == nil && region != nil && loopRegion.map { ($0.start, $0.end) == (region!.start, region!.end) } == true
        if time != nil || (region == nil ? loops != nil : !sameRange) { reschedules += 1 }
        loops = sequence
        if let time { currentTime = time }
        guard let region else { loopStatus = nil; return }
        if currentTime >= region.end { currentTime = region.start }
        let leadIn = currentTime < region.start
        loopStatus = LoopStatus(repeatNumber: sameRange ? (loopStatus?.repeatNumber ?? 1) : 1, pauseRemaining: nil, isLeadIn: leadIn)
    }

    // MARK: Test drivers

    /// Simulates the current item playing to its end. Like the engine, it doesn't start a successor it can't open
    /// (`failingURLs`): the song just ends, and the controller loads (and skips) the broken one.
    func finishItem() {
        if let next = nextURL, !failingURLs.contains(next) {
            loadedURL = next
            nextURL = nil
            currentTime = 0
            delegate?.audioOutputDidFinishItem(startedNext: true)
        } else {
            isPlaying = false
            delegate?.audioOutputDidFinishItem(startedNext: false)
        }
    }

    /// Simulates the playing region finishing all its plays and its pause: like the engine, playback goes on by
    /// itself to the next region, or after the last one to the rest of the item.
    func finishLoopRegion() {
        guard var sequence = loops else { return }
        if sequence.index + 1 < sequence.regions.count {
            sequence.index += 1
            loops = sequence
            currentTime = sequence.regions[sequence.index].start
            loopStatus = LoopStatus(repeatNumber: 1, pauseRemaining: nil)
            delegate?.audioOutputDidStartLoop(at: sequence.index)
        } else {
            currentTime = sequence.regions[sequence.index].end
            loops = nil
            loopStatus = nil
            delegate?.audioOutputDidFinishLoops()
        }
    }

    func changeDevice() { delegate?.audioOutputDeviceDidChange() }
}

/// A deterministic random number generator (SplitMix64) for fuzz tests.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
