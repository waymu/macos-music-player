import Foundation
import Testing
@testable import PlayerCore

/// Randomized command sequences against the controller (with a fake output) to shake out crashes (out-of-range
/// indices, stale ids) and invariant violations. Deterministic via seeds.
@MainActor
@Suite("PlayerController fuzz")
struct PlayerControllerFuzzTests {
    @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8] as [UInt64])
    func randomCommandsKeepInvariants(seed: UInt64) async throws {
        var rng = SeededRandom(seed: seed)
        let h = PlayerHarness.make(trackCount: 8)

        func randomFolder() -> [Track] {
            Array(h.tracks.prefix(Int.random(in: 1...h.tracks.count, using: &rng)))
        }
        func randomLoops() -> TrackLoops {
            var loops = TrackLoops(isEnabled: Bool.random(using: &rng), pauseBetweenSections: Double.random(in: 0...3, using: &rng))
            for _ in 0..<Int.random(in: 0...3, using: &rng) {
                let start = Double.random(in: -10...200, using: &rng)
                let repeatCount: Int? = Bool.random(using: &rng) ? nil : Int.random(in: -2...5, using: &rng)
                var section = LoopSection(start: start, end: start + Double.random(in: -5...40, using: &rng), repeatCount: repeatCount,
                                          pauseBetweenRepeats: Double.random(in: -1...3, using: &rng))
                section.isEnabled = Bool.random(using: &rng)
                loops.upsert(section, duration: 180)
            }
            return loops
        }

        for step in 0..<1_500 {
            switch Int.random(in: 0..<20, using: &rng) {
            case 0: h.player.play(randomFolder(), startingAt: Int.random(in: -1...8, using: &rng))
            case 1: h.player.next()
            case 2: h.player.previous()
            case 3: h.player.togglePlayPause()
            case 4: h.player.seek(to: Double.random(in: -20...250, using: &rng))
            case 5: h.player.updateFiles(randomFolder())
            case 6: h.fake.finishItem()
            case 7: if h.fake.loopRegion != nil { h.fake.finishLoopRegion() }
            case 8: if let track = h.player.currentTrack { h.player.setLoops(randomLoops(), for: track.id) }
            case 9: h.player.setLoopsEnabled(Bool.random(using: &rng))
            case 10: h.player.nextLoopSection()
            case 11: h.player.previousLoopSection()
            case 12: h.player.markLoopStart()
            case 13: h.player.markLoopEnd()
            case 14: h.player.addLoop(from: Double.random(in: -5...200, using: &rng), to: Double.random(in: -5...200, using: &rng))
            case 15: if let id = h.player.currentLoops?.sections.randomElement(using: &rng)?.id { h.player.playLoopSection(id) }
            case 16: h.fake.failingURLs = Bool.random(using: &rng) ? [h.tracks.randomElement(using: &rng)!.url] : []
            case 17: h.player.skipForward()
            case 18: Bool.random(using: &rng) ? h.player.slower() : h.player.faster()
            default: h.fake.currentTime = Double.random(in: 0...180, using: &rng)
            }

            // Invariants
            if let index = h.player.currentIndex {
                #expect(h.player.files.indices.contains(index), "the current index is in the queue (step \(step))")
            }
            if let active = h.player.activeLoopSectionID {
                #expect(h.player.currentLoops?.playback.sections.contains { $0.id == active } == true, "the active loop is on (step \(step))")
            }
            for section in h.player.currentLoops?.sections ?? [] {
                #expect(section.end > section.start, "normalized loop (step \(step))")
            }
            #expect(PlayerController.speeds.contains(h.player.rate), "a speed step (step \(step))")
        }
        h.player.flushLoopsSave()
    }
}
