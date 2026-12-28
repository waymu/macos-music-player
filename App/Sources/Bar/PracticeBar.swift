import PlayerCore
import SwiftUI

/// The practice bar's measures and shared state (docs/design/v2-simple.md §1.4). The bar itself is AppKit
/// (``PracticeBarController``); its loop rows are still SwiftUI (``BarLoopsSection``) until they move to AppKit too.
enum PracticeBar {
    static let dividerHeight: CGFloat = 7
    static let titleHeight: CGFloat = 22
    static let transportHeight: CGFloat = 6 + 36 + 6
    /// The Loops row above the loop list.
    static let loopsRowHeight: CGFloat = 34
    /// The bar with no file: a line and one row.
    static let emptyHeight: CGFloat = 1 + 8 + 36 + 8
    /// The bar without its loop list: divider, title line, playback row, waveform and the Loops row.
    static let fixedHeight: CGFloat = dividerHeight + titleHeight + transportHeight + WaveformStripView.height + loopsRowHeight
    /// Three track-list rows with the list's insets.
    private static let trackListMinimum: CGFloat = 3 * 32 + 24
    /// Where the divider's height is remembered (0: fit the loops).
    static let listHeightKey = "practiceBar.listHeight"

    /// The loop list's height: the one being dragged or set with the divider (`custom`, 0 for none), else the one that
    /// fits `count` loops; never more than the window leaves after the track list's three rows.
    static func loopListHeight(count: Int, custom: Double, dragged: CGFloat?, windowHeight: CGFloat) -> CGFloat {
        clamped(dragged ?? (custom > 0 ? CGFloat(custom) : PracticeBarLoops.fittedListHeight(count: count)), windowHeight: windowHeight)
    }

    static func clamped(_ height: CGFloat, windowHeight: CGFloat) -> CGFloat {
        let room = windowHeight - fixedHeight - trackListMinimum
        return min(max(height, PracticeBarLoops.rowHeight), max(PracticeBarLoops.rowHeight, room))
    }
}

/// The playback slider's rules (§1.4, §5): what VoiceOver reads, the 5 s steps, and a value that moves by whole points.
enum PlaybackPosition {
    /// The step of the arrow keys and VoiceOver.
    static let step: TimeInterval = 5

    /// `elapsed` rounded to the slider's points, so it changes (and redraws) only when it moves by a point.
    static func sliderValue(_ elapsed: TimeInterval, of duration: TimeInterval, width: CGFloat) -> TimeInterval {
        guard width > 0, duration > 0 else { return elapsed }
        let perPoint = duration / Double(width)
        return min((elapsed / perPoint).rounded() * perPoint, duration)
    }

    /// The place `delta` seconds from `time`, within the file.
    static func stepped(from time: TimeInterval, by delta: TimeInterval, duration: TimeInterval) -> TimeInterval {
        min(max(0, time + delta), max(0, duration))
    }

    /// "0:42 of 2:10" (VoiceOver, §5).
    static func spokenPosition(_ elapsed: TimeInterval, of duration: TimeInterval) -> String {
        String(localized: "\(Formatting.duration(elapsed)) of \(Formatting.duration(duration))", comment: "VoiceOver: playback position")
    }
}

/// The bar's loop rows in their hosting view: the Loops row and the loop list, for the current file. The list
/// follows a file change a frame later (``ShownFile``).
struct BarLoopsSection: View {
    let layout: BarLayout
    let room: BarRoom
    @Environment(PlayerController.self) private var player
    @State private var shown = ShownFile()

    var body: some View {
        Group {
            if let track = player.currentTrack {
                PracticeBarLoops(track: shown.track ?? track, duration: shown.track == nil ? player.duration : shown.duration,
                                 layout: layout, room: room)
            } else {
                Color.clear
            }
        }
        // The bar sets the slot's height for the current file; in the frame before the list follows, it may differ.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: player.currentTrack, initial: true) { shown.follow(player) }
    }
}

/// The file the loop list shows: the current one, a frame after it changes. A file change's update is split in two,
/// each with its own frame (the rest of the bar, then the loop list), instead of one long one (§8).
@MainActor
@Observable
final class ShownFile {
    private(set) var track: Track?
    private(set) var duration: TimeInterval = 0

    /// After this pass's update has been drawn (``AfterFrame``).
    func follow(_ player: PlayerController) {
        AfterFrame.run { [weak self, weak player] in
            guard let self, let player else { return }
            if self.track != player.currentTrack { self.track = player.currentTrack }
            if self.duration != player.duration { self.duration = player.duration }
        }
    }
}

/// The loop list's height set with the divider: while it's dragged, and the one stored when a drag ends.
@MainActor
@Observable
final class BarLayout {
    var draggedHeight: CGFloat?
    /// The height set with the divider; 0 fits the loops (remembered; double-click the divider to fit).
    var customHeight: Double {
        didSet { defaults.set(customHeight, forKey: PracticeBar.listHeightKey) }
    }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        customHeight = defaults.double(forKey: PracticeBar.listHeightKey)
    }

    /// The loop list's height for `count` loops in a window `windowHeight` high.
    func listHeight(count: Int, windowHeight: CGFloat) -> CGFloat {
        PracticeBar.loopListHeight(count: count, custom: customHeight, dragged: draggedHeight, windowHeight: windowHeight)
    }
}

/// Between the bar and the window's layout: the window's content height, set by the layout when it changes (a
/// resize, never per action), so the loop list keeps the track list's three rows; and the bar's height, set by the bar
/// when it changes, which the layout gives the bar's view.
@Observable
final class BarRoom {
    var windowHeight: CGFloat = 640
    var barHeight: CGFloat = PracticeBar.emptyHeight
}
