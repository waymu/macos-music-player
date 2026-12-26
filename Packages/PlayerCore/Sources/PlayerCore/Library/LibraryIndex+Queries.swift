import Foundation

// MARK: Lookups

public extension LibraryIndex {
    func track(_ id: Track.ID) -> Track? {
        positions[id].map { tracks[$0] }
    }

    func tracks(_ ids: [Track.ID]) -> [Track] {
        ids.compactMap(track)
    }

    func album(_ id: Album.ID) -> Album? {
        albumPositions[id].map { albums[$0] }
    }

    func artist(named name: String) -> Artist? {
        artistPositions[name].map { artists[$0] }
    }

    func genre(named name: String) -> Genre? {
        genrePositions[name].map { genres[$0] }
    }

    /// The albums whose album artist is `artist`, ordered by name.
    func albums(of artist: Artist) -> [Album] {
        artist.albumIDs.compactMap(album)
    }

    /// What "Play" on an artist plays: the artist's own tracks or, if there are none (an album-only
    /// artist), the tracks of the albums they are the album artist of (Android §3.5).
    func playableTrackIDs(for artist: Artist) -> [Track.ID] {
        artist.trackIDs.isEmpty ? albums(of: artist).flatMap(\.trackIDs) : artist.trackIDs
    }
}

// MARK: Sorting

public extension LibraryIndex {
    /// `ids` sorted by `key` using precomputed keys. Unknown ids are dropped.
    func sortedTrackIDs(_ ids: [Track.ID], by key: SongSortKey, order: SortOrder = .forward) -> [Track.ID] {
        let comparison = TrackOrder(tracks: tracks, entries: entries).comparison(for: key)
        let sorted = ids.compactMap { positions[$0] }.sorted { comparison($0, $1) < 0 }.map { tracks[$0].id }
        return order == .forward ? sorted : sorted.reversed()
    }

    /// `ids` sorted by `key`, keeping the ids the index doesn't know (songs hidden by an excluded folder or the
    /// minimum length, or not loaded yet) after the sorted ones, in their original order. Use it for permanent
    /// reorders such as Sort Playlist By, which must never drop entries.
    func sortedTrackIDsKeepingUnknown(_ ids: [Track.ID], by key: SongSortKey, order: SortOrder = .forward) -> [Track.ID] {
        sortedTrackIDs(ids, by: key, order: order) + ids.filter { positions[$0] == nil }
    }

    func sortedAlbums(_ albums: [Album], by key: AlbumSortKey, order: SortOrder = .forward) -> [Album] {
        albums.sorted { a, b in
            let primary = switch key {
            case .name: SortKey.compare(a.nameKey, b.nameKey)
            case .artist: SortKey.compare(a.artistKey, b.artistKey)
            case .trackCount: a.trackCount - b.trackCount
            }
            return ordered(primary, order) ?? ((a.nameKey, a.artistKey) < (b.nameKey, b.artistKey))
        }
    }

    func sortedArtists(_ artists: [Artist], by key: GroupSortKey, order: SortOrder = .forward) -> [Artist] {
        artists.sorted { a, b in
            let primary = key == .name ? SortKey.compare(a.nameKey, b.nameKey) : a.trackCount - b.trackCount
            return ordered(primary, order) ?? (a.nameKey < b.nameKey)
        }
    }

    func sortedGenres(_ genres: [Genre], by key: GroupSortKey, order: SortOrder = .forward) -> [Genre] {
        genres.sorted { a, b in
            let primary = key == .name ? SortKey.compare(a.nameKey, b.nameKey) : a.trackCount - b.trackCount
            return ordered(primary, order) ?? (a.nameKey < b.nameKey)
        }
    }

    /// Folders sorted like songs: by name for title/artist/album/file name, otherwise by their recursive
    /// duration, size or latest date added (Android folder sort keys).
    func sortedFolders(_ folders: [FolderNode], by key: SongSortKey, order: SortOrder = .forward) -> [FolderNode] {
        folders.sorted { a, b in
            let primary = switch key {
            case .title, .artist, .album, .fileName: SortKey.compare(a.nameKey, b.nameKey)
            case .duration: compareNilFirst(a.recursiveDuration, b.recursiveDuration)
            case .size: compareNilFirst(a.recursiveSize, b.recursiveSize)
            case .dateAdded: compareNilFirst(a.latestDateAdded, b.latestDateAdded)
            }
            return ordered(primary, order) ?? (a.nameKey < b.nameKey)
        }
    }
}

/// `primary < 0` in the given direction, or `nil` on a tie (the caller breaks ties ascending).
private func ordered(_ primary: Int, _ order: SortOrder) -> Bool? {
    guard primary != 0 else { return nil }
    return order == .forward ? primary < 0 : primary > 0
}

// MARK: Search

public extension LibraryIndex {
    /// Tracks matching `query` by title (or file name), artist or album, keeping the order of `ids`
    /// (all tracks if `nil`). An empty query returns `ids` unchanged.
    func searchTracks(_ query: SearchQuery, in ids: [Track.ID]? = nil, matchingFileNames: Bool = false) -> [Track.ID] {
        let candidates = ids.map { $0.compactMap { positions[$0] } } ?? Array(tracks.indices)
        if query.isEmpty { return candidates.map { tracks[$0].id } }
        let signpost = Log.signposter.beginInterval("Search", id: Log.signposter.makeSignpostID(), "\(candidates.count) tracks")
        defer { Log.signposter.endInterval("Search", signpost) }
        return candidates.filter { position in
            let entry = entries[position]
            return query.matches(matchingFileNames ? entry.fileNameSearch : entry.titleSearch, entry.artistSearch, entry.albumSearch)
        }.map { tracks[$0].id }
    }

    /// Albums matching by name or album artist.
    func searchAlbums(_ query: SearchQuery, in albums: [Album]? = nil) -> [Album] {
        let albums = albums ?? self.albums
        return query.isEmpty ? albums : albums.filter { query.matches(keys: $0.search) }
    }

    func searchArtists(_ query: SearchQuery, in artists: [Artist]? = nil) -> [Artist] {
        let artists = artists ?? self.artists
        return query.isEmpty ? artists : artists.filter { query.matches($0.search) }
    }

    func searchGenres(_ query: SearchQuery, in genres: [Genre]? = nil) -> [Genre] {
        let genres = genres ?? self.genres
        return query.isEmpty ? genres : genres.filter { query.matches($0.search) }
    }

    /// Folder search (UI spec B3): folders under `path` whose name matches, then tracks under `path`
    /// whose title or artist matches, both flattened in tree order.
    func searchFolder(_ query: SearchQuery, under path: String) -> (folders: [FolderNode], trackIDs: [Track.ID]) {
        var folders: [FolderNode] = []
        var trackIDs: [Track.ID] = []
        func visit(_ node: FolderNode) {
            for child in node.childFolderPaths.compactMap({ self.folders[$0] }) {
                if query.matches(child.search) { folders.append(child) }
                visit(child)
            }
            trackIDs += node.trackIDs.filter { id in
                guard let position = positions[id] else { return false }
                return query.matches(entries[position].titleSearch, entries[position].artistSearch)
            }
        }
        if !query.isEmpty, let node = self.folders[path] {
            let signpost = Log.signposter.beginInterval("Search", id: Log.signposter.makeSignpostID(), "folder")
            visit(node)
            Log.signposter.endInterval("Search", signpost)
        }
        return (folders, trackIDs)
    }
}

// MARK: Folders

public extension LibraryIndex {
    /// The folder with this ``URL/libraryPath``.
    func folder(at path: String) -> FolderNode? {
        folders[path]
    }

    func subfolders(of folder: FolderNode) -> [FolderNode] {
        folder.childFolderPaths.compactMap { folders[$0] }
    }

    /// The containing folder of `track` in the tree, if it is under a root.
    func folder(containing track: Track) -> FolderNode? {
        folders[track.folderURL.libraryPath]
    }

    /// Folder URLs from the library root down to the track's folder, inclusive (for "Show in Folders").
    /// Empty if the track isn't under a root.
    func folderChain(for track: Track) -> [URL] {
        var chain: [URL] = []
        var node = folder(containing: track)
        while let current = node {
            chain.append(current.url)
            node = current.parentPath.flatMap { folders[$0] }
        }
        return chain.reversed()
    }

    /// The number of tracks under `url` (recursively); 0 if nothing is indexed there.
    func trackCount(inFolder url: URL) -> Int {
        let path = url.libraryPath
        // Tracks belong to their deepest root only, so add roots nested inside `path` (or below it).
        let nestedRoots = rootFolders.filter { $0.path != path && $0.path.isWithin(libraryPath: path) }
        return (folders[path]?.recursiveTrackCount ?? 0) + nestedRoots.reduce(0) { $0 + $1.recursiveTrackCount }
    }

    /// "Play all" order for a folder (Android §3.5): sub-folders first, each fully expanded, then the
    /// folder's own tracks; both sorted by `key`.
    func allTrackIDs(inFolder path: String, sortedBy key: SongSortKey = .fileName, order: SortOrder = .forward) -> [Track.ID] {
        guard let root = folders[path] else { return [] }
        var result: [Track.ID] = []
        result.reserveCapacity(root.recursiveTrackCount)
        func visit(_ node: FolderNode) {
            for child in sortedFolders(subfolders(of: node), by: key, order: order) { visit(child) }
            result += sortedTrackIDs(node.trackIDs, by: key, order: order)
        }
        visit(root)
        return result
    }
}
