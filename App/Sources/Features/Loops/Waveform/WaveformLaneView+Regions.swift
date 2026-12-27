import AppKit
import PlayerCore

/// Laying out the loops on the waveform lane (docs/design/loop-waveform-editor.md §3.5): pooled region layers, the
/// label form that fits, chip collisions, narrower loops on top, and a dragged loop drawn where the drag puts it.
extension WaveformLaneView {
    // MARK: Loops

    func layoutRegions() {
        let content = controller.content
        let viewport = controller.viewport
        let sections = content.loops?.sections ?? []
        let isEnabled = content.loops?.isEnabled == true
        let phase = controller.phase
        let height = bounds.height
        let preview = controller.dragPreview
        var visible: [(id: LoopSection.ID, appearance: WaveformRegionLayer.Appearance)] = []
        liveForms = phase?.liveRowIndex.flatMap { index in
            sections.indices.contains(index) ? WaveformLoopLabel.candidates(for: sections[index], at: index, phase: phase) : nil
        }
        for (index, section) in sections.enumerated() where !LoopText.isPastEnd(section, duration: viewport.duration) {
            // A loop being dragged draws where the drag puts it; nothing is written until release (§4.2).
            let range = preview.flatMap { $0.loopID == section.id ? $0.range : nil } ?? section.start...section.end
            let x0 = Self.timeInset + CGFloat(viewport.x(for: range.lowerBound))
            let x1 = Self.timeInset + CGFloat(viewport.x(for: range.upperBound))
            guard x1 >= 0, x0 <= bounds.width else { continue }
            let isActive = section.id == content.activeLoopID
            let band: LoopsStyle.Band = isEnabled ? (isActive ? .active : .other) : .off
            let candidates = WaveformLoopLabel.candidates(for: section, at: index, phase: phase)
            let left = max(x0, 0) + 3
            let available = Double(min(x1, bounds.width) - left - 3) - 6
            let label = WaveformLoopLabel.fitting(candidates, width: available) { WaveformPalette.width(of: $0, font: WaveformPalette.chipFont) }
            let isSelected = section.id == content.selection && controller.draft == nil
            visible.append((section.id, .init(x0: x0, x1: x1, band: band, isActive: isActive, isSelected: isSelected,
                                              selectedEdge: isSelected ? controller.selectedEdge : nil,
                                              label: label, labelOrigin: CGPoint(x: left, y: 3))))
        }
        resolveChipCollisions(&visible, laneHeight: height)

        // Narrower loops on top, matching hit-testing (§3.5, §4.3).
        let byWidth = visible.sorted { ($0.appearance.x1 - $0.appearance.x0) > ($1.appearance.x1 - $1.appearance.x0) }
        var unused = Set(regions.keys)
        for (rank, item) in byWidth.enumerated() {
            unused.remove(item.id)
            let region = regions[item.id] ?? {
                let region = WaveformRegionLayer()
                tintContainer.addSublayer(region.tint)
                regionContainer.addSublayer(region.layer)
                regions[item.id] = region
                return region
            }()
            region.layer.zPosition = CGFloat(rank)
            region.tint.zPosition = CGFloat(rank)
            region.apply(item.appearance, height: height, palette: palette, scale: scale)
        }
        for id in unused {
            if let region = regions.removeValue(forKey: id) {
                region.layer.removeFromSuperlayer()
                region.tint.removeFromSuperlayer()
            }
        }
    }

    /// A chip that would overlap the one before it moves to a second row when the lane is tall enough; otherwise the
    /// earlier chip is hidden (§3.5).
    private func resolveChipCollisions(_ items: inout [(id: LoopSection.ID, appearance: WaveformRegionLayer.Appearance)], laneHeight: CGFloat) {
        var rowEnds: [CGFloat] = [-.infinity, -.infinity]
        var lastOnRow: [Int?] = [nil, nil]
        let rows = laneHeight >= 48 ? 2 : 1
        for index in items.indices {
            guard let label = items[index].appearance.label else { continue }
            let x = items[index].appearance.labelOrigin.x
            let width = CGFloat(WaveformPalette.width(of: label, font: WaveformPalette.chipFont)) + 6
            if let row = (0..<rows).first(where: { x >= rowEnds[$0] + 2 }) {
                items[index].appearance.labelOrigin.y = 3 + CGFloat(row) * 16
                rowEnds[row] = x + width
                lastOnRow[row] = index
            } else {
                if let earlier = lastOnRow[rows - 1] { items[earlier].appearance.label = nil }
                items[index].appearance.labelOrigin.y = 3 + CGFloat(rows - 1) * 16
                rowEnds[rows - 1] = x + width
                lastOnRow[rows - 1] = index
            }
        }
    }
}
