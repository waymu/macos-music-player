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
    func play() throws
    func pause()
    /// Stops playback and unloads the current item.
    func stop()
    func seek(to time: TimeInterval)

    /// Linear volume, 0...1.
    var volume: Float { get set }
    /// Playback speed, 0.25...2.0 (pitch is preserved).
    var rate: Float { get set }
    /// Left/right balance, -1 (left) ... 1 (right).
    var balance: Float { get set }
    func apply(_ equalizer: EqualizerSettings)

    // MARK: A-B repeat

    /// Restricts playback of the current item to `region`, repeating it as configured (A-B repeat).
    ///
    /// - Repeats and pauses are scheduled sample-accurately (pauses are rendered as silence), so a
    ///   pause of 0 loops seamlessly and pausing/resuming playback mid-gap works naturally. Pauses last
    ///   their duration in wall-clock seconds at any playback ``rate``.
    /// - Position handling when the region is set:
    ///   - inside `start..<end`: playback continues from there (editing the active loop doesn't jump);
    ///     re-setting a region with the same `start`/`end` keeps the current repeat number, a different
    ///     range restarts at repeat 1;
    ///   - before `start`: playback continues from the current position and enters the region at
    ///     `start` seamlessly ("lead-in"; it doesn't count as a repeat);
    ///   - at or after `end`: playback moves to `start`.
    /// - ``seek(to:)`` follows the same rules: inside keeps the current repeat, before `start` is a
    ///   lead-in, at/after `end` moves to `start`.
    /// - After the last repeat and `region.pauseAfter`, ``AudioOutputDelegate/audioOutputDidFinishLoopRegion()``
    ///   is called and the output stays paused at `region.end` until told what to do next.
    /// - While a region is set, gapless "next" scheduling is suspended.
    /// - `nil` returns to normal playback from the current position. ``load(_:at:)`` and ``stop()`` clear it.
    func setLoopRegion(_ region: LoopRegion?)
    /// Progress through the active loop region, or `nil` when none is set. Not observable; poll it.
    var loopStatus: LoopStatus? { get }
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
    /// Playback failed while rendering (e.g. file became unreadable).
    func audioOutputDidFail(_ error: any Error)
    /// The output device configuration changed (e.g. headphones unplugged).
    func audioOutputDeviceDidChange()
    /// The active loop region played all its repeats (and its trailing pause).
    func audioOutputDidFinishLoopRegion()
}
