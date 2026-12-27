import AppKit
import PlayerCore

/// The waveform lane's overlays (docs/design/loop-waveform-editor.md §3.5, §4.1, §4.6): the draft with its inline Add
/// Loop button, the ruler scrub's ghost playhead, the rubber band's offset and the Follow button.
extension WaveformLaneView {
    // MARK: A new loop being dragged out, and the ghost playhead

    /// The new loop being dragged out, with its dashed outline and handles; red under half a second (too short).
    func drawDraft() {
        let viewport = controller.viewport
        guard let draft = controller.newLoopPreview, viewport.duration > 0 else {
            draftLayer.isHidden = true
            draftHandles.isHidden = true
            return
        }
        let x0 = Self.timeInset + CGFloat(viewport.x(for: draft.lowerBound))
        let x1 = Self.timeInset + CGFloat(viewport.x(for: draft.upperBound))
        let rect = CGRect(x: x0, y: 0.5, width: max(1, x1 - x0), height: bounds.height - 1)
        let isTooShort = draft.upperBound - draft.lowerBound < LoopSection.minimumLength
        draftLayer.isHidden = false
        draftLayer.path = CGPath(rect: rect, transform: nil)
        draftLayer.fillColor = palette.fill(.pending)
        draftLayer.strokeColor = isTooShort ? NSColor.systemRed.cgColor : palette.accent
        let handles = CGMutablePath()
        for x in [x0, x1] {
            handles.addRoundedRect(in: CGRect(x: x - 3, y: 0, width: 6, height: bounds.height), cornerWidth: 3, cornerHeight: 3)
        }
        draftHandles.isHidden = false
        draftHandles.path = handles
    }

    /// Shows the ruler scrub's ghost playhead at `time` (`nil` hides it).
    func showGhostPlayhead(at time: TimeInterval?) {
        guard let time else {
            ghostPlayhead.isHidden = true
            return
        }
        let x = Self.timeInset + CGFloat(controller.viewport.x(for: time))
        ghostPlayhead.isHidden = false
        ghostPlayhead.frame = CGRect(x: (x - 1).rounded(toScale: scale), y: 0, width: 2, height: bounds.height)
    }

    // MARK: Rubber band and Follow

    /// Shifts the content by the rubber band's offset; the viewport itself stays clamped (§4.1).
    func applyRubberBand() {
        let transform = CATransform3DMakeTranslation(-CGFloat(controller.rubberBandOffset), 0, 0)
        for sublayer in [tintContainer, regionContainer, envelope, draftLayer, draftHandles, placeholderLine, shimmerClip, pending, playhead,
                         ghostPlayhead] {
            sublayer.transform = transform
        }
    }

    func showFollowButton(_ isShown: Bool) {
        guard followButton.isHidden == isShown else { return }
        followButton.isHidden = !isShown
        if isShown {
            followButton.sizeToFit()
            let size = followButton.frame.size
            followButton.frame = CGRect(x: bounds.width - size.width - 4, y: 3, width: size.width, height: size.height)
        }
    }

    @objc func followClicked(_ sender: Any?) {
        let now = CACurrentMediaTime()
        controller.follow(playhead: controller.playheadTime(at: now), at: now)
    }
}
