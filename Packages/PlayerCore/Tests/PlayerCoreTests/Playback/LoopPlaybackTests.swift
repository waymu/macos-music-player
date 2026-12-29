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
        #expect(tiny.end - tiny.start == LoopSection.minimumLength)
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

    @Test func regionCarriesPausesAndEverySectionPausesAfter() {
        let loops = TrackLoops(
            sections: [LoopSection(start: 10, end: 20, repeatCount: 3, pauseBetweenRepeats: 2), LoopSection(start: 30, end: 40, repeatCount: nil)],
            pauseBetweenSections: 4
        )
        #expect(loops.region(at: 0) == LoopRegion(start: 10, end: 20, repeatCount: 3, pauseBetweenRepeats: 2, pauseAfter: 4))
        #expect(loops.region(at: 1) == LoopRegion(start: 30, end: 40, repeatCount: nil, pauseBetweenRepeats: 0, pauseAfter: 4),
                "the last one too: the first loop follows it")
    }

    @Test func turnedOffLoopsAreKeptButLeftOutOfPlayback() {
        var off = LoopSection(start: 30, end: 40)
        off.isEnabled = false
        let loops = TrackLoops(sections: [LoopSection(start: 10, end: 20), off, LoopSection(start: 50, end: 60)], pauseBetweenSections: 2)
        #expect(loops.sections.count == 3)
        #expect(loops.playback.sections.map(\.start) == [10, 50])
        #expect(loops.playback.region(at: 1).pauseAfter == 2, "the last loop that's on pauses before the first again")
        #expect(loops.isActive)
        let allOff = TrackLoops(sections: [off])
        #expect(!allOff.isActive, "every loop off is the same as loops off")
    }

    @Test func savedLoopsWithoutTheSwitchAreOn() throws {
        let json = #"{"isEnabled": true, "pauseBetweenSections": 2, "sections": [{"id": "6A1D1E52-6B2F-4F42-9D8C-1C1E3F8E2B11", "start": 10, "end": 20, "repeatCount": 3, "pauseBetweenRepeats": 1}]}"#
        let loops = try JSONDecoder().decode(TrackLoops.self, from: Data(json.utf8))
        #expect(loops.sections.first?.isEnabled == true)
        var section = try #require(loops.sections.first)
        section.isEnabled = false
        let roundTrip = try JSONDecoder().decode(LoopSection.self, from: JSONEncoder().encode(section))
        #expect(roundTrip == section)
    }

    /// A damaged saved file can't make an inverted range: such a loop is left out when read; the rest come sorted.
    @Test func savedLoopsThatArentRangesAreLeftOut() throws {
        let json = #"{"isEnabled": true, "pauseBetweenSections": 2, "sections": [{"id": "6A1D1E52-6B2F-4F42-9D8C-1C1E3F8E2B11", "start": 30, "end": 40, "pauseBetweenRepeats": 1}, {"id": "6A1D1E52-6B2F-4F42-9D8C-1C1E3F8E2B12", "start": 20, "end": 10, "pauseBetweenRepeats": 1}, {"id": "6A1D1E52-6B2F-4F42-9D8C-1C1E3F8E2B13", "start": 5, "end": 8, "pauseBetweenRepeats": 1}]}"#
        let loops = try JSONDecoder().decode(TrackLoops.self, from: Data(json.utf8))
        #expect(loops.sections.map(\.start) == [5, 30])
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
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.loopRegion == LoopRegion(start: 10, end: 20, repeatCount: 2, pauseBetweenRepeats: 1, pauseAfter: 3))
        #expect(h.fake.currentTime == 10)
    }

    /// Decision 43 (tests map row 3): with a loop on, the loops repeat as a set and the file never advances by itself;
    /// with every loop off it plays on to the next file.
    @Test func sectionsRepeatAsASetAndTheFileAdvancesOnlyWithEveryLoopOff() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        h.fake.finishLoopRegion()
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.loopRegion?.start == 40)
        #expect(h.fake.loopRegion?.pauseAfter == 3, "the file's pause between loops after the last section too")
        #expect(h.player.isPlaying)
        #expect(h.fake.isPlaying, "output is resumed for the next section")
        h.fake.finishLoopRegion()
        #expect(h.player.activeLoopSectionID == verse.id && h.fake.currentTime == 10, "after the last loop, the first again")
        #expect(h.player.currentTrack?.id == h.ids[0] && h.fake.isPlaying, "the same file, playing")
        var verseOff = verse, chorusOff = chorus
        verseOff.isEnabled = false
        chorusOff.isEnabled = false
        h.player.setLoops(TrackLoops(sections: [verseOff, chorusOff], pauseBetweenSections: 3), for: h.ids[0])
        #expect(h.player.loopState == .inactive && h.fake.loopRegion == nil, "every loop off: straight through")
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1], "then the next file")
    }

    /// Decision 43: the loop playing deleted (or turned off) goes on to the next loop that's on, after the last to the
    /// first; with none left on, the file plays straight through.
    @Test func theLoopPlayingDeletedGoesOnInTheLoops() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        h.player.playLoopSection(chorus.id)
        h.fake.currentTime = 45
        h.player.setLoops(TrackLoops(sections: [verse], pauseBetweenSections: 3), for: h.ids[0])
        #expect(h.player.activeLoopSectionID == verse.id && h.fake.currentTime == 10, "the last one deleted: the first")
        h.player.setLoops(TrackLoops(sections: [], pauseBetweenSections: 3), for: h.ids[0])
        #expect(h.player.loopState == .inactive && h.fake.loopRegion == nil, "none left: straight through")
        #expect(h.player.isPlaying)
    }

    @Test func seekingIntoLoopsAndFreePlay() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        h.player.seek(to: 45)
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 45)
        h.player.seek(to: 25) // between loops → play from here into the next loop (lead-in, no jump)
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 25)
        #expect(h.player.loopStatus?.isLeadIn == true)
        h.player.seek(to: 5) // before the first loop → lead-in to it
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.currentTime == 5)
        h.player.seek(to: 100) // past the last loop → the first loop
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.currentTime == 10)
        #expect(h.player.currentTrack?.id == h.ids[0])
    }

    @Test func seekWithinActiveLoopKeepsCount() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        let changes = h.fake.loopRegionChanges
        h.player.seek(to: 15)
        #expect(h.fake.loopRegionChanges == changes, "region untouched, so the engine keeps the repeat number")
    }

    /// Every jump the user makes is one reschedule of the output (a stop and a start of the player), not one per step
    /// on the way: v2 spec §8, no main-thread stall over 16 ms.
    @Test func everyJumpIsOneReschedule() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        func jump(_ name: String, _ action: () -> Void) {
            h.fake.reschedules = 0
            action()
            #expect(h.fake.reschedules == 1, "\(name): \(h.fake.reschedules) reschedules")
        }
        h.fake.currentTime = 15
        jump("the loop playing, again") { h.player.playLoopSection(verse.id) }
        #expect(h.fake.currentTime == 10 && h.player.loopStatus?.repeatNumber == 1)
        jump("another loop") { h.player.playLoopSection(chorus.id) }
        #expect(h.player.activeLoopSectionID == chorus.id && h.fake.currentTime == 40)
        jump("Previous Loop") { h.player.previousLoopSection() }
        #expect(h.player.activeLoopSectionID == verse.id && h.fake.currentTime == 10)
        jump("Next Loop") { h.player.nextLoopSection() }
        #expect(h.player.activeLoopSectionID == chorus.id)
        jump("Next Loop from the last") { h.player.nextLoopSection() }
        #expect(h.player.activeLoopSectionID == verse.id && h.fake.currentTime == 10, "wraps to the first")
        jump("a seek into a loop") { h.player.seek(to: 15) }
        #expect(h.player.activeLoopSectionID == verse.id && h.fake.currentTime == 15)
        jump("a seek before a loop") { h.player.seek(to: 30) }
        #expect(h.player.activeLoopSectionID == chorus.id && h.player.loopStatus?.isLeadIn == true)
        jump("a seek past the last loop") { h.player.seek(to: 100) }
        #expect(h.player.activeLoopSectionID == verse.id && h.fake.currentTime == 10, "to the first loop")
        jump("a new loop") { h.player.addLoop(from: 120, to: 130) }
        #expect(h.fake.currentTime == 120 && h.player.currentLoops?.sections.count == 3)
        #expect(h.player.isPlaying)
    }

    @Test func finishedLoopJumpsOverTheGapToTheNextLoop() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        h.fake.finishLoopRegion()
        #expect(h.fake.currentTime == 40)
        #expect(h.player.loopStatus?.isLeadIn == false)
    }

    @Test func turningLoopsOnFollowsPositionRules() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(TrackLoops(isEnabled: false, sections: [verse, chorus]), for: h.ids[0])
        h.player.play(h.tracks)
        h.fake.currentTime = 15 // inside the verse → keep playing
        h.player.setLoopsEnabled(true)
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.currentTime == 15)

        h.player.setLoopsEnabled(false)
        h.fake.currentTime = 30 // between → jump to the next loop
        h.player.setLoopsEnabled(true)
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 40)

        h.player.setLoopsEnabled(false)
        h.fake.currentTime = 100 // after the last → jump to the first loop
        h.player.setLoopsEnabled(true)
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.currentTime == 10)
    }

    @Test func markingSuspendsLoopsThenCreatesAndPlaysTheLoop() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(TrackLoops(sections: [verse]), for: h.ids[0])
        h.player.play(h.tracks)
        h.fake.currentTime = 12
        h.player.markLoopStart()
        #expect(h.player.loopState == .marking(start: 11.8))
        #expect(h.fake.loopRegion == nil, "playback runs straight through while marking")
        h.fake.currentTime = 30 // the user listens past the verse's end
        let id = try #require(h.player.markLoopEnd())
        let created = try #require(h.player.currentLoops?.sections.first { $0.id == id })
        #expect(created.start == 11.8)
        #expect(created.end == 30)
        #expect(created.repeatCount == 3)
        #expect(created.pauseBetweenRepeats == 1)
        #expect(h.player.activeLoopSectionID == id)
        #expect(h.fake.currentTime == 11.8)
        #expect(h.player.isPlaying)
    }

    @Test func cancellingMarkingRestoresLoops() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        h.player.markLoopStart()
        h.player.cancelLoopMarking()
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.loopRegion?.start == 10)
    }

    @Test func previousWithLoopsRestartsFirstLoopUnlessInItsFirstPlay() async throws {
        let h = PlayerHarness.make()
        let late = LoopSection(start: 30, end: 60, repeatCount: 3)
        h.player.setLoops(TrackLoops(sections: [late]), for: h.ids[1])
        h.player.play(h.tracks, startingAt: 1)
        h.fake.currentTime = 50
        h.fake.loopStatus = LoopStatus(repeatNumber: 2, pauseRemaining: nil)
        h.player.previous()
        #expect(h.player.currentTrack?.id == h.ids[1], "second play → restart the first loop")
        #expect(h.fake.currentTime == 30)
        #expect(h.player.loopStatus?.repeatNumber == 1)
        h.fake.currentTime = 32 // first play, 2 s in
        h.player.previous()
        #expect(h.player.currentTrack?.id == h.ids[0], "first play → previous song")
    }

    @Test func newLoopsCopyTheLastChangedValues() async throws {
        let h = PlayerHarness.make()
        var loops = twoSections()
        h.player.setLoops(loops, for: h.ids[0])
        var edited = chorus
        edited.repeatCount = nil // forever
        edited.pauseBetweenRepeats = 4
        loops.upsert(edited, duration: 180)
        h.player.setLoops(loops, for: h.ids[0])
        h.player.play(h.tracks)
        h.fake.currentTime = 100
        let id = try #require(h.player.addLoop(from: 100, to: 110))
        let added = try #require(h.player.currentLoops?.sections.first { $0.id == id })
        #expect(added.repeatCount == nil)
        #expect(added.pauseBetweenRepeats == 4)
        #expect(h.store.state.loopDefaults.repeatCount == nil)
    }

    @Test func editingActiveSectionKeepsItActive() async throws {
        let h = PlayerHarness.make()
        var loops = twoSections()
        h.player.setLoops(loops, for: h.ids[0])
        h.player.play(h.tracks)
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
        let h = PlayerHarness.make()
        var loops = twoSections()
        h.player.setLoops(loops, for: h.ids[0])
        h.player.play(h.tracks)
        loops.remove(verse.id)
        h.player.setLoops(loops, for: h.ids[0])
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 10, "no jump: plays on into the next loop")
        #expect(h.player.loopStatus?.isLeadIn == true)
    }

    @Test func disablingLoopsReturnsToNormalPlayback() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        h.player.setLoopsEnabled(false)
        #expect(h.fake.loopRegion == nil)
        #expect(h.player.activeLoopSectionID == nil)
        #expect(h.player.currentLoops?.sections.count == 2, "sections are kept")
        #expect(h.fake.nextURL == h.url(1), "gapless next is back")
    }

    @Test func playSectionJumpsAndEnablesLoops() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(TrackLoops(isEnabled: false, sections: [verse, chorus]), for: h.ids[0])
        h.player.play(h.tracks)
        h.player.pause()
        h.player.playLoopSection(chorus.id)
        #expect(h.player.currentLoops?.isEnabled == true)
        #expect(h.player.activeLoopSectionID == chorus.id)
        #expect(h.fake.currentTime == 40)
        #expect(h.player.isPlaying)
    }

    /// The user's example (v2 brief): loops X, Y, Z in song order, each 3 plays with 1 s between plays, 2 s between
    /// loops; a loop that's off is skipped with no pause for it.
    @Test func threeLoopsThreePlaysOneSecondTwoSeconds() async throws {
        let h = PlayerHarness.make()
        let x = LoopSection(name: "X", start: 10, end: 14, repeatCount: 3, pauseBetweenRepeats: 1)
        let y = LoopSection(name: "Y", start: 20, end: 24, repeatCount: 3, pauseBetweenRepeats: 1)
        let z = LoopSection(name: "Z", start: 30, end: 34, repeatCount: 3, pauseBetweenRepeats: 1)
        h.player.setLoops(TrackLoops(sections: [z, x, y], pauseBetweenSections: 2), for: h.ids[0])
        h.player.play(h.tracks)
        var regions: [LoopRegion?] = [h.fake.loopRegion]
        h.fake.finishLoopRegion()
        regions.append(h.fake.loopRegion)
        h.fake.finishLoopRegion()
        regions.append(h.fake.loopRegion)
        #expect(regions == [
            LoopRegion(start: 10, end: 14, repeatCount: 3, pauseBetweenRepeats: 1, pauseAfter: 2),
            LoopRegion(start: 20, end: 24, repeatCount: 3, pauseBetweenRepeats: 1, pauseAfter: 2),
            LoopRegion(start: 30, end: 34, repeatCount: 3, pauseBetweenRepeats: 1, pauseAfter: 2),
        ], "song order, 2 s between loops, and after the last")
        h.fake.finishLoopRegion()
        #expect(h.fake.loopRegion?.start == 10 && h.fake.currentTime == 10, "then X again, at play 1")
        #expect(h.player.currentTrack?.id == h.ids[0])

        var yOff = y
        yOff.isEnabled = false
        h.player.setLoops(TrackLoops(sections: [x, yOff, z], pauseBetweenSections: 2), for: h.ids[1])
        h.player.play(h.tracks, startingAt: 1)
        #expect(h.fake.loopRegion == LoopRegion(start: 10, end: 14, repeatCount: 3, pauseBetweenRepeats: 1, pauseAfter: 2))
        h.fake.finishLoopRegion()
        #expect(h.fake.loopRegion == LoopRegion(start: 30, end: 34, repeatCount: 3, pauseBetweenRepeats: 1, pauseAfter: 2),
                "Y is off: straight from X's pause to Z")
    }

    @Test func playbackSkipsALoopThatIsOff() async throws {
        let h = PlayerHarness.make()
        var bridge = LoopSection(name: "Bridge", start: 25, end: 30, repeatCount: 2)
        bridge.isEnabled = false
        h.player.setLoops(TrackLoops(sections: [verse, bridge, chorus], pauseBetweenSections: 3), for: h.ids[0])
        h.player.play(h.tracks)
        #expect(h.player.activeLoopSectionID == verse.id)
        h.fake.finishLoopRegion()
        #expect(h.player.activeLoopSectionID == chorus.id, "the loop that's off is skipped")
        h.player.previousLoopSection()
        #expect(h.player.activeLoopSectionID == verse.id)
        h.player.seek(to: 26)
        #expect(h.player.activeLoopSectionID == chorus.id, "a seek into a loop that's off goes on to the next one")
    }

    @Test func playingALoopThatIsOffTurnsItOn() async throws {
        let h = PlayerHarness.make()
        var bridge = LoopSection(name: "Bridge", start: 25, end: 30)
        bridge.isEnabled = false
        h.player.setLoops(TrackLoops(sections: [verse, bridge]), for: h.ids[0])
        h.player.play(h.tracks)
        h.player.playLoopSection(bridge.id)
        #expect(h.player.activeLoopSectionID == bridge.id)
        #expect(h.player.currentLoops?.sections.first { $0.id == bridge.id }?.isEnabled == true)
    }

    /// v2-simple.md §2.2: a new loop turns Loops on and playback jumps to its start, playing only if it was.
    @Test func aNewLoopMadeWhilePausedStaysPaused() async throws {
        let h = PlayerHarness.make()
        h.player.play(h.tracks)
        h.player.pause()
        let id = try #require(h.player.addLoop(from: 40, to: 50))
        #expect(h.player.activeLoopSectionID == id)
        #expect(h.fake.currentTime == 40)
        #expect(!h.player.isPlaying)
    }

    /// A jump to a loop (or past the last one) moves the place while paused too: the bar's times and slider, which
    /// follow seekRevision, show it (v2-simple.md §1.4).
    @Test func aJumpWhilePausedTellsTheBarThePlaceMoved() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        h.player.pause()
        var revision = h.player.clock.seekRevision
        for jump in [{ h.player.nextLoopSection() }, { h.player.previousLoopSection() }, { h.player.playLoopSection(chorus.id, autoplay: false) }] {
            jump()
            #expect(h.player.clock.seekRevision > revision)
            revision = h.player.clock.seekRevision
        }
        h.player.nextLoopSection() // from the last loop to the first
        #expect(h.player.activeLoopSectionID == verse.id && h.player.clock.seekRevision > revision)
        #expect(!h.player.isPlaying)
    }

    @Test func nextAndPreviousSection() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[0])
        h.player.play(h.tracks)
        h.player.nextLoopSection()
        #expect(h.player.activeLoopSectionID == chorus.id)
        h.player.previousLoopSection()
        #expect(h.player.activeLoopSectionID == verse.id)
        h.player.nextLoopSection()
        h.player.nextLoopSection()
        #expect(h.player.activeLoopSectionID == verse.id, "next loop after the last wraps to the first")
        #expect(h.player.currentTrack?.id == h.ids[0] && h.fake.currentTime == 10)
    }

    @Test func noGaplessTransitionIntoTrackWithLoops() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(), for: h.ids[1])
        h.player.play(h.tracks)
        #expect(h.fake.nextURL == nil)
        h.fake.finishItem()
        #expect(h.player.currentTrack?.id == h.ids[1])
        #expect(h.player.activeLoopSectionID == verse.id)
        #expect(h.fake.currentTime == 10)
    }

    @Test func loopsAreSavedPerFile() async throws {
        let h = PlayerHarness.make()
        h.player.setLoops(twoSections(pause: 7), for: h.ids[2])
        #expect(h.store.state.loops[h.ids[2]]?.loops == twoSections(pause: 7))
        #expect(h.store.state.loops[h.ids[2]]?.fileName == "3.mp3")
        // No loops and the switch off: forgotten.
        h.player.setLoops(TrackLoops(isEnabled: false), for: h.ids[2])
        #expect(h.store.state.loops.isEmpty)
    }

    @Test func markLoopEndRejectsTooShortLoops() async throws {
        let h = PlayerHarness.make()
        h.player.play(h.tracks)
        h.fake.currentTime = 20
        h.player.markLoopStart()
        h.fake.currentTime = 20.1
        #expect(h.player.markLoopEnd() == nil)
        #expect(h.player.loopState == .marking(start: 19.8), "marking continues")
    }

    @Test func addLoopFromTo() async throws {
        let h = PlayerHarness.make()
        h.player.play(h.tracks)
        let id = try #require(h.player.addLoop(from: 50, to: 30))
        let loop = try #require(h.player.currentLoops?.sections.first { $0.id == id })
        #expect((loop.start, loop.end) == (30, 50))
        #expect(h.player.activeLoopSectionID == id)
        #expect(h.player.addLoop(from: 10, to: 10.2) == nil)
    }
}
