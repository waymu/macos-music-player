import PlayerCore
import SwiftUI

/// What a finished batch edit renamed, so the presenting view can follow it (e.g. re-select the artist).
enum TagEditResult: Hashable {
    case album(Album.ID)
    case artist(String)
    case genre(String)
}

extension View {
    /// Presents the batch tag edit sheets (UI spec B13) for `request`, and lets menus inside request them via
    /// `\.requestTagEdit`. `onComplete` gets the new identity after a rename.
    func tagEditing(_ request: Binding<TagEditRequest?>, onComplete: ((TagEditResult) -> Void)? = nil) -> some View {
        modifier(TagEditing(request: request, onComplete: onComplete))
    }
}

private struct TagEditing: ViewModifier {
    @Binding var request: TagEditRequest?
    let onComplete: ((TagEditResult) -> Void)?
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .environment(\.requestTagEdit, TagEditAction(perform: { request = $0 }, isAvailable: true))
            .sheet(item: $request) { request in
                sheet(for: request).menuEnvironment(app)
            }
    }

    @ViewBuilder
    private func sheet(for request: TagEditRequest) -> some View {
        let index = app.library.index
        switch request {
        case .album(let id):
            if let album = index.album(id) {
                EditAlbumInfoSheet(album: album) { onComplete?(.album($0)) }
            } else {
                unavailable
            }
        case .artist(let name):
            if let artist = index.artist(named: name) {
                RenameSheet(kind: .artist, original: name, existing: index.artists.map(\.name)) { newName in
                    BatchTagEdit.artistChanges(tracks: BatchTagEdit.artistTracks(artist, in: index), from: name, to: newName)
                } onRenamed: { onComplete?(.artist($0)) }
            } else {
                unavailable
            }
        case .genre(let name):
            if let genre = index.genre(named: name) {
                RenameSheet(kind: .genre, original: name, existing: index.genres.map(\.name)) { newName in
                    BatchTagEdit.genreChanges(tracks: index.tracks(genre.trackIDs), from: name, to: newName)
                } onRenamed: { onComplete?(.genre($0)) }
            } else {
                unavailable
            }
        }
    }

    private var unavailable: some View {
        ContentUnavailableView("No Longer in Your Library", systemImage: "music.note")
            .frame(width: 340, height: 200)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { request = nil } } }
    }
}

/// Edit Album Info… (B13): album name and album artist for every song on the album.
struct EditAlbumInfoSheet: View {
    let album: Album
    let onSaved: (Album.ID) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var albumArtist: String
    @State private var year = ""
    @State private var originalYear = ""
    @State private var editor = BatchTagEditor()
    @State private var summary: BatchSummary?

    init(album: Album, onSaved: @escaping (Album.ID) -> Void) {
        self.album = album
        self.onSaved = onSaved
        _name = State(initialValue: album.name)
        _albumArtist = State(initialValue: album.artist ?? "")
    }

    private var canSave: Bool {
        !BatchTagEdit.trimmed(name).isEmpty
            && (BatchTagEdit.trimmed(name) != album.name || BatchTagEdit.trimmed(albumArtist) != (album.artist ?? "") || year != originalYear)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Album Info").font(.headline)
            Form {
                TextField("Album", text: $name)
                // Suggestion popups are hosted separately: give them plain values, no environment reads.
                let suggestions = Self.artistSuggestions(for: albumArtist, in: app.library.index)
                TextField("Album Artist", text: $albumArtist)
                    .textInputSuggestions(suggestions, id: \.self) { Text($0).textInputCompletion($0) }
                TextField("Year", text: Binding(get: { year }, set: { year = String($0.filter(\.isNumber).prefix(4)) }))
            }
            .disabled(editor.isRunning)
            BatchEditFooter(editor: editor, actionTitle: "Save", canSubmit: canSave, cancel: { dismiss() }, submit: save)
        }
        .padding(20)
        .frame(width: 380)
        .interactiveDismissDisabled(editor.isRunning)
        .batchSummaryAlert($summary) { dismiss() }
        .onAppear {
            originalYear = BatchTagEdit.commonYear(app.library.index.tracks(album.trackIDs))
            year = originalYear
        }
    }

    /// Library artists matching the typed text (up to 8).
    static func artistSuggestions(for text: String, in index: LibraryIndex) -> [String] {
        let query = SearchQuery(text)
        guard !query.isEmpty else { return [] }
        return index.searchArtists(query).prefix(8).map(\.name).filter { $0 != text }
    }

    /// Library album names matching the typed text (up to 8, each name once: albums are per album artist).
    static func albumSuggestions(for text: String, in index: LibraryIndex) -> [String] {
        let query = SearchQuery(text)
        guard !query.isEmpty else { return [] }
        var seen = Set<String>()
        return Array(index.searchAlbums(query).map(\.name).filter { $0 != text && seen.insert($0).inserted }.prefix(8))
    }

    private func save() {
        let index = app.library.index
        let changes = BatchTagEdit.albumChanges(tracks: index.tracks(album.trackIDs), originalArtist: album.artist, name: name,
                                                albumArtist: albumArtist, year: year == originalYear ? nil : year)
        let newArtist = BatchTagEdit.trimmed(albumArtist)
        let newID = Album.ID(artist: newArtist.isEmpty ? album.artist : newArtist, name: BatchTagEdit.trimmed(name))
        Task {
            let outcome = await editor.run(changes, app: app)
            if outcome.updated > 0 { onSaved(newID) }
            summary = BatchSummary(outcome)
            if summary == nil { dismiss() }
        }
    }
}

/// Rename Artist… / Rename Genre… (B13).
struct RenameSheet: View {
    let kind: BatchTagEdit.NameKind
    let original: String
    let existing: [String]
    let plan: (String) -> [BatchTagEdit.Change]
    let onRenamed: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var editor = BatchTagEditor()
    @State private var summary: BatchSummary?

    init(
        kind: BatchTagEdit.NameKind, original: String, existing: [String],
        plan: @escaping (String) -> [BatchTagEdit.Change], onRenamed: @escaping (String) -> Void
    ) {
        self.kind = kind
        self.original = original
        self.existing = existing
        self.plan = plan
        self.onRenamed = onRenamed
        _name = State(initialValue: original)
    }

    private var error: String? {
        BatchTagEdit.nameError(kind, original: original, proposed: name, existing: existing)
    }

    private var mergeTarget: String? {
        BatchTagEdit.mergeTarget(original: original, proposed: name, existing: existing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(kind == .artist ? "Rename Artist" : "Rename Genre").font(.headline)
            TextField(kind == .artist ? "Artist" : "Genre", text: $name)
                .labelsHidden()
                .disabled(editor.isRunning)
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            } else if let mergeTarget {
                Text("Songs will be combined with “\(mergeTarget)”.").font(.callout).foregroundStyle(.secondary)
            }
            BatchEditFooter(
                editor: editor, actionTitle: mergeTarget == nil ? "Rename" : "Merge",
                canSubmit: error == nil && BatchTagEdit.canRename(original: original, proposed: name),
                cancel: { dismiss() }, submit: rename
            )
        }
        .padding(20)
        .frame(width: 340)
        .interactiveDismissDisabled(editor.isRunning)
        .batchSummaryAlert($summary) { dismiss() }
    }

    private func rename() {
        let newName = mergeTarget ?? BatchTagEdit.trimmed(name)
        let changes = plan(newName)
        Task {
            let outcome = await editor.run(changes, app: app)
            if outcome.updated > 0 { onRenamed(newName) }
            summary = BatchSummary(outcome)
            if summary == nil { dismiss() }
        }
    }
}

/// Cancel / action buttons, replaced by determinate progress while the batch runs.
private struct BatchEditFooter: View {
    let editor: BatchTagEditor
    let actionTitle: LocalizedStringKey
    let canSubmit: Bool
    let cancel: () -> Void
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if editor.isRunning {
                ProgressView(value: Double(editor.completed), total: Double(max(editor.total, 1))) {
                    Text("Updating ^[\(editor.total) song](inflect: true)…").font(.callout)
                }
                .progressViewStyle(.linear)
            }
            Spacer()
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
                .disabled(editor.isRunning)
            Button(actionTitle, action: submit)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit || editor.isRunning)
        }
    }
}

/// The batch summary alert's content.
private struct BatchSummary: Equatable {
    let title: String
    let message: String

    init?(_ outcome: BatchTagEdit.Outcome) {
        guard let summary = BatchTagEdit.summary(of: outcome) else { return nil }
        (title, message) = summary
    }
}

private extension View {
    func batchSummaryAlert(_ summary: Binding<BatchSummary?>, onDismiss: @escaping () -> Void) -> some View {
        alert(
            summary.wrappedValue?.title ?? "",
            isPresented: Binding(get: { summary.wrappedValue != nil }, set: { if !$0 { summary.wrappedValue = nil } })
        ) {
            Button("OK", action: onDismiss)
        } message: {
            Text(summary.wrappedValue?.message ?? "")
        }
    }
}
