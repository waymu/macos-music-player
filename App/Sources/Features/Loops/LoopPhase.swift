import Foundation
import PlayerCore

/// What the Loops system is doing right now, reduced to what the status texts need (spec §7).
///
/// Built from the player's observable `loopState` plus the polled `loopStatus`; pure and deterministic.
enum LoopPhase: Equatable {
    /// A start is marked; playback runs straight through.
    case marking(start: TimeInterval)
    /// Free play after the last loop (C1).
    case pastLastLoop
    /// Free play towards the loop at `index` (C1 lead-in).
    case leadIn(index: Int)
    /// The loop at `index` is playing its `play`-th play of `total` (`nil` = forever).
    case playing(index: Int, play: Int, total: Int?)
    /// Silence between two plays of the loop at `index`.
    case pauseBetweenPlays(index: Int, seconds: Int)
    /// Silence after the loop at `index`, before the loop at `next` starts.
    case pauseBeforeNext(index: Int, next: Int, seconds: Int)

    /// - Parameters:
    ///   - state: `PlayerController.loopState`.
    ///   - status: `PlayerController.loopStatus` (polled).
    ///   - loops: the current song's loops.
    ///   - repeatMode: with Repeat One the last loop's trailing pause leads to the first loop.
    /// - Returns: `nil` when Loops are not doing anything (show the normal subtitle).
    init?(state: LoopPlaybackState, status: LoopStatus?, loops: TrackLoops?, repeatMode: RepeatMode) {
        switch state {
        case .inactive:
            return nil
        case .marking(let start):
            self = .marking(start: start)
        case .pastLastLoop:
            self = .pastLastLoop
        case .playing(let id):
            guard let loops, let index = loops.index(of: id) else { return nil }
            let total = loops.sections[index].repeatCount
            guard let status else {
                self = .playing(index: index, play: 1, total: total)
                return
            }
            if status.isLeadIn {
                self = .leadIn(index: index)
            } else if let seconds = LoopText.countdownSeconds(status.pauseRemaining) {
                let playedAll = total.map { status.repeatNumber >= $0 } ?? false
                let next = index + 1 < loops.sections.count ? index + 1 : (repeatMode == .one ? 0 : nil)
                if !playedAll {
                    self = .pauseBetweenPlays(index: index, seconds: seconds)
                } else if let next {
                    self = .pauseBeforeNext(index: index, next: next, seconds: seconds)
                } else {
                    self = .playing(index: index, play: status.repeatNumber, total: total)
                }
            } else {
                self = .playing(index: index, play: max(1, status.repeatNumber), total: total)
            }
        }
    }

    /// The loop whose row shows live text (the playing one, or the next one during the pause before it).
    var liveRowIndex: Int? {
        switch self {
        case .playing(let index, _, _), .pauseBetweenPlays(let index, _): index
        case .pauseBeforeNext(_, let next, _): next
        case .marking, .pastLastLoop, .leadIn: nil
        }
    }

    // MARK: Texts

    /// Player-bar subtitle: "Chorus · 2 of 5", "Next: Bridge in 3 sec", "Past the last loop", …
    func subtitle(loops: TrackLoops?) -> String {
        switch self {
        case .marking(let start):
            return String(localized: "New loop from \(LoopText.preciseTime(start))…", comment: "Status while a loop start is marked")
        case .pastLastLoop:
            return String(localized: "Past the last loop", comment: "Status: free play after the last loop")
        case .leadIn(let index):
            let section = loops?.sections[safe: index]
            return String(localized: "Next: \(name(index, loops)) at \(LoopText.time(section?.start ?? 0))", comment: "Status: free play before a loop")
        case .playing(let index, let play, let total):
            if let total {
                return String(localized: "\(name(index, loops)) · \(play) of \(total)", comment: "Status: loop name · play N of M")
            }
            return String(localized: "\(name(index, loops)) · \(play) of ∞", comment: "Status: forever loop, play N")
        case .pauseBetweenPlays(let index, let seconds):
            return String(localized: "\(name(index, loops)) · again in \(Self.seconds(seconds))", comment: "Status: pause between plays")
        case .pauseBeforeNext(_, let next, let seconds):
            return String(localized: "Next: \(name(next, loops)) in \(Self.seconds(seconds))", comment: "Status: pause between loops")
        }
    }

    /// VoiceOver status: "Loop Chorus, play 2 of 5", "Loop Chorus, play 7, repeats forever", …
    func spokenSubtitle(loops: TrackLoops?) -> String {
        switch self {
        case .playing(let index, let play, let total):
            if let total {
                return String(localized: "Loop \(name(index, loops)), play \(play) of \(total)", comment: "VoiceOver status")
            }
            return String(localized: "Loop \(name(index, loops)), play \(play), repeats forever", comment: "VoiceOver status, forever loop")
        case .pauseBetweenPlays(let index, let seconds):
            return String(localized: "Loop \(name(index, loops)), again in \(Self.spokenSeconds(seconds))", comment: "VoiceOver status, pause between plays")
        case .pauseBeforeNext(_, let next, let seconds):
            return String(localized: "Next: \(name(next, loops)) in \(Self.spokenSeconds(seconds))", comment: "VoiceOver status, pause between loops")
        case .marking, .pastLastLoop, .leadIn:
            return subtitle(loops: loops)
        }
    }

    /// Line 2 of the row at `index` (time order), or `nil` to show the row's summary.
    func rowLine(forRowAt index: Int) -> String? {
        switch self {
        case .playing(index, let play, let total):
            if let total {
                return String(localized: "Playing \(play) of \(total)", comment: "Row status: play N of M")
            }
            return String(localized: "Playing \(play) of ∞", comment: "Row status: forever loop, play N")
        case .pauseBetweenPlays(index, let seconds):
            return String(localized: "Again in \(Self.seconds(seconds))", comment: "Row status: pause between plays")
        case .pauseBeforeNext(_, index, let seconds):
            return String(localized: "Starts in \(Self.seconds(seconds))", comment: "Row status: next loop after the pause")
        default:
            return nil
        }
    }

    // MARK: Helpers

    private func name(_ index: Int, _ loops: TrackLoops?) -> String {
        guard let section = loops?.sections[safe: index] else { return LoopText.defaultName(position: index + 1) }
        return LoopText.name(of: section, position: index + 1)
    }

    /// "2 sec".
    static func seconds(_ value: Int) -> String {
        Duration.seconds(value).formatted(.units(allowed: [.seconds], width: .abbreviated))
    }

    /// "2 seconds".
    static func spokenSeconds(_ value: Int) -> String {
        Duration.seconds(value).formatted(.units(allowed: [.seconds], width: .wide))
    }
}

/// The footer "what happens next" line (spec §5.5); first match wins.
enum LoopFooter {
    static func text(loops: TrackLoops, duration: TimeInterval, repeatMode: RepeatMode) -> String {
        let playable = loops.sections.filter { !LoopText.isPastEnd($0, duration: duration) }
        if !loops.isEnabled {
            return String(localized: "Loops are off. The whole song plays.", comment: "Loops footer")
        }
        if playable.isEmpty {
            return String(localized: "None of these loops fit this song.", comment: "Loops footer")
        }
        if let last = playable.last, last.repeatCount == nil {
            return String(localized: "The last loop repeats until you move on.", comment: "Loops footer")
        }
        switch repeatMode {
        case .one:
            return String(localized: "After the last loop, the loops start over.", comment: "Loops footer")
        case .stopAfterCurrent:
            return String(localized: "After the last loop, playback stops.", comment: "Loops footer")
        case .off, .all:
            return String(localized: "After the last loop, the next song plays.", comment: "Loops footer")
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
