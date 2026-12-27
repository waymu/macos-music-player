import PlayerCore
import SwiftUI

/// Editable copy of a song's tags (Get Info, the download review step).
struct TagDraft: Equatable {
    var title = ""
    var artist = ""
    var album = ""
    var albumArtist = ""
    /// Comma-separated genres ("Rock, Indie").
    var genres = ""
    var year = ""
    var trackNumber = ""
    var discNumber = ""
    var comment = ""
    var lyrics = ""
    var artwork: Data?
    /// The file name without its extension (renaming happens in Get Info's File tab, not through `edit`).
    var fileName = ""

    init() {}

    init(track: Track, lyrics: String?, artwork: Data?) {
        let m = track.metadata
        title = m.title ?? ""
        artist = m.artist ?? ""
        album = m.album ?? ""
        albumArtist = m.albumArtist ?? ""
        genres = m.genres.joined(separator: ", ")
        year = m.year.map(String.init) ?? ""
        trackNumber = m.trackNumber.map(String.init) ?? ""
        discNumber = m.discNumber.map(String.init) ?? ""
        comment = m.comment ?? ""
        self.lyrics = lyrics ?? ""
        self.artwork = artwork
        fileName = track.fileNameWithoutExtension
    }

    /// The changes from `original`, field by field; empty text removes a field.
    func edit(comparedTo original: TagDraft) -> TagEdit {
        var edit = TagEdit()
        if title != original.title { edit.title = .some(Self.text(title)) }
        if artist != original.artist { edit.artist = .some(Self.text(artist)) }
        if album != original.album { edit.album = .some(Self.text(album)) }
        if albumArtist != original.albumArtist { edit.albumArtist = .some(Self.text(albumArtist)) }
        if genres != original.genres { edit.genres = genreList }
        if year != original.year { edit.year = .some(Int(year)) }
        if trackNumber != original.trackNumber { edit.trackNumber = .some(Int(trackNumber)) }
        if discNumber != original.discNumber { edit.discNumber = .some(Int(discNumber)) }
        if comment != original.comment { edit.comment = .some(Self.text(comment)) }
        if lyrics != original.lyrics { edit.lyrics = .some(lyrics.isEmpty ? nil : lyrics) }
        if artwork != original.artwork { edit.artwork = artwork.map { .replace($0) } ?? .remove }
        return edit
    }

    var genreList: [String] {
        genres.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Trimmed text, `nil` when empty.
    static func text(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// The tag fields of Get Info's Details tab, shared with the download review step so both look and behave the same.
/// Place inside a `Form` with `.formStyle(.columns)`.
struct TagFields: View {
    @Binding var draft: TagDraft
    var placeholderTitle = ""
    var showsComment = false
    var showsTrackNumbers = true
    /// Completes artist and album names from this library when set (parity T-3). Suggestion popups are hosted
    /// separately, so they get plain values.
    var index: LibraryIndex?

    var body: some View {
        TextField("Title", text: $draft.title, prompt: Text(placeholderTitle)).accessibilityIdentifier("tag.title")
        TextField("Artist", text: $draft.artist)
            .textInputSuggestions(artists(matching: draft.artist), id: \.self) { Text($0).textInputCompletion($0) }
            .accessibilityIdentifier("tag.artist")
        TextField("Album", text: $draft.album)
            .textInputSuggestions(albums(matching: draft.album), id: \.self) { Text($0).textInputCompletion($0) }
            .accessibilityIdentifier("tag.album")
        TextField("Album Artist", text: $draft.albumArtist)
            .textInputSuggestions(artists(matching: draft.albumArtist), id: \.self) { Text($0).textInputCompletion($0) }
            .accessibilityIdentifier("tag.albumArtist")
        TextField("Genre", text: $draft.genres, prompt: Text("Rock, Indie")).accessibilityIdentifier("tag.genre")
        LabeledContent("Year") {
            HStack {
                TextField("Year", text: digits($draft.year)).labelsHidden().frame(width: 56).accessibilityIdentifier("tag.year")
                if showsTrackNumbers {
                    Text("Track")
                    TextField("Track", text: digits($draft.trackNumber)).labelsHidden().frame(width: 56)
                    Text("Disc")
                    TextField("Disc", text: digits($draft.discNumber)).labelsHidden().frame(width: 56)
                }
                Spacer()
            }
        }
        if showsComment {
            LabeledContent("Comment") {
                TextEditor(text: $draft.comment)
                    .font(.body)
                    .editableTextArea()
                    .frame(height: 54)
            }
        }
    }

    private func artists(matching text: String) -> [String] {
        index.map { EditAlbumInfoSheet.artistSuggestions(for: text, in: $0) } ?? []
    }

    private func albums(matching text: String) -> [String] {
        index.map { EditAlbumInfoSheet.albumSuggestions(for: text, in: $0) } ?? []
    }

    private func digits(_ binding: Binding<String>) -> Binding<String> {
        Binding(get: { binding.wrappedValue }, set: { binding.wrappedValue = String($0.filter(\.isNumber).prefix(4)) })
    }
}

extension View {
    /// A multi-line text editor that looks editable like a text field: the text background and a hairline border.
    /// Without them it was the sheet's own color with no edge, invisible in light and dark (UI polish #40, #53).
    func editableTextArea() -> some View {
        scrollContentBackground(.hidden)
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
    }
}
