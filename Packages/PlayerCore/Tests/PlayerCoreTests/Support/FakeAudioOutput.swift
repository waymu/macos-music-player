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
    private(set) var loopRegion: LoopRegion?
    var loopStatus: LoopStatus?
    private(set) var appliedEqualizer: EqualizerSettings?
    var volume: Float = 1
    var rate: Float = 1
    var balance: Float = 0

    /// URLs whose `load` throws.
    var failingURLs: Set<URL> = []
    /// Per-URL durations (default 180 s).
    var durations: [URL: TimeInterval] = [:]
    private(set) var loadCount = 0

    func load(_ url: URL, at time: TimeInterval) throws {
        loadCount += 1
        if failingURLs.contains(url) { throw FakeAudioError.unplayable }
        loadedURL = url
        duration = durations[url] ?? 180
        currentTime = time
        nextURL = nil
        loopRegion = nil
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
        loopRegion = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    func seek(to time: TimeInterval) {
        if let region = loopRegion {
            currentTime = min(max(time, region.start), region.end)
        } else {
            currentTime = time
        }
    }

    func apply(_ equalizer: EqualizerSettings) { appliedEqualizer = equalizer }

    func setLoopRegion(_ region: LoopRegion?) {
        loopRegion = region
        if let region, !(region.start..<region.end).contains(currentTime) {
            currentTime = region.start
        }
    }

    // MARK: Test drivers

    /// Simulates the current item playing to its end.
    func finishItem() {
        if let next = nextURL {
            loadedURL = next
            nextURL = nil
            currentTime = 0
            delegate?.audioOutputDidFinishItem(startedNext: true)
        } else {
            isPlaying = false
            delegate?.audioOutputDidFinishItem(startedNext: false)
        }
    }

    /// Simulates the active loop region finishing all its repeats.
    func finishLoopRegion() {
        isPlaying = false
        currentTime = loopRegion?.end ?? currentTime
        delegate?.audioOutputDidFinishLoopRegion()
    }

    func changeDevice() { delegate?.audioOutputDeviceDidChange() }
}
