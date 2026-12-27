import Foundation
import Observation

/// Pauses playback after a chosen amount of *listening* time.
///
/// As in the Android app, the countdown only runs while music is playing; pausing freezes it. When it
/// reaches zero playback is paused and the timer turns off — or, with ``finishesCurrentSong``, the current
/// song plays to its end first and playback stops on it, at its start (via
/// ``PlayerController/stopsAfterCurrentSong``). The timer is not persisted across launches, but the last chosen
/// duration and the finish option are. See docs/design/sleep-timer.md.
@MainActor
@Observable
public final class SleepTimer {
    public static let defaultDuration: TimeInterval = 30 * 60

    /// Seconds left, or `nil` when the timer is off.
    public private(set) var remaining: TimeInterval?
    /// The duration used by ``start()``; remembered across launches.
    public var duration: TimeInterval {
        didSet { defaults.set(duration, forKey: Self.durationKey) }
    }
    /// When the time is up, let the current song finish instead of pausing mid-song; remembered.
    public var finishesCurrentSong: Bool {
        didSet { defaults.set(finishesCurrentSong, forKey: Self.finishesSongKey) }
    }

    /// Whether the countdown runs. Stored, not derived from ``remaining``: views that only need on/off (the Controls
    /// menu) then don't re-render every second. The menu was rebuilt each tick while open, so a click on Off landed on
    /// a replaced item and did nothing.
    public private(set) var isRunning = false

    @ObservationIgnored private let player: PlayerController
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let tick: Duration
    @ObservationIgnored private var task: Task<Void, Never>?
    private static let durationKey = "sleepTimer.duration"
    private static let finishesSongKey = "sleepTimer.finishesCurrentSong"

    public init(player: PlayerController, defaults: UserDefaults = .standard, tick: Duration = .seconds(1)) {
        self.player = player
        self.defaults = defaults
        self.tick = tick
        let saved = defaults.double(forKey: Self.durationKey)
        duration = saved > 0 ? saved : Self.defaultDuration
        finishesCurrentSong = defaults.bool(forKey: Self.finishesSongKey)
    }

    /// Starts (or restarts) the countdown with `duration`.
    public func start(duration: TimeInterval? = nil) {
        if let duration { self.duration = max(1, duration) }
        remaining = self.duration
        if !isRunning { isRunning = true }
        task?.cancel()
        task = Task { [weak self, tick] in
            while !Task.isCancelled {
                try? await Task.sleep(for: tick)
                guard let self, !Task.isCancelled else { return }
                self.advance(by: tick)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        remaining = nil
        if isRunning { isRunning = false }
    }

    /// Counts down by one tick if music is playing; fires when time is up.
    func advance(by elapsed: Duration) {
        guard let current = remaining, player.isPlaying else { return }
        let left = current - elapsed.timeInterval
        if left <= 0 {
            stop()
            fire()
        } else {
            remaining = left
        }
    }

    private func fire() {
        if finishesCurrentSong, player.hasCurrentItem, player.currentSongCanEnd {
            player.stopsAfterCurrentSong = true
        } else {
            player.pause()
        }
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
