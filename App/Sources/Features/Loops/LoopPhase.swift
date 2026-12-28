import Foundation
import PlayerCore

/// What the Loops system is doing right now, for the practice bar's status line (docs/design/v2-simple.md §2.3).
///
/// Built from the player's observable `loopState` plus the polled `loopStatus`; pure and deterministic. Loops are
/// named by their position among all the file's loops ("Loop 2"), as on the waveform and in the list.
enum LoopPhase: Equatable {
    /// A start is marked; playback runs straight through.
    case marking
    /// Free play after the last loop.
    case pastLastLoop
    /// Free play towards a loop (before its start).
    case leadIn(LoopSection.ID)
    /// A loop's `play`-th play of `total` (`nil` = forever).
    case playing(LoopSection.ID, play: Int, total: Int?)
    /// Silence after a loop's `play`-th play, before its next one.
    case pauseBetweenPlays(LoopSection.ID, play: Int, total: Int?, seconds: Int)
    /// Silence after a loop's last play, before the loop `next` starts.
    case pauseBeforeNext(next: LoopSection.ID, seconds: Int)

    /// - Parameters:
    ///   - state: `PlayerController.loopState`.
    ///   - status: `PlayerController.loopStatus` (polled).
    ///   - loops: the current file's loops (all of them; playback skips the ones that are off).
    /// - Returns: `nil` when Loops are not doing anything.
    init?(state: LoopPlaybackState, status: LoopStatus?, loops: TrackLoops?) {
        switch state {
        case .inactive:
            return nil
        case .marking:
            self = .marking
        case .pastLastLoop:
            self = .pastLastLoop
        case .playing(let id):
            guard let playing = loops?.playback, let index = playing.index(of: id) else { return nil }
            let total = playing.sections[index].repeatCount
            guard let status else {
                self = .playing(id, play: 1, total: total)
                return
            }
            let play = max(1, status.repeatNumber)
            if status.isLeadIn {
                self = .leadIn(id)
            } else if let seconds = LoopText.countdownSeconds(status.pauseRemaining) {
                let playedAll = total.map { play >= $0 } ?? false
                if !playedAll {
                    self = .pauseBetweenPlays(id, play: play, total: total, seconds: seconds)
                } else if index + 1 < playing.sections.count {
                    self = .pauseBeforeNext(next: playing.sections[index + 1].id, seconds: seconds)
                } else {
                    self = .playing(id, play: play, total: total)
                }
            } else {
                self = .playing(id, play: play, total: total)
            }
        }
    }

    // MARK: Texts

    /// The status line, in the spec's exact words (§2.3): "Loop 2 · 1 of 3", "Loop 3 next in 2 s", "Loops done", …
    /// `nil` phase: "Loops are off" when the file has loops and the switch is off, else nothing.
    static func status(_ phase: LoopPhase?, loops: TrackLoops?) -> String {
        guard let phase else {
            return loops.map { !$0.sections.isEmpty && !$0.isActive } == true ? String(localized: "Loops are off") : ""
        }
        switch phase {
        case .marking:
            return String(localized: "Loop start set · press ⌥⌘] at the end")
        case .pastLastLoop:
            return String(localized: "Loops done")
        case .leadIn(let id):
            return String(localized: "\(name(id, loops)) next")
        case .playing(let id, let play, let total):
            return plays(name(id, loops), play, total)
        case .pauseBetweenPlays(let id, let play, let total, let seconds):
            return String(localized: "\(plays(name(id, loops), play, total)) · next in \(seconds) s", comment: "Status: pause between plays")
        case .pauseBeforeNext(let next, let seconds):
            return String(localized: "\(name(next, loops)) next in \(seconds) s", comment: "Status: pause between loops")
        }
    }

    /// The loop VoiceOver names when playback moves to another loop.
    var loopID: LoopSection.ID? {
        switch self {
        case .leadIn(let id), .playing(let id, _, _), .pauseBetweenPlays(let id, _, _, _): id
        case .pauseBeforeNext(let next, _): next
        case .marking, .pastLastLoop: nil
        }
    }

    /// "Loop 2 · 1 of 3" or "Loop 2 · play 4 · forever".
    private static func plays(_ name: String, _ play: Int, _ total: Int?) -> String {
        guard let total else { return String(localized: "\(name) · play \(play) · forever", comment: "Status: forever loop") }
        return String(localized: "\(name) · \(play) of \(total)", comment: "Status: play N of M")
    }

    /// "Loop 2": the loop's position among all the file's loops.
    static func name(_ id: LoopSection.ID, _ loops: TrackLoops?) -> String {
        String(localized: "Loop \((loops?.index(of: id) ?? 0) + 1)")
    }
}
