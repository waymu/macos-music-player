import PlayerCore
import SwiftUI

/// Status column: now-playing indicator, or a warning for missing/unplayable files saying why (UI spec B4.1; Android,
/// deep pass SO-5, SO-15).
///
/// Cells take the player explicitly (table cells can be rendered where environment objects aren't
/// available) and each observes only the player state it shows, so track changes don't re-render the table.
struct SongStatusCell: View {
    let track: Track
    let player: PlayerController
    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        if player.currentTrack?.id == track.id {
            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                .foregroundStyle(SongCellText.currentStyle(backgroundProminence))
                .accessibilityLabel(player.isPlaying ? Text("Playing") : Text("Paused"))
        } else if let problem = Self.problem(track, player: player) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.secondary)
                .help(problem)
                .accessibilityLabel(problem)
        }
    }

    /// Why the song can't be played, if it can't.
    static func problem(_ track: Track, player: PlayerController) -> String? {
        if track.isMissing { return String(localized: "File not found") }
        return switch player.fileErrors[track.id] {
        case .unreadable: String(localized: "Unreadable file")
        case .unsupportedFormat: String(localized: "Unsupported format")
        case .playbackFailed: String(localized: "Unknown playback error")
        case nil: nil
        }
    }
}

/// Title column: optional artwork plus the title (or file name), and a heart after it for a favorite (Android's ★,
/// in the player bar's symbol); accent-coloured while playing. Like the player, the favorites are passed in and
/// observed here, so a like re-renders cells, not the table.
struct SongTitleCell: View {
    let track: Track
    var showsArtwork: Bool
    var showsFileName: Bool
    let player: PlayerController
    let playlists: PlaylistsModel
    @Environment(\.backgroundProminence) private var backgroundProminence

    private var title: String { showsFileName ? track.fileName : track.displayTitle }

    var body: some View {
        let isFavorite = playlists.favoriteTrackIDs.contains(track.id)
        HStack(spacing: 6) {
            if showsArtwork { ArtworkView(track: track, size: 24) }
            Text(title).lineLimit(1)
            if isFavorite { FavoriteMark(isCurrent: player.currentTrack?.id == track.id) }
        }
        .foregroundStyle(style)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isFavorite ? String(localized: "\(title), Favorite") : title)
    }

    private var style: AnyShapeStyle {
        if player.currentTrack?.id == track.id { return SongCellText.currentStyle(backgroundProminence) }
        return SongCellText.isBroken(track, player: player) ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary)
    }
}

/// The heart after a favorite song's title in lists, read as "Favorite"; accent on the current song's row, like its
/// title.
struct FavoriteMark: View {
    var isCurrent = false
    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.caption)
            .foregroundStyle(isCurrent ? SongCellText.currentStyle(backgroundProminence) : AnyShapeStyle(.secondary))
            .help("Favorite")
            .accessibilityLabel("Favorite")
    }
}

/// A plain text cell, dimmed for missing/unplayable files.
struct SongCellText: View {
    let text: String
    let track: Track
    let player: PlayerController
    var secondary = false
    var monospaced = false

    var body: some View {
        Text(text)
            .lineLimit(1)
            .monospacedDigit(monospaced)
            .foregroundStyle(SongCellText.isBroken(track, player: player) ? AnyShapeStyle(.tertiary) : secondary ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
    }

    /// The current song's accent, except on a selected row (`.increased` prominence): there the accent is the
    /// background, so the cell uses the selection's own text color (UI polish #22).
    static func currentStyle(_ prominence: BackgroundProminence) -> AnyShapeStyle {
        prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint)
    }

    static func isBroken(_ track: Track, player: PlayerController) -> Bool {
        track.isMissing || player.fileErrors[track.id] != nil
    }
}

private extension View {
    @ViewBuilder
    func monospacedDigit(_ enabled: Bool) -> some View {
        if enabled { monospacedDigit() } else { self }
    }
}
