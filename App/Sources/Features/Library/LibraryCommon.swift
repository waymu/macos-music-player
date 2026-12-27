import PlayerCore
import SwiftUI

// MARK: Off-main computation

extension View {
    /// Computes `value` off the main actor whenever `key` changes, debouncing edits of `search`
    /// (UI spec B3: 150 ms). The previous value stays visible until the new one arrives; `nil` until the
    /// first result.
    /// - Parameter onUpdate: Called after each new value is stored.
    func derived<Key: Hashable & Sendable, Value: Sendable>(
        _ value: Binding<Value?>, key: Key, search: String, onUpdate: ((Value) -> Void)? = nil,
        compute: @escaping @Sendable () -> Value
    ) -> some View {
        modifier(DerivedValue(value: value, key: key, search: search, onUpdate: onUpdate, compute: compute))
    }
}

private struct DerivedValue<Key: Hashable & Sendable, Value: Sendable>: ViewModifier {
    @Binding var value: Value?
    let key: Key
    let search: String
    let onUpdate: ((Value) -> Void)?
    let compute: @Sendable () -> Value
    @State private var lastSearch: String?

    func body(content: Content) -> some View {
        content.task(id: TaskKey(key: key, search: search)) {
            if let lastSearch, lastSearch != search {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            // Cancel a superseded computation too (it checks for cancellation between phases).
            let work = Task.detached(priority: .userInitiated, operation: compute)
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            value = result
            lastSearch = search
            onUpdate?(result)
        }
    }

    nonisolated private struct TaskKey: Hashable {
        let key: Key
        let search: String
    }
}

/// A `.derived` key for library lists: recompute when the search, sort or index changes.
nonisolated struct DerivedListKey<Sort: Hashable & Sendable>: Hashable, Sendable {
    var search: String
    var sort: Sort
    var build: UUID
    /// Identifies the list's subject (an artist or genre name), if any.
    var subject = ""
}

// MARK: Re-sorting tables and lists

extension View {
    /// Rebuilds a table or list when its rows arrive in a new order, instead of letting SwiftUI diff the re-sort into
    /// row moves: a large batched move crashes AppKit (`NSTableRowData _doAutomaticRowHeightsForInsertedAndVisibleRows`
    /// enumerates an index range past the end, "range {23, -2} … beyond bounds"), e.g. reversing Songs with its
    /// header. `order` is the sort the shown rows are in; set it in `.derived`'s `onUpdate`, with the rows.
    func rebuiltWhenResorted<Order: Hashable>(_ order: Order?) -> some View {
        id(order)
    }
}

// MARK: Session state

/// Search text per view, kept for the session (UI spec B3: "each view keeps its own query").
@MainActor
enum SearchMemory {
    private static var queries: [String: String] = [:]

    static func query(for view: String) -> String { queries[view] ?? "" }
    static func set(_ query: String, for view: String) { queries[view] = query }
}

/// Cross-section navigation that the destination applies when it appears.
@MainActor
enum LibraryNavigation {
    /// The artist to select when the Artists section next appears (album artist link).
    static var pendingArtist: String?
}

/// Makes sure each reveal request (Go to Current Song, Show in Folders) is handled once, by the first
/// visible list that can show the song.
@MainActor
enum RevealTracker {
    private static var handled: Set<UUID> = []
    /// When each request was first seen. Requests expire, so a view appearing much later (e.g. switching back
    /// to a section) doesn't act on an old one.
    private static var firstSeen: [UUID: ContinuousClock.Instant] = [:]
    static var lifetime: Duration = .seconds(5)

    /// The requested track, if the request is recent and hasn't been handled yet; marks it handled.
    static func claim(_ request: Navigator.RevealRequest?, if canShow: (Track.ID) -> Bool) -> Track.ID? {
        guard let request, !handled.contains(request.token) else { return nil }
        let now = ContinuousClock.now
        let seen = firstSeen[request.token] ?? now
        firstSeen[request.token] = seen
        guard now - seen < lifetime, canShow(request.trackID) else { return nil }
        handled.insert(request.token)
        firstSeen[request.token] = nil
        return request.trackID
    }
}

// MARK: Shared views

/// Toolbar "Sort" menu for non-table views (UI spec B3): sort options, then Ascending/Descending.
struct SortMenu<Key: Hashable & RawRepresentable & Sendable & CaseIterable>: View where Key.RawValue == String, Key.AllCases: RandomAccessCollection {
    @Binding var sort: ListSort<Key>
    let title: (Key) -> String

    var body: some View {
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker("Sort By", selection: $sort.key) {
                ForEach(Key.allCases, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Order", selection: $sort.order) {
                Text("Ascending").tag(SortOrder.forward)
                Text("Descending").tag(SortOrder.reverse)
            }
            .pickerStyle(.inline)
        }
        .help("Sort")
    }
}

/// Header of album, artist, genre and playlist pages: title, metadata line, Play, Shuffle and an optional "…"
/// (UI spec B4.3–B4.5; docs/design/ui-polish.md #1–#4). These pages show no title in the toolbar, so the title
/// appears once.
struct DetailHeader<Leading: View, Extra: View>: View {
    let title: String
    var subtitle: String?
    /// Makes the subtitle a link (album artist → artist).
    var subtitleAction: (() -> Void)?
    var subtitleLine: String
    /// A help tag on the subtitle line (e.g. what a playlist's hidden-song count means).
    var subtitleLineHelp: String?
    let play: () -> Void
    let shuffle: () -> Void
    var isEmpty = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack(alignment: .center, spacing: Metrics.headerArtworkSpacing) {
            leading
            VStack(alignment: .leading, spacing: Metrics.headerLineSpacing) {
                Text(title).font(.title.bold()).lineLimit(2).textSelection(.enabled)
                if let subtitle {
                    if let subtitleAction {
                        Button(action: subtitleAction) {
                            Text(subtitle).font(.title3).foregroundStyle(.tint).lineLimit(1) // a link: tinted, as in Music
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                        .help("Show Artist")
                        .accessibilityIdentifier("detail.artistLink")
                    } else {
                        Text(subtitle).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Text(subtitleLine).font(.callout).foregroundStyle(.secondary)
                    .help(subtitleLineHelp ?? "")
                // Labels while they fit; icons only in a narrow page, rather than truncated labels ("▶ P").
                ViewThatFits(in: .horizontal) {
                    buttons(iconOnly: false)
                    buttons(iconOnly: true)
                }
                .controlSize(.large)
                .padding(.top, Metrics.headerButtonsTopPadding)
            }
            Spacer(minLength: 0)
        }
        .padding(Metrics.pagePadding)
    }

    private func buttons(iconOnly: Bool) -> some View {
        HStack(spacing: Metrics.buttonSpacing) {
            Group {
                Button("Play", systemImage: "play.fill", action: play)
                    .buttonStyle(.borderedProminent)
                    .help("Play")
                    .accessibilityIdentifier("detail.play")
                Button("Shuffle", systemImage: "shuffle", action: shuffle)
                    .buttonStyle(.bordered)
                    .help("Shuffle")
                    .accessibilityIdentifier("detail.shuffle")
            }
            .labelStyle(PageHeaderLabelStyle(iconOnly: iconOnly))
            .disabled(isEmpty) // the "…" menu stays available (rename, delete, …)
            extra
        }
        .fixedSize()
    }
}

/// Title and icon, or the icon alone (narrow page headers).
private struct PageHeaderLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            Label { configuration.title } icon: { configuration.icon }
        }
    }
}

/// The "…" menu of a page header: a round bordered button as tall as Play and Shuffle.
struct HeaderMoreMenu<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Menu {
            content
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .labelStyle(.iconOnly)
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        // As tall as the large Play and Shuffle buttons: on macOS a bordered menu button at the same control size is
        // shorter (about 21 vs 29 pt), and only .extraLarge matches them.
        .controlSize(.extraLarge)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }
}

extension DetailHeader where Leading == EmptyView {
    /// A header without artwork (artist, genre and playlist pages).
    init(
        title: String, subtitleLine: String, subtitleLineHelp: String? = nil, isEmpty: Bool,
        play: @escaping () -> Void, shuffle: @escaping () -> Void, @ViewBuilder extra: () -> Extra
    ) {
        self.init(
            title: title, subtitleLine: subtitleLine, subtitleLineHelp: subtitleLineHelp, play: play, shuffle: shuffle,
            isEmpty: isEmpty, leading: { EmptyView() }, extra: extra
        )
    }
}

/// "…" items for a page's songs: Play Next, Add to Queue, Add to Playlist.
struct SongsMoreMenuItems: View {
    let trackIDs: [Track.ID]
    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { app.playNext(trackIDs) }
        Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { app.addToQueue(trackIDs) }
        AddToPlaylistMenu(trackIDs: trackIDs)
    }
}

/// Library messages used in more than one place.
enum LibraryText {
    /// Removing a library folder (Folders › Remove from Library…, Settings › Library): its songs go everywhere.
    static let removeFolderMessage = String(localized: "Its songs, and their loops, will be removed from your library, playlists and queues. The files stay on your Mac. This can’t be undone.")

    static func removeFolderTitle(_ name: String) -> String {
        String(localized: "Remove “\(name)” from your library?")
    }

    /// "Scanning Library…", with counts once the songs to read are known ("… 1,204 of 5,000 songs").
    static func scanStatus(_ progress: ScanProgress?) -> String {
        guard let progress, progress.phase == .reading else { return scanStatus(read: 0, of: 0) }
        return scanStatus(read: progress.filesRead, of: progress.filesToRead)
    }

    /// `total` 0: the songs to read aren't known yet.
    static func scanStatus(read: Int, of total: Int) -> String {
        guard total > 0 else { return String(localized: "Scanning Library…") }
        let done = min(read, total).formatted()
        return String(localized: "Scanning Library… \(done) of \(total.formatted()) songs")
    }

    /// A section's count for its toolbar subtitle: "25 songs", or "1 of 25 songs" while a search filters it
    /// (UI polish #46).
    static func count(shown: Int?, total: Int, searching: Bool, format: (Int) -> String) -> String {
        guard searching, let shown, shown != total else { return format(total) }
        return String(localized: "\(shown.formatted()) of \(format(total))")
    }

    /// What a scan the user asked for found.
    static func scanSummary(_ summary: LibraryModel.ScanSummary) -> String {
        if summary.added > 0 { return String(localized: "Added \(Formatting.songCount(summary.added))") }
        return summary.changed ? String(localized: "Library updated") : String(localized: "Library up to date")
    }
}

/// Shows loading, error and empty-library states (UI spec B15) instead of `content` when they apply.
struct LibraryContent<Content: View>: View {
    /// Shown when the library has songs but this view has nothing (e.g. no albums).
    var emptyTitle: LocalizedStringKey?
    var emptySymbol = "music.note"
    var emptyDescription: LocalizedStringKey?
    var isEmpty = false
    @ViewBuilder var content: Content
    @Environment(LibraryModel.self) private var library

    var body: some View {
        if let error = library.loadError {
            ContentUnavailableView {
                Label("Couldn’t Load Library", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again") { Task { await library.reloadTracks() } }
            }
        } else if !library.isLoaded {
            ProgressView()
        } else if library.tracksByID.isEmpty {
            if library.isScanning {
                ProgressView(LibraryText.scanStatus(library.scanProgress))
            } else {
                ContentUnavailableView {
                    Label("No Songs", systemImage: "music.note")
                } description: {
                    Text("No songs were found in your music folders.")
                } actions: {
                    // The music may be somewhere else: adding a folder must not need the menu bar.
                    Button("Add Folder…") { FolderPicker.addFolder(to: library) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("library.addFolder")
                    Button("Rescan") { library.scan(announcing: true) }
                }
            }
        } else if library.index.tracks.isEmpty {
            ProgressView() // the index is being built
        } else if isEmpty, let emptyTitle {
            ContentUnavailableView(emptyTitle, systemImage: emptySymbol, description: emptyDescription.map { Text($0) })
        } else {
            content
        }
    }
}
