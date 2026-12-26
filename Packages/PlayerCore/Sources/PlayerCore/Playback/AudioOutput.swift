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
    /// Playback speed, 0.5...2.0 (pitch is preserved).
    var rate: Float { get set }
    /// Left/right balance, -1 (left) ... 1 (right).
    var balance: Float { get set }
    func apply(_ equalizer: EqualizerSettings)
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
}
