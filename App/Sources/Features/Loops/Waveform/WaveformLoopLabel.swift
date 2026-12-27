import Foundation
import PlayerCore

/// The text of a loop's label chip on the waveform (docs/design/loop-waveform-editor.md §3.5): the longest form that fits
/// the loop's width, from "Chorus · 2 of 3" down to "2", else none.
enum WaveformLoopLabel {
    /// The forms for the loop at `index` (time order), longest first.
    /// - Parameter phase: what Loops are doing now; live texts appear on the loop that ``LoopPhase/liveRowIndex`` names.
    static func candidates(for section: LoopSection, at index: Int, phase: LoopPhase?) -> [String] {
        let position = index + 1
        let name = LoopText.name(of: section, position: position)
        let number = "\(position)"
        var forms: [String]
        switch phase {
        case .playing(index, let play, let total)?:
            let count = total.map { String(localized: "\(play) of \($0)", comment: "Waveform loop label: play N of M") }
                ?? String(localized: "\(play) of ∞", comment: "Waveform loop label: forever loop, play N")
            forms = ["\(name) · \(count)", "\(number) · \(count)", count]
        case .pauseBetweenPlays(index, let seconds)?:
            let wait = LoopPhase.seconds(seconds)
            forms = [
                String(localized: "\(name) · again in \(wait)", comment: "Waveform loop label: pause between plays"),
                String(localized: "\(number) · in \(wait)", comment: "Waveform loop label, short: pause between plays"),
                wait,
            ]
        case .pauseBeforeNext(_, index, let seconds)?:
            let wait = LoopPhase.seconds(seconds)
            forms = [
                String(localized: "\(name) · starts in \(wait)", comment: "Waveform loop label: the next loop starts after the pause"),
                String(localized: "\(number) · in \(wait)", comment: "Waveform loop label, short: the next loop starts after the pause"),
                wait,
            ]
        default:
            switch section.repeatCount {
            case nil: forms = ["\(name) ×∞", "\(number) ×∞", number]
            case 1?: forms = [name, number]
            case let count?: forms = ["\(name) ×\(count)", "\(number) ×\(count)", number]
            }
        }
        var seen = Set<String>()
        return forms.filter { seen.insert($0).inserted }
    }

    /// The first of `candidates` whose width (by `measure`) fits in `width`, or `nil` when none does.
    static func fitting(_ candidates: [String], width: Double, measure: (String) -> Double) -> String? {
        candidates.first { measure($0) <= width }
    }
}
