import Observation

/// Where playback is, as observers see it (docs/design/v2-simple.md §8): only the views that show the place read it
/// (the slider and its times, the status line, the waveform's playhead, Now Playing), so a seek or a loop jump
/// invalidates nothing else. The position itself is polled, never observed.
@MainActor
@Observable
public final class PlaybackClock {
    /// Incremented on every explicit seek and every load (a new place in a file), so observers resync the elapsed
    /// time, also while paused.
    public internal(set) var seekRevision = 0

    nonisolated init() {}
}
