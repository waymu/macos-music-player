import Foundation
import PlayerCore
import Testing
@testable import ABLoopPlayer

/// The practice bar's status line, in the spec's exact words (docs/design/v2-simple.md §2.3; tests map row 12).
@Suite("Loop status text")
struct LoopStatusTextTests {
    private let x = LoopSection(start: 10, end: 14, repeatCount: 3, pauseBetweenRepeats: 1)
    private let y = LoopSection(start: 20, end: 24, repeatCount: nil, pauseBetweenRepeats: 1)
    private var loops: TrackLoops { TrackLoops(sections: [x, y], pauseBetweenSections: 2) }

    private func status(_ state: LoopPlaybackState, repeat number: Int = 1, pause: TimeInterval? = nil, loops: TrackLoops? = nil) -> String {
        let status = LoopStatus(repeatNumber: number, pauseRemaining: pause, isLeadIn: false)
        let loops = loops ?? self.loops
        return LoopPhase.status(LoopPhase(state: state, status: status, loops: loops), loops: loops)
    }

    @Test func theSpecsWords() {
        #expect(status(.playing(x.id)) == "Loop 1 · 1 of 3")
        #expect(status(.playing(y.id), repeat: 4) == "Loop 2 · play 4 · forever")
        #expect(status(.playing(x.id), repeat: 1, pause: 0.6) == "Loop 1 · 1 of 3 · next in 1 s")
        #expect(status(.playing(x.id), repeat: 3, pause: 1.2) == "Loop 2 next in 2 s", "after the last play, the next loop's countdown")
        let z = LoopSection(start: 30, end: 34, repeatCount: 2, pauseBetweenRepeats: 1)
        let xz = TrackLoops(sections: [x, z], pauseBetweenSections: 2)
        #expect(status(.playing(z.id), repeat: 2, pause: 1.2, loops: xz) == "Loop 1 next in 2 s", "after the last loop, the first one's countdown")
        #expect(status(.marking(start: 3)) == "Loop start set · press ⌥⌘] at the end")
    }

    @Test func secondsRoundUp() {
        #expect(status(.playing(x.id), pause: 1.01) == "Loop 1 · 1 of 3 · next in 2 s")
        #expect(status(.playing(x.id), pause: 0.01) == "Loop 1 · 1 of 3 · next in 1 s")
    }

    @Test func loopsAreNamedByPositionAmongAllLoopsAndOffLoopsAreSkipped() {
        var off = LoopSection(start: 15, end: 18)
        off.isEnabled = false
        let withOff = TrackLoops(sections: [x, off, y], pauseBetweenSections: 2)
        #expect(status(.playing(y.id), loops: withOff) == "Loop 3 · play 1 · forever", "Loop 3: the one that's off still counts")
        #expect(status(.playing(x.id), repeat: 3, pause: 2, loops: withOff) == "Loop 3 next in 2 s", "the pause goes to the next loop that's on")
    }

    @Test func switchedOffOrNothingToSay() {
        var switchedOff = loops
        switchedOff.isEnabled = false
        #expect(status(.inactive, loops: switchedOff) == "Loops are off")
        #expect(status(.inactive, loops: TrackLoops()) == "")
    }

    /// The chip that follows the pointer while a loop is dragged (§2.2).
    @Test func theDragChipsWords() {
        #expect(LoopText.dragChip(42.31...65.5, edge: .start) == "Start 0:42.3")
        #expect(LoopText.dragChip(42.31...65.5, edge: .end) == "End 1:05.5")
        #expect(LoopText.dragChip(42.3...65.5, edge: nil) == "0:42.3 – 1:05.5 · 23.2 s")
        #expect(LoopText.dragChip(42.3...65.5, edge: .body) == "0:42.3 – 1:05.5 · 23.2 s")
    }
}
