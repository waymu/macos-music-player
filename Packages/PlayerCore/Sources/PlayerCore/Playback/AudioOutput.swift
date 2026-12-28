import Foundation

/// Abstraction over the audio backend so playback logic can be unit-tested with a fake.
///
/// All calls happen on the main actor. Implementations report asynchronous events
/// (track finished, failures, device changes) through ``AudioOutputDelegate``.
@MainActor
public protocol AudioOutput: AnyObject {
    var delegate: (any AudioOutputDelegate)? { get set }

    /// `true` while audio is actually being rendered.
    var isPlaying: Bool { get }
    /// Playback position of the current item, in seconds.
    var currentTime: TimeInterval { get }
    /// Duration of the current item, in seconds (0 when nothing is loaded).
    var duration: TimeInterval { get }

    /// Loads `url` and positions it at `time`, paused. Replaces anything loaded before.
    func load(_ url: URL, at time: TimeInterval) throws
    /// The item that should follow the current one. Used for gapless transitions.
    func setNext(_ url: URL?)
    /// Files likely to be loaded soon (the next and the previous one): opened off the main actor now, so that
    /// ``load(_:at:)`` doesn't open them on it. Replaces the earlier ones.
    func openAhead(_ urls: [URL])
    func play() throws
    func pause()
    /// Stops playback and unloads the current item.
    func stop()
    func seek(to time: TimeInterval)

    /// Linear volume, 0...1.
    var volume: Float { get set }
    /// Playback speed, 0.25...2.0 (pitch is preserved).
    var rate: Float { get set }

    // MARK: A-B repeat

    /// Plays the current item's loops (A-B repeat): `sequence.regions` from `sequence.index` on, each its number of
    /// times with its pauses (its `pauseAfter` before the next one), then the rest of the item.
    ///
    /// - The whole sequence is scheduled sample-accurately on the running player, a little ahead of playback: no stop
    ///   and no restart from one repeat, pause or loop to the next, or into the rest of the item. Pauses are rendered as
    ///   silence and last their duration in wall-clock seconds at any playback ``rate``.
    /// - Position handling for the region at `index`:
    ///   - inside `start..<end`: playback continues from there (editing the playing loop doesn't jump); setting the
    ///     same `start`/`end` again keeps the current repeat number, a different range restarts at repeat 1;
    ///   - before `start`: playback continues from the current position and enters the region at `start` seamlessly
    ///     ("lead-in"; it doesn't count as a repeat);
    ///   - at or after `end`: playback moves to `start`.
    /// - ``seek(to:)`` follows the same rules for the region playing then.
    /// - ``AudioOutputDelegate/audioOutputDidStartLoop(at:)`` reports each next region as playback reaches it, and
    ///   ``AudioOutputDelegate/audioOutputDidFinishLoops()`` the end of the last one's plays and pause. An item that
    ///   ends with its last region then ends as usual (``AudioOutputDelegate/audioOutputDidFinishItem(startedNext:)``).
    /// - While loops are set, gapless "next" scheduling waits for the rest of the item after the last region.
    /// - `nil` returns to normal playback from the current position. ``load(_:at:)`` and ``stop()`` clear it.
    /// - With `time`, playback also jumps there, in the same reschedule (a ``seek(to:)`` after it would be another): to
    ///   play 1 of the sequence's region (a lead-in when `time` is before it, its start when at or after its end), or
    ///   without loops to that point of the item.
    func setLoops(_ sequence: LoopSequence?, from time: TimeInterval?)
    /// Progress through the region playing now, or `nil` when no loops are set (or past the last one). Not observable;
    /// poll it.
    var loopStatus: LoopStatus? { get }
}

public extension AudioOutput {
    func openAhead(_ urls: [URL]) {}

    /// Sets the loops without moving playback (``setLoops(_:from:)``).
    func setLoops(_ sequence: LoopSequence?) {
        setLoops(sequence, from: nil)
    }
}

/// The loops of the current item as the output plays them (``AudioOutput/setLoops(_:from:)``): the regions in item
/// order and the one to play now.
public struct LoopSequence: Equatable, Sendable {
    public var regions: [LoopRegion]
    /// The region to play now.
    public var index: Int

    public init(regions: [LoopRegion], index: Int) {
        self.regions = regions
        self.index = index
    }
}

/// A section of the current item that is played repeatedly (A-B repeat).
public struct LoopRegion: Equatable, Sendable {
    /// Start ("A") in seconds.
    public var start: TimeInterval
    /// End ("B") in seconds; greater than `start`.
    public var end: TimeInterval
    /// How many times the section plays in total; `nil` loops until changed.
    public var repeatCount: Int?
    /// Silence between consecutive repeats, in seconds.
    public var pauseBetweenRepeats: TimeInterval
    /// Silence after the last repeat, before the region is reported finished, in seconds.
    public var pauseAfter: TimeInterval

    public init(start: TimeInterval, end: TimeInterval, repeatCount: Int?, pauseBetweenRepeats: TimeInterval = 0, pauseAfter: TimeInterval = 0) {
        self.start = start
        self.end = end
        self.repeatCount = repeatCount
        self.pauseBetweenRepeats = pauseBetweenRepeats
        self.pauseAfter = pauseAfter
    }
}

/// Progress through the active loop region.
public struct LoopStatus: Equatable, Sendable {
    /// 1-based number of the repeat that is playing (or that just finished, during a pause).
    /// 1 during a lead-in.
    public var repeatNumber: Int
    /// Seconds of silence left when currently in a pause between repeats or after the last one.
    public var pauseRemaining: TimeInterval?
    /// `true` while playing towards the region from before its start.
    public var isLeadIn: Bool

    public init(repeatNumber: Int, pauseRemaining: TimeInterval?, isLeadIn: Bool = false) {
        self.repeatNumber = repeatNumber
        self.pauseRemaining = pauseRemaining
        self.isLeadIn = isLeadIn
    }
}

@MainActor
public protocol AudioOutputDelegate: AnyObject {
    /// The current item played to its end.
    /// - Parameter startedNext: `true` when the item passed to ``AudioOutput/setNext(_:)``
    ///   already started gaplessly and is now the current item.
    func audioOutputDidFinishItem(startedNext: Bool)
    /// Playback stopped and the output couldn't start again after its retries (the device went away or isn't ready).
    func audioOutputDidFail(_ error: any Error)
    /// The output device configuration changed (e.g. headphones unplugged).
    func audioOutputDeviceDidChange()
    /// Playback went on from one loop to the next: the region at `index` of the sequence plays now.
    func audioOutputDidStartLoop(at index: Int)
    /// The last loop's plays and pause are over: the rest of the item plays on.
    func audioOutputDidFinishLoops()
}
