import Foundation
import Testing
@testable import PlayerCore

/// Randomized command sequences against the controller (with a fake output) to shake out crashes
/// (out-of-range indices, stale ids after edits) and invariant violations. Deterministic via seeds.
@MainActor
@Suite("PlayerController fuzz")
struct PlayerControllerFuzzTests {
    @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8] as [UInt64])
    func randomCommandsKeepInvariants(seed: UInt64) async throws {
        var rng = SeededRandom(seed: seed)
        let h = try await PlayerHarness.make(trackCount: 8)
        var library = h.library
        let ids = h.ids

        func randomTrackIDs() -> [Track.ID] {
            (0..<Int.random(in: 1...5, using: &rng)).map { _ in ids.randomElement(using: &rng)! }
        }
        func randomLoops() -> TrackLoops {
            var loops = TrackLoops(isEnabled: Bool.random(using: &rng), pauseBetweenSections: Double.random(in: 0...3, using: &rng))
            for _ in 0..<Int.random(in: 0...3, using: &rng) {
                let start = Double.random(in: -10...200, using: &rng)
                let repeatCount: Int? = Bool.random(using: &rng) ? nil : Int.random(in: -2...5, using: &rng)
                loops.upsert(LoopSection(start: start, end: start + Double.random(in: -5...40, using: &rng), repeatCount: repeatCount,
                                         pauseBetweenRepeats: Double.random(in: -1...3, using: &rng)), duration: 180)
            }
            return loops
        }

        for step in 0..<1_500 {
            let queue = h.player.queue
            switch Int.random(in: 0..<26, using: &rng) {
            case 0: h.player.play(randomTrackIDs(), startingAt: Int.random(in: -1...6, using: &rng))
            case 1: h.player.next()
            case 2: h.player.previous()
            case 3: h.player.togglePlayPause()
            case 4: h.player.seek(to: Double.random(in: -20...250, using: &rng))
            case 5: h.player.playNext(randomTrackIDs())
            case 6: h.player.addToQueue(randomTrackIDs())
            case 7:
                if let item = queue.items.randomElement(using: &rng) { h.player.removeFromQueue([item.id]) }
            case 8:
                if !queue.isEmpty {
                    let from = Int.random(in: 0..<queue.count, using: &rng)
                    h.player.moveQueueItems(fromOffsets: [from], toOffset: Int.random(in: 0...queue.count, using: &rng))
                }
            case 9: h.player.toggleShuffle()
            case 10: h.player.setRepeatMode(RepeatMode.allCases.randomElement(using: &rng)!)
            case 11: if let item = queue.items.randomElement(using: &rng) { h.player.skip(to: item.id) }
            case 12: h.fake.finishItem()
            case 13: if h.fake.loopRegion != nil { h.fake.finishLoopRegion() }
            case 14: if let track = h.player.currentTrack { h.player.setLoops(randomLoops(), for: track.id) }
            case 15: h.player.setLoopsEnabled(Bool.random(using: &rng))
            case 16: h.player.nextLoopSection()
            case 17: h.player.previousLoopSection()
            case 18: h.player.markLoopStart()
            case 19: h.player.markLoopEnd()
            case 20: h.player.addLoop(length: Double.random(in: -5...30, using: &rng))
            case 21: if let id = h.player.currentLoops?.sections.randomElement(using: &rng)?.id { h.player.playLoopSection(id) }
            case 22:
                // Library change: remove or restore a random track.
                let id = ids.randomElement(using: &rng)!
                if library[id] == nil { library[id] = h.library[id] } else { library[id] = nil }
                h.player.setLibrary(library)
            case 23: h.fake.failingURLs = Bool.random(using: &rng) ? [h.tracks.randomElement(using: &rng)!.url] : []
            case 24: h.player.skipForward()
            default: h.fake.currentTime = Double.random(in: 0...180, using: &rng)
            }

            // Invariants
            let q = h.player.queue
            #expect(q.items.count == q.shuffledItems.count, "step \(step)")
            #expect(Set(q.items.map(\.id)) == Set(q.shuffledItems.map(\.id)), "step \(step)")
            if let current = q.currentItemID {
                #expect(q.items.contains { $0.id == current }, "current item must be in the queue (step \(step))")
            } else {
                #expect(q.isEmpty, "a non-empty queue always has a current item (step \(step))")
            }
            if let active = h.player.activeLoopSectionID {
                #expect(h.player.currentLoops?.sections.contains { $0.id == active } == true, "active loop exists (step \(step))")
            }
            for section in h.player.currentLoops?.sections ?? [] {
                #expect(section.end > section.start, "normalized loop (step \(step))")
            }
            #expect(q.items.allSatisfy { library[$0.trackID] != nil }, "queue only holds library tracks (step \(step))")
        }
        await h.player.flushQueueSave()
        await h.player.flushLoopsSave()
    }
}
