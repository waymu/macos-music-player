import AppKit
import PlayerCore
import SwiftUI

/// A zoom or pan animated on display-link ticks (§4.5, §4.6): the zoom interpolates in log space, the start time
/// linearly, both eased out.
struct ViewportAnimation {
    let from: WaveformViewport
    let to: WaveformViewport
    let start: TimeInterval
    let duration: TimeInterval

    /// The viewport at host time `now`, and whether the animation is over.
    func viewport(at now: TimeInterval) -> (WaveformViewport, isDone: Bool) {
        let progress = duration > 0 ? min(1, max(0, (now - start) / duration)) : 1
        guard progress < 1 else { return (to, true) }
        let eased = 1 - pow(1 - progress, 3) // ease out
        var viewport = from
        let fromZoom = max(from.pointsPerSecond, 1e-9), toZoom = max(to.pointsPerSecond, 1e-9)
        viewport.zoom(toPointsPerSecond: exp(log(fromZoom) + (log(toZoom) - log(fromZoom)) * eased), around: 0)
        viewport.scroll(toStartTime: from.startTime + (to.startTime - from.startTime) * eased)
        return (viewport, false)
    }
}

/// Zooming, panning, smart zoom, the rubber band, Follow and drag autoscroll
/// (docs/design/loop-waveform-editor.md §4.1, §4.5, §4.6). Continuous motion runs on the strip's display link, which
/// asks ``advance(at:)`` on each tick; nothing here runs while nothing moves.
extension LoopWaveformController {
    /// Rubber-band spring-back, Follow paging and smart-zoom durations.
    static let springBackDuration: TimeInterval = 0.25
    static let pageDuration: TimeInterval = 0.3
    static let zoomStepDuration: TimeInterval = 0.2
    static let smartZoomDuration: TimeInterval = 0.25
    /// Autoscroll zone at the lane's sides, and its top speed in view widths per second (§4.2).
    static let autoscrollZone: Double = 16
    static let autoscrollSpeed: Double = 1.5

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Whether something moves on its own, so the display link must run (§7.4).
    var wantsDisplayLink: Bool {
        isPlaying || animation != nil || springBack != nil || autoscrollDepth != 0
    }

    /// The rubber band's drawn offset, in points (positive: the content shifts left, past the end).
    var rubberBandOffset: Double {
        WaveformViewport.rubberBand(overscroll, dimension: max(1, viewport.width))
    }

    // MARK: Direct manipulation

    /// Pinch (`magnify(with:)`) or ⌘-scroll: zoom by `factor` around `anchorX`; hard stop at the limits (§4.1).
    func zoom(by factor: Double, around anchorX: Double) {
        guard viewport.duration > 0 else { return }
        stopFollowing()
        animation = nil
        viewport.zoom(by: factor, around: anchorX)
        viewportChanged()
    }

    /// A two-finger or wheel pan by `deltaX` points (positive shows later audio). `elastic` lets a trackpad pan go
    /// past the ends as a rubber band, which springs back when the gesture ends (§4.1).
    func pan(by deltaX: Double, elastic: Bool) {
        guard viewport.duration > 0, viewport.pointsPerSecond > 0 else { return }
        stopFollowing()
        animation = nil
        springBack = nil
        (viewport, overscroll) = Self.panned(viewport, overscroll: overscroll, by: deltaX, elastic: elastic)
        viewportChanged()
    }

    /// `viewport` panned by `deltaX` points from a rubber band of `overscroll` points: the viewport stays clamped and
    /// the rest becomes the new overscroll (0 unless `elastic`). Panning back first takes up the overscroll.
    static func panned(_ viewport: WaveformViewport, overscroll: Double, by deltaX: Double, elastic: Bool) -> (WaveformViewport, Double) {
        let scale = viewport.pointsPerSecond
        guard scale > 0, deltaX.isFinite else { return (viewport, overscroll) }
        let maxX = max(0, viewport.duration - viewport.visibleDuration) * scale
        let virtualX = viewport.startTime * scale + overscroll + deltaX
        let clamped = min(max(virtualX, 0), maxX)
        var panned = viewport
        panned.scroll(toStartTime: clamped / scale)
        return (panned, elastic ? virtualX - clamped : 0)
    }

    /// The pan gesture (and its momentum) ended: the rubber band springs back (instantly with Reduce Motion).
    func endPan(at now: TimeInterval) {
        guard overscroll != 0 else { return }
        if reduceMotion {
            overscroll = 0
            viewportChanged()
        } else {
            springBack = (overscroll, now)
            onChange?(.motion)
        }
    }

    /// Smart zoom (two-finger double-tap): fitted → the previous zoom (×8 if none) around the pointer; zoomed → fit,
    /// remembering the zoom (§4.1).
    func smartZoom(around anchorX: Double, at now: TimeInterval) {
        guard viewport.duration > 0 else { return }
        stopFollowing()
        var target = viewport
        if viewport.isZoomedToFit {
            let zoom = previousZoom?.pointsPerSecond ?? viewport.minimumPointsPerSecond * 8
            target.zoom(toPointsPerSecond: zoom, around: anchorX)
        } else {
            previousZoom = (viewport.pointsPerSecond, viewport.startTime)
            target.zoomToFit()
        }
        animate(to: target, duration: Self.smartZoomDuration, at: now)
    }

    /// ⌘+ / ⌘− (menu, keyboard): ×2 or ÷2 anchored at the playhead if it's visible, else the selected loop's centre if
    /// visible, else the centre; animated 0.2 s. Follow stays on (§4.5, §4.6).
    func zoomStep(in zoomsIn: Bool, playhead: TimeInterval, at now: TimeInterval) {
        guard viewport.duration > 0 else { return }
        var target = viewport
        target.zoom(by: zoomsIn ? 2 : 0.5, around: anchorX(playhead: playhead))
        animate(to: target, duration: Self.zoomStepDuration, at: now)
        announceRange(of: target)
    }

    /// Context menu Zoom In / Zoom Out at the clicked `time` (animated).
    func zoomStep(in zoomsIn: Bool, around time: TimeInterval) {
        guard viewport.duration > 0 else { return }
        var target = viewport
        target.zoom(by: zoomsIn ? 2 : 0.5, around: viewport.x(for: time))
        animate(to: target, duration: Self.zoomStepDuration, at: CACurrentMediaTime())
    }

    /// Zoom to Fit (animated).
    func zoomToFit() {
        animateZoom(toShow: nil, at: CACurrentMediaTime())
    }

    /// Zoom to Loop / Selection: `range` with a 10% margin (animated).
    func zoom(toShow range: ClosedRange<TimeInterval>) {
        animateZoom(toShow: range, at: CACurrentMediaTime())
    }

    /// ⌘0 / ⇧⌘0: fit, or the selected loop with a 10% margin; animated.
    func animateZoom(toShow range: ClosedRange<TimeInterval>?, at now: TimeInterval) {
        var target = viewport
        if let range { target.zoom(toShow: range, margin: 0.1) } else { target.zoomToFit() }
        animate(to: target, duration: Self.zoomStepDuration, at: now)
        announceRange(of: target)
    }

    /// Keyboard and menu zoom tell VoiceOver the new range: "Showing 0:30 to 0:45" (§6).
    private func announceRange(of target: WaveformViewport) {
        let text = String(localized: "Showing \(LoopText.time(target.startTime)) to \(LoopText.time(target.endTime))",
                          comment: "VoiceOver announcement after a zoom")
        AccessibilityNotification.Announcement(text).post()
    }

    private func anchorX(playhead: TimeInterval) -> Double {
        let visible = viewport.startTime...viewport.endTime
        if visible.contains(playhead) { return viewport.x(for: playhead) }
        if let id = content.selection, let section = playableSections.first(where: { $0.id == id }) {
            let centre = (section.start + section.end) / 2
            if visible.contains(centre) { return viewport.x(for: centre) }
        }
        return viewport.width / 2
    }

    /// Animates to `target` (instantly with Reduce Motion, §3.8).
    /// - Returns: `true` when it was applied at once (and already redrawn).
    @discardableResult
    func animate(to target: WaveformViewport, duration: TimeInterval, at now: TimeInterval) -> Bool {
        overscroll = 0
        springBack = nil
        if reduceMotion || duration <= 0 {
            animation = nil
            viewport = target
            viewportChanged()
            return true
        } else {
            animation = ViewportAnimation(from: viewport, to: target, start: now, duration: duration)
            onChange?(.motion)
            return false
        }
    }

    // MARK: Minimap

    /// Drags the minimap's visible-range rectangle so the view starts at `startTime` (§4.2).
    func scrollMinimap(toStartTime startTime: TimeInterval) {
        stopFollowing()
        animation = nil
        viewport.scroll(toStartTime: startTime)
        viewportChanged()
    }

    /// Resizes the visible range from the minimap: one edge moves to `time`, the other stays (a zoom).
    func resizeMinimap(movingEdge isStart: Bool, to time: TimeInterval) {
        guard viewport.duration > 0 else { return }
        stopFollowing()
        animation = nil
        let minimumSpan = viewport.width / viewport.maximumPointsPerSecond
        let range: ClosedRange<TimeInterval> = isStart
            ? min(time, viewport.endTime - minimumSpan)...viewport.endTime
            : viewport.startTime...max(time, viewport.startTime + minimumSpan)
        viewport.zoom(toShow: range, margin: 0)
        viewportChanged()
    }

    /// A click outside the minimap's rectangle centres the view there (animated).
    func centreMinimap(on time: TimeInterval, at now: TimeInterval) {
        stopFollowing()
        var target = viewport
        target.center(on: time)
        animate(to: target, duration: Self.pageDuration, at: now)
    }

    // MARK: Follow

    func stopFollowing() {
        guard isFollowing else { return }
        isFollowing = false
        onChange?(.follow)
    }

    /// The Follow button / Loops › Follow Playhead: page to the playhead and follow it again.
    func follow(playhead: TimeInterval, at now: TimeInterval) {
        if !isFollowing {
            isFollowing = true
            onChange?(.follow)
        }
        if let start = WaveformFollow.startTime(playhead: playhead, activeLoop: activeLoop, viewport: viewport) ?? pageStart(for: playhead) {
            var target = viewport
            target.scroll(toStartTime: start)
            animate(to: target, duration: Self.pageDuration, at: now)
        }
    }

    /// Where a page puts an off-screen playhead (at 10%), or `nil` if it's visible.
    private func pageStart(for playhead: TimeInterval) -> TimeInterval? {
        guard !(viewport.startTime...viewport.endTime).contains(playhead) else { return nil }
        return playhead - WaveformFollow.pagePosition * viewport.visibleDuration
    }

    /// Seconds until the playing playhead reaches Follow's paging mark (90% of the width), if it's ahead and
    /// Follow would page then (§4.6); `nil` otherwise.
    func timeUntilFollowPage(from playhead: TimeInterval) -> TimeInterval? {
        guard isFollowing, isPlaying, !viewport.isZoomedToFit, player.rate > 0, viewport.visibleDuration > 0 else { return nil }
        let mark = viewport.startTime + WaveformFollow.playheadRange.upperBound * viewport.visibleDuration
        guard playhead < mark else { return nil }
        return (mark - playhead) / Double(player.rate)
    }

    /// Whether the Follow button shows: Follow is off and either playing or the playhead is off-screen (§4.6).
    func showsFollowButton(playhead: TimeInterval) -> Bool {
        !isFollowing && !viewport.isZoomedToFit && (isPlaying || !(viewport.startTime...viewport.endTime).contains(playhead))
    }

    private var activeLoop: LoopSection? {
        guard let id = content.activeLoopID else { return nil }
        return content.loops?.sections.first { $0.id == id }
    }

    // MARK: Ticks

    /// Advances animations, the spring-back, autoscroll and Follow to host time `now`; `true` if the viewport changed.
    func advance(at now: TimeInterval, playhead: TimeInterval) -> Bool {
        let elapsed = lastTick.map { min(0.1, max(0, now - $0)) } ?? 0
        lastTick = now
        var changed = false
        if let animation {
            let (next, isDone) = animation.viewport(at: now)
            viewport = next
            if isDone { self.animation = nil }
            changed = true
        }
        if let springBack {
            let progress = min(1, (now - springBack.start) / Self.springBackDuration)
            overscroll = springBack.from * pow(1 - progress, 3)
            if progress >= 1 {
                overscroll = 0
                self.springBack = nil
            }
            changed = true
        }
        if autoscrollDepth != 0, let dragX, elapsed > 0 {
            stopFollowing()
            let before = viewport.startTime
            viewport.scroll(by: autoscrollDepth / Self.autoscrollZone * Self.autoscrollSpeed * viewport.width * elapsed)
            if viewport.startTime != before {
                gesture?.move(x: dragX, time: time(atLaneX: dragX))
                changed = true
                onChange?(.pointer)
            }
        }
        if isFollowing, isPlaying, animation == nil, gesture == nil,
           let start = WaveformFollow.startTime(playhead: playhead, activeLoop: activeLoop, viewport: viewport) {
            var target = viewport
            target.scroll(toStartTime: start)
            animate(to: target, duration: Self.pageDuration, at: now) // applied at once under Reduce Motion: redrawn there
        }
        if changed { viewportChanged() }
        return changed
    }

    /// How far into the autoscroll zone the dragging pointer is (negative: the left side), 0 outside it, capped at
    /// one zone width past the side.
    var autoscrollDepth: Double {
        guard let dragX, gesture?.isDragging == true, !viewport.isZoomedToFit else { return 0 }
        let zone = Self.autoscrollZone
        if dragX < zone { return -min(zone, zone - dragX) }
        if dragX > viewport.width - zone { return min(zone, dragX - (viewport.width - zone)) }
        return 0
    }

    func resetNavigation() {
        animation = nil
        overscroll = 0
        springBack = nil
        previousZoom = nil
        dragX = nil
        lastTick = nil
        if !isFollowing {
            isFollowing = true // on again for each new song (§4.6)
            onChange?(.follow)
        }
    }

    /// A loop selected in the list scrolls into view when zoomed in (v2-simple.md §1.3); Follow stops meanwhile.
    func revealSelection() {
        guard let id = content.selection, let section = playableSections.first(where: { $0.id == id }),
              section.end < viewport.startTime || section.start > viewport.endTime else { return }
        stopFollowing()
        var target = viewport
        target.center(on: (section.start + section.end) / 2)
        animate(to: target, duration: Self.pageDuration, at: CACurrentMediaTime())
    }
}
