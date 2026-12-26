import Foundation
import Testing
@testable import PlayerCore

@Suite("TrackLoops model")
struct TrackLoopsTests {
    @Test func sectionsStaySortedByStart() {
        var loops = TrackLoops()
        loops.upsert(LoopSection(start: 60, end: 70), duration: 180)
        loops.upsert(LoopSection(start: 10, end: 20), duration: 180)
        loops.upsert(LoopSection(start: 30, end: 40), duration: 180)
        #expect(loops.sections.map(\.start) == [10, 30, 60])
    }

    @Test func normalizationOrdersClampsAndEnforcesMinimumLength() {
        let reversed = LoopSection(start: 50, end: 40).normalized(duration: 180)
        #expect((reversed.start, reversed.end) == (40, 50))
        let beyond = LoopSection(start: 175, end: 400).normalized(duration: 180)
        #expect(beyond.end == 180)
        let tiny = LoopSection(start: 10, end: 10.1).normalized(duration: 180)
        #expect(tiny.length == LoopSection.minimumLength)
        let atEnd = LoopSection(start: 180, end: 180).normalized(duration: 180)
        #expect(atEnd.start == 179.5 && atEnd.end == 180)
        let counts = LoopSection(start: 0, end: 5, repeatCount: 500, pauseBetweenRepeats: -3).normalized(duration: 180)
        #expect(counts.repeatCount == 99)
        #expect(counts.pauseBetweenRepeats == 0)
        #expect(LoopSection(name: "  ", start: 0, end: 5).normalized(duration: 180).name == nil)
    }

    @Test func playbackSectionLookup() {
        let loops = TrackLoops(sections: [LoopSection(start: 10, end: 20), LoopSection(start: 30, end: 40)])
        #expect(loops.indexOfSection(forPlaybackFrom: 0) == 0)
        #expect(loops.indexOfSection(forPlaybackFrom: 15) == 0)
        #expect(loops.indexOfSection(forPlaybackFrom: 20) == 1, "B is exclusive")
        #expect(loops.indexOfSection(forPlaybackFrom: 35) == 1)
        #expect(loops.indexOfSection(forPlaybackFrom: 45) == nil)
    }

    @Test func regionCarriesPausesAndOnlyNonLastSectionsPauseAfter() {
        let loops = TrackLoops(
            sections: [LoopSection(start: 10, end: 20, repeatCount: 3, pauseBetweenRepeats: 2), LoopSection(start: 30, end: 40, repeatCount: nil)],
            pauseBetweenSections: 4
        )
        #expect(loops.region(at: 0) == LoopRegion(start: 10, end: 20, repeatCount: 3, pauseBetweenRepeats: 2, pauseAfter: 4))
        #expect(loops.region(at: 1) == LoopRegion(start: 30, end: 40, repeatCount: nil, pauseBetweenRepeats: 0, pauseAfter: 0))
    }

    @Test func activeRequiresEnabledAndSections() {
        #expect(!TrackLoops().isActive)
        #expect(!TrackLoops(isEnabled: false, sections: [LoopSection(start: 0, end: 5)]).isActive)
        #expect(TrackLoops(sections: [LoopSection(start: 0, end: 5)]).isActive)
    }
}

@MainActor
@Suite("A-B repeat playback")
struct LoopPlaybackTests {
    let verse = LoopSection(name: "Verse", start: 10, end: 20, repeatCount: 2, pauseBetweenRepeats: 1)
    let chorus = LoopSection(name: "Chorus", start: 40, end: 50, repeatCount: 3)

    func twoSections(pause: TimeInterval = 3) -> TrackLoops {
        TrackLoops(sections: [verse, chorus], pauseBetweenSections: pause)
    }

    @Test func playingTrackWithLoopsStartsAtFirstSection() async throws {
        let h = try await PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.ids)
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.loopRegion == LoopRegion(start: 10, end: 20, repeatCount: 2, pauseBetweenRepeats: 1, pauseAfter: 3))
        #expect(h.fake.currentTime == 10)
    }

    @Test func sectionsPlayInOrderThenTrackFinishes() async throws {
        let h = try await PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.ids)
        h.fake.finishLoopRegion()
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.loopRegion?.start == 40)
        #expect(h.fake.loopRegion?.pauseAfter == 0, "no pause after the last section")
        #expect(h.player.isPlaying)
        #expect(h.fake.isPlaying, "output is resumed for the next section")
        h.fake.finishLoopRegion()
        #expect(h.player.currentTrack?.id == h.ids[1], "after the last section the track is finished")
        #expect(h.player.activeLoopSectionID == nil)
        #expect(h.fake.loopRegion == nil)
    }

    @Test func repeatOneRestartsTheSectionSequence() async throws {
        let h = try await PlayerHarness.make()
        h.player.setRepeatMode(.one)
        h.player.setLoops(TrackLoops(sections: [verse]), for: h.ids[0])
        h.player.play(h.ids)
        h.fake.finishLoopRegion()
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.player.isPlaying)
    }

    @Test func seekingSelectsSectionsOrFinishes() async throws {
        let h = try await PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.ids)
        h.player.seek(to: 45)
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 45)
        h.player.seek(to: 25) // between sections → next section's start
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 40)
        h.player.seek(to: 5) // before the first → first section
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.currentTime == 10)
        h.player.seek(to: 100) // past the last → track finishes
        #expect(h.player.currentTrack?.id == h.ids[1])
    }

    @Test func editingActiveSectionKeepsItActive() async throws {
        let h = try await PlayerHarness.make()
        var loops = twoSections()
        h.player.setLoops(loops, for: h.ids[0])
        h.player.play(h.ids)
        h.fake.currentTime = 15
        var edited = verse
        edited.repeatCount = 5
        loops.upsert(edited, duration: 180)
        h.player.setLoops(loops, for: h.ids[0])
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.loopRegion?.repeatCount == 5)
        #expect(h.fake.currentTime == 15, "no jump while still inside the section")
    }

    @Test func deletingActiveSectionMovesToNextSection() async throws {
        let h = try await PlayerHarness.make()
        var loops = twoSections()
        h.player.setLoops(loops, for: h.ids[0])
        h.player.play(h.ids)
        loops.remove(verse.id)
        h.player.setLoops(loops, for: h.ids[0])
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 40)
    }

    @Test func disablingLoopsReturnsToNormalPlayback() async throws {
        let h = try await PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.ids)
        h.player.setLoopsEnabled(false)
        #expect(h.fake.loopRegion == nil)
        #expect(h.player.activeLoopSectionID == nil)
        #expect(h.player.currentLoops?.sections.count == 2, "sections are kept")
        #expect(h.fake.nextURL == h.url(1), "gapless next is back")
    }

    @Test func playSectionJumpsAndEnablesLoops() async throws {
        let h = try await PlayerHarness.make()
        h.player.setLoops(TrackLoops(isEnabled: false, sections: [verse, chorus]), for: h.ids[0])
        h.player.play(h.ids)
        h.player.pause()
        h.player.playLoopSection(chorus.id)
        #expect(h.player.currentLoops?.isEnabled == true)
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 40)
        #expect(h.player.isPlaying)
    }

    @Test func nextAndPreviousSection() async throws {
        let h = try await PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.ids)
        h.player.nextLoopSection()
        #expect(h.player.activeLoopSectionID == chorus.id)
        h.player.previousLoopSection()
        #expect(h.player.activeLoopSectionID == verse.id)
        h.player.nextLoopSection()
        h.player.nextLoopSection()
        #expect(h.player.currentTrack?.id == h.ids[1], "next section after the last finishes the track")
    }

    @Test func noGaplessTransitionIntoTrackWithLoops() async throws {
        let h = try await PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[1])
        h.player.play(h.ids)
        #expect(h.fake.nextURL == nil)
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.currentTime == 10)
    }

    @Test func loopsArePersisted() async throws {
        let h = try await PlayerHarness.make()
        h.player.setLoops(twoSections(pause: 7), for: h.ids[2])
        await h.player.flushLoopsSave()
        let stored = try await h.db.fetchAllLoops()
        #expect(stored[h.ids[2]] == twoSections(pause: 7))
        // Removing every section deletes the row.
        h.player.setLoops(TrackLoops(isEnabled: false), for: h.ids[2])
        await h.player.flushLoopsSave()
        #expect(try await h.db.fetchAllLoops().isEmpty)
    }

    @Test func loopsAreDeletedWithTheirTrack() async throws {
        let h = try await PlayerHarness.make()
        try await h.db.saveLoops(twoSections(), for: h.ids[0])
        try await h.db.deleteTracks([h.ids[0]])
        #expect(try await h.db.fetchAllLoops().isEmpty)
    }
}
