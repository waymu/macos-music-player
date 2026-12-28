import Foundation
import PlayerCore

/// The text of a loop's label chip on the waveform (docs/design/loop-waveform-editor.md §3.5): the longest form that fits
/// the loop's width, from "Chorus · 2 of 3" down to "2", else none.
enum WaveformLoopLabel {
    /// The forms for the loop at `index` (time order), longest first: its number and repeat count ("2 ×3", "2 ∞"),
    /// then the number alone; the loop playing now has a ▶ before its number, as in the list (docs/design/v2-simple.md
    /// §1.4; the status line has the live texts).
    static func candidates(for section: LoopSection, at index: Int, isPlaying: Bool = false) -> [String] {
        let number = isPlaying ? "▶ \(index + 1)" : "\(index + 1)"
        switch section.repeatCount {
        case nil: return ["\(number) ∞", number]
        case 1?: return [number]
        case let count?: return ["\(number) ×\(count)", number]
        }
    }

    /// The first of `candidates` whose width (by `measure`) fits in `width`, or `nil` when none does.
    static func fitting(_ candidates: [String], width: Double, measure: (String) -> Double) -> String? {
        candidates.first { measure($0) <= width }
    }
}
