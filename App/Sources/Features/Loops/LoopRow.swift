import PlayerCore
import SwiftUI

/// One loop in the Loops list (spec §5.2), with its editor in place when selected (§5.3).
///
/// Row content never reads observable objects from the environment (List cells can render without
/// them); everything comes in through the properties, the player through `target.actions.player`.
struct LoopRow: View {
    let section: LoopSection
    /// Position in the list (0-based), for accessibility identifiers.
    let index: Int
    /// "Chorus" or "Loop N".
    let name: String
    /// "Loop N", the name field's text while the loop has no name.
    let defaultName: String
    /// Index in time order (what playback uses), for the live status line.
    let playbackIndex: Int
    let isSelected: Bool
    /// The playing loop.
    let isActive: Bool
    /// Shows live text (the playing loop, or the next one during the pause before it).
    let isLive: Bool
    let target: LoopEditTarget
    let focus: FocusState<LoopField?>.Binding
    let rename: () -> Void

    private var isPastEnd: Bool { LoopText.isPastEnd(section, duration: target.duration) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                leadingButton
                info
            }
            if isSelected {
                LoopEditorView(section: section, target: target, focus: focus)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.top, 6)
                    .padding(.bottom, 4)
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    // MARK: Parts

    @ViewBuilder
    private var leadingButton: some View {
        if isPastEnd {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.yellow)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        } else {
            Button { target.actions.play(section.id) } label: {
                Group {
                    if isActive {
                        PlayingLoopGlyph(player: target.actions.player)
                    } else {
                        Image(systemName: "play.fill")
                    }
                }
                .font(.system(size: 11))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Play this loop")
            .accessibilityLabel("Play this loop")
            .accessibilityIdentifier("loops.row.\(index).play")
        }
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isSelected {
                    LoopNameField(section: section, defaultName: defaultName, target: target, focus: focus)
                } else {
                    Text(name)
                        .fontWeight(isActive ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                Text(LoopText.range(section))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if !isSelected || isLive {
                detailLine
                    .padding(.trailing, isActive ? 26 : 0)
            }
        }
        .foregroundStyle(isPastEnd ? HierarchicalShapeStyle.tertiary : .primary)
        .frame(minHeight: 36, alignment: .top)
        .accessibilityElement(children: isSelected ? .contain : .ignore)
        .accessibilityLabel(LoopText.spokenRow(name: name, section: section))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text("Play")) { target.actions.play(section.id) }
        .accessibilityAction(named: Text("Rename"), rename)
        .accessibilityAction(named: Text("Delete")) { target.actions.delete(section.id) }
        .accessibilityIdentifier("loops.row.\(index)")
        .overlay(alignment: .bottomTrailing) {
            if isActive {
                Button { target.actions.player.nextLoopSection() } label: {
                    // `Color.secondary`, not `.secondary`: the hierarchical style dims a borderless label twice (ui-polish #51).
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Next loop (⇧⌘→)")
                .accessibilityLabel("Next loop")
            }
        }
    }

    @ViewBuilder
    private var detailLine: some View {
        Group {
            if isPastEnd {
                Text("Past the end of the song")
            } else if isLive {
                LoopRowLiveLine(player: target.actions.player, playbackIndex: playbackIndex, fallback: LoopText.summary(section))
            } else {
                Text(LoopText.summary(section))
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// `speaker.wave.2.fill` while playing, `speaker.fill` while paused, in accent (spec §5.2, B4.1).
/// (List rows don't read observable objects from the environment; the player is passed in.)
private struct PlayingLoopGlyph: View {
    let player: PlayerController

    var body: some View {
        Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
            .foregroundStyle(.tint)
    }
}

/// Line 2 of a live row: "Playing 2 of 5", "Again in 2 sec", "Starts in 3 sec" (spec §7).
/// The only row content that reads the clock; it stops polling while paused.
private struct LoopRowLiveLine: View {
    let player: PlayerController
    let playbackIndex: Int
    let fallback: String

    var body: some View {
        TimelineView(.playback(every: 0.5, paused: !player.isPlaying)) { _ in
            let _ = player.seekRevision
            let phase = LoopPhase(state: player.loopState, status: player.loopStatus, loops: player.currentLoops, repeatMode: player.repeatMode)
            Text(phase?.rowLine(forRowAt: playbackIndex) ?? fallback)
                .monospacedDigit()
        }
    }
}
