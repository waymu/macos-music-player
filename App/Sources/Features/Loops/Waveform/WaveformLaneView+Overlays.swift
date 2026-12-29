import AppKit
import PlayerCore

/// The waveform lane's overlays: the loop being dragged out, the rubber band's offset and the Follow button.
extension WaveformLaneView {
    // MARK: A new loop being dragged out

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

    // MARK: The drag's time chip

    /// The chip under the pointer while a loop is dragged: the edge's time, or the part and its length (§2.2). One layer,
    /// moved and given an image of its text (``ChipText``): nothing else is laid out or drawn for it.
    func drawDragChip() {
        guard let text = controller.dragChipText, let x = controller.dragX else {
            dragChip.isHidden = true
            return
        }
        let width = CGFloat(WaveformPalette.width(of: text, font: WaveformPalette.chipFont)) + 8
        let height = WaveformRegionLayer.chipHeight
        let left = min(max(Self.timeInset + CGFloat(x) - width / 2, 2), max(2, bounds.width - width - 2))
        dragChip.contentsScale = scale
        dragChip.backgroundColor = palette.chipBackground
        dragChip.frame = CGRect(x: left, y: bounds.height - height - 3, width: width, height: height)
        dragChip.contents = ChipText.image(text, color: palette.label, size: dragChip.bounds.size, scale: scale)
        dragChip.isHidden = false
    }

    // MARK: Rubber band and Follow

    /// Shifts the content by the rubber band's offset; the viewport itself stays clamped.
    func applyRubberBand() {
        let transform = CATransform3DMakeTranslation(-CGFloat(controller.rubberBandOffset), 0, 0)
        for sublayer in [tintContainer, regionContainer, envelope, draftLayer, draftHandles, placeholderLine, shimmerClip, pending, playhead] {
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
