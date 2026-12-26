import PlayerCore
import SwiftUI

/// Album detail (UI spec B4.4): header with artwork, then the songs in album order, by disc.
struct AlbumDetailView: View {
    let artist: String?
    let name: String
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator
    @State private var selection: Set<SongTableRow.ID> = []
    @State private var scrollRequest: ScrollRequest?

    var body: some View {
        let index = library.index
        if let album = index.album(Album.ID(artist: artist, name: name)) {
            let rows = index.tracks(album.trackIDs).map { SongTableRow(track: $0, number: $0.metadata.trackNumber) }
            VStack(spacing: 0) {
                DetailHeader(
                    title: album.name, subtitle: Formatting.artistName(album.artist),
                    subtitleLine: Formatting.songsSummary(count: album.trackCount, duration: album.duration),
                    play: { app.play(album.trackIDs, startingAt: 0) }, shuffle: { app.shuffle(album.trackIDs) }
                ) {
                    ArtworkView(track: album.artworkTrackID.flatMap(index.track), size: 180, cornerRadius: 8)
                        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                } extra: {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { app.playNext(album.trackIDs) }
                        Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { app.addToQueue(album.trackIDs) }
                        AddToPlaylistMenu(trackIDs: album.trackIDs)
                        Divider()
                        Button("Edit Album Info…", systemImage: "pencil") {}
                            .disabled(true) // P1
                    }
                    .labelStyle(.iconOnly)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                SongTable(
                    rows: rows, selection: $selection,
                    columns: album.hasMultipleArtists ? [.number, .status, .title, .artist, .time] : [.number, .status, .title, .time],
                    viewID: "album", sectionsByDisc: true,
                    onPlay: { rows, start in app.play(rows.map(\.track.id), startingAt: start, from: .albums) },
                    scrollRequest: scrollRequest
                )
            }
            .navigationTitle(album.name)
            .navigationSubtitle(Formatting.artistName(album.artist))
            .onChange(of: navigator.revealRequest, initial: true) { _, request in
                guard let id = RevealTracker.claim(request, if: { album.trackIDs.contains($0) }) else { return }
                selection = [id]
                scrollRequest = ScrollRequest(rowID: id)
            }
        } else {
            ContentUnavailableView("Album Not Found", systemImage: "square.stack", description: Text("It’s no longer in your library."))
        }
    }
}
