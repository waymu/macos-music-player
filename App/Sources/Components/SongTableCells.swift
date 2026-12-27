import PlayerCore
import SwiftUI

/// A song's status (UI spec B4.1): the now-playing speaker, or a warning for a file that can't be played, saying why; nothing
/// otherwise. Shown in the "#" cell instead of the number, over the row's artwork, or in the title cell's leading
/// slot, so tables need no separate status column (UI polish #21, #30).
///
/// Cells take the player explicitly (table cells can be rendered where environment objects aren't
/// available) and each observes only the player state it shows, so track changes don't re-render the table.
struct SongStatusGlyph: View {
    let track: Track
    let player: PlayerController
    /// Drawn over the row's artwork: white on a dimmed cover, as the queue's rows do.
    var overArtwork = false
    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        if let symbol = Self.symbol(for: track, player: player) {
            let text = Self.text(for: track, player: player) ?? ""
            let image = Image(systemName: symbol).help(text)
            Group {
                if overArtwork {
                    ZStack {
                        Color.black.opacity(0.35)
                        image.font(.system(size: 11)).foregroundStyle(.white)
                    }
                    .clipShape(.rect(cornerRadius: 4))
                } else {
                    image.foregroundStyle(player.currentTrack?.id == track.id ? SongCellText.currentStyle(backgroundProminence) : AnyShapeStyle(.secondary))
                }
            }
            // Its own element, read as the status ("Playing", "Unreadable file"), as the old status column's cell was.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
        }
    }

    static func symbol(for track: Track, player: PlayerController) -> String? {
        if player.currentTrack?.id == track.id { return player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill" }
        return SongCellText.isBroken(track, player: player) ? "exclamationmark.triangle.fill" : nil
    }

    /// What the status says (help tag, VoiceOver): "Playing", "Paused", or why the file can't be played (Android,
    /// deep pass SO-5, SO-15); `nil` for an ordinary row.
    static func text(for track: Track, player: PlayerController) -> String? {
        if player.currentTrack?.id == track.id { return player.isPlaying ? String(localized: "Playing") : String(localized: "Paused") }
        return problem(track, player: player)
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

/// The "#" column: the track or playlist position, or the song's status in its place (as Music.app's album pages do).
struct SongNumberCell: View {
    let number: Int?
    let track: Track
    let player: PlayerController

    var body: some View {
        if SongStatusGlyph.symbol(for: track, player: player) != nil {
            SongStatusGlyph(track: track, player: player)
        } else {
            SongCellText(text: number.map(String.init) ?? "", track: track, player: player, secondary: true, monospaced: true)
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
    /// Shows the song's status: over the artwork, or else in a leading slot. Off where the "#" column shows it.
    var showsStatus = true
    let player: PlayerController
    let playlists: PlaylistsModel
    @Environment(\.backgroundProminence) private var backgroundProminence

    private var title: String { showsFileName ? track.fileName : track.displayTitle }

    var body: some View {
        let isFavorite = playlists.favoriteTrackIDs.contains(track.id)
        HStack(spacing: 6) {
            if showsArtwork {
                ArtworkView(track: track, size: 24)
            } else if showsStatus {
                Color.clear.frame(width: 16, height: 16) // the status's slot, so titles line up
            }
            Text(title).lineLimit(1)
            if isFavorite { FavoriteMark(isCurrent: player.currentTrack?.id == track.id) }
        }
        .foregroundStyle(style)
        // The whole cell is the title's element, as before the status column went: drag and drop target a row's
        // edges through it (CoveragePlaylistsTests' reorder drops on its top edge).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isFavorite ? String(localized: "\(title), Favorite") : title)
        // The status glyph goes over the artwork or the slot, outside the title's element, so it's an element of its
        // own, labelled with the reason ("Unreadable file"), as the old status column's cell was.
        .overlay(alignment: .leading) {
            if showsStatus {
                SongStatusGlyph(track: track, player: player, overArtwork: showsArtwork)
                    .frame(width: showsArtwork ? 24 : 16, height: showsArtwork ? 24 : 16)
            }
        }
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
