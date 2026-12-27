import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// The waveform's key rules (docs/design/loop-waveform-editor.md §5.2): first match wins.
@Suite("Waveform keys")
struct WaveformKeysTests {
    private let loop = UUID()

    @Test func aAndBEditTheSelectedLoopElseTheDraftElseMark() {
        let selected = WaveformKeys.State(selectedLoop: loop)
        #expect(WaveformKeys.action(for: .a, state: selected) == .setEdgeToPlayhead(loop, .start))
        #expect(WaveformKeys.action(for: .b, state: selected) == .setEdgeToPlayhead(loop, .end))
        let draft = WaveformKeys.State(hasDraft: true)
        #expect(WaveformKeys.action(for: .a, state: draft) == .moveDraftEdge(.start))
        #expect(WaveformKeys.action(for: .b, state: draft) == .moveDraftEdge(.end))
        #expect(WaveformKeys.action(for: .a, state: .init()) == .markStart)
        #expect(WaveformKeys.action(for: .b, state: .init(isMarking: true)) == .markEnd)
        #expect(WaveformKeys.action(for: .b, state: .init(hasDraft: true, isMarking: true)) == .markEnd) // marking wins over a draft
        #expect(WaveformKeys.action(for: .b, state: .init()) == .beep)
    }

    @Test func arrowsNudgeASelectedEdgeElseMoveThePlayhead() {
        let edge = WaveformKeys.State(selectedLoop: loop, selectedEdge: .end)
        #expect(WaveformKeys.action(for: .right, state: edge) == .nudgeEdge(loop, .end, 0.1))
        #expect(WaveformKeys.action(for: .left, size: .fine, state: edge) == .nudgeEdge(loop, .end, -0.01))
        #expect(WaveformKeys.action(for: .right, size: .coarse, state: edge) == .nudgeEdge(loop, .end, 1))
        let noEdge = WaveformKeys.State(selectedLoop: loop)
        #expect(WaveformKeys.action(for: .right, state: noEdge) == .seek(by: 1))
        #expect(WaveformKeys.action(for: .left, size: .fine, state: noEdge) == .seek(by: -0.1))
        #expect(WaveformKeys.action(for: .right, size: .coarse, state: .init()) == .seek(by: 5))
    }

    @Test func tabSelectsLoopsUntilTheEndThenPassesOn() {
        #expect(WaveformKeys.action(for: .tab, state: .init(), hasNext: true) == .selectNext)
        #expect(WaveformKeys.action(for: .tab, state: .init(), hasNext: false) == .passOn)
        #expect(WaveformKeys.action(for: .backTab, state: .init(), hasPrevious: false) == .passOn)
        let sections = [LoopSection(start: 0, end: 5), LoopSection(start: 10, end: 15)]
        #expect(WaveformKeys.neighbour(of: nil, in: sections, forward: true) == sections[0].id)
        #expect(WaveformKeys.neighbour(of: nil, in: sections, forward: false) == sections[1].id)
        #expect(WaveformKeys.neighbour(of: sections[0].id, in: sections, forward: true) == sections[1].id)
        #expect(WaveformKeys.neighbour(of: sections[1].id, in: sections, forward: true) == nil)
    }

    @Test func returnDeleteFollowAndEscape() {
        #expect(WaveformKeys.action(for: .enter, state: .init(selectedLoop: loop, hasDraft: true)) == .addDraft)
        #expect(WaveformKeys.action(for: .enter, state: .init(selectedLoop: loop)) == .playLoop(loop))
        #expect(WaveformKeys.action(for: .enter, state: .init()) == .beep)
        #expect(WaveformKeys.action(for: .delete, state: .init(selectedLoop: loop)) == .delete(loop))
        #expect(WaveformKeys.action(for: .delete, state: .init()) == .beep)
        #expect(WaveformKeys.action(for: .f, state: .init()) == .toggleFollow)
        #expect(WaveformKeys.action(for: .escape, state: .init()) == .escape)
    }
}
