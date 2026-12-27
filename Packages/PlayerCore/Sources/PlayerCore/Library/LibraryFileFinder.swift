import Foundation

/// Walks library folders and collects supported audio files with their stamps.
///
/// Skips hidden files and folders, package contents, empty files and ignored subtrees. Symbolic links
/// inside the folders are not followed (avoids cycles and duplicates); a root given through a symbolic
/// link is walked at its real location, but results are reported under the path as given.
struct LibraryFileFinder {
    struct Found: Sendable {
        var url: URL
        var stamp: FileStamp
        /// `URLResourceValues.fileIdentifier` (inode-based; survives renames and moves on the same volume).
        var fileID: UInt64?
    }

    /// ``URL/libraryPath``s of ignored folders.
    var ignoredPaths: [String]
    var extensions: Set<String>

    func isIgnored(_ path: String) -> Bool {
        ignoredPaths.contains { path.isWithin(libraryPath: $0) }
    }

    /// Whether `path` is an Apple Music library package (`… .musiclibrary`) or inside one. macOS guards it with the
    /// Media & Apple Music privacy permission: touching it shows "would like to access Apple Music" (the app only
    /// plays files from folders), and its contents are never songs to add. Checked by name, before any file access.
    static func isInsideAppleMusicLibrary(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.lowercased().hasSuffix(".musiclibrary") }
    }

    /// Whether `path` has a hidden component (`.name`) below `root`.
    static func isHidden(_ path: String, below root: String) -> Bool {
        path.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") }
    }

    /// Whether a folder between `root` and `path` is a package (an app, a `.band`, …), whose contents full
    /// walks skip. `cache` memoizes folders across calls of one scan.
    static func isInsidePackage(_ path: String, below root: String, cache: inout [String: Bool]) -> Bool {
        var folder = FolderTreeBuilder.parent(of: path)
        while folder.utf8.count > root.utf8.count, folder.isWithin(libraryPath: root) {
            let isPackage = cache[folder] ?? {
                let value = (try? URL(fileURLWithPath: folder).resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
                cache[folder] = value
                return value
            }()
            if isPackage { return true }
            folder = FolderTreeBuilder.parent(of: folder)
        }
        return false
    }

    /// What's at a path the walk didn't report.
    enum Presence: Equatable {
        /// Nothing there (or unreachable).
        case missing
        /// A file the walk should have collected (its folder couldn't be listed).
        case qualifies
        /// Its extension isn't a supported type (an explicit settings change).
        case unsupportedType
        /// Empty, a folder or a link right now: usually transient (being rewritten or copied).
        case notAudioYet
    }

    func presence(of url: URL) -> Presence {
        guard let values = try? url.resourceValues(forKeys: Self.keySet) else { return .missing }
        guard extensions.contains(url.pathExtension.lowercased()) else { return .unsupportedType }
        return Self.found(url, values: values, extensions: extensions) == nil ? .notAudioYet : .qualifies
    }

    /// Adds the audio files at `url` (a folder, scanned recursively, or a single file) to `files`, keyed by
    /// ``URL/libraryPath``. `onFound` is called with the running total after each file.
    /// Checks for cancellation periodically.
    /// - Parameter isRoot: Follow `url` if it is a symbolic link to a folder (library roots only).
    func collect(_ url: URL, isRoot: Bool, into files: inout [String: Found], onFound: (Int) -> Void) throws {
        guard !Self.isInsideAppleMusicLibrary(url.path),
              let values = try? url.resourceValues(forKeys: Self.keySet.union([.isSymbolicLinkKey, .isHiddenKey, .isPackageKey])),
              values.isHidden != true, !isIgnored(url.libraryPath),
              isRoot || values.isPackage != true // like full walks, never descend into a package (H8)
        else { return }
        if values.isRegularFile == true {
            if let found = Self.found(url, values: values, extensions: extensions) {
                files[url.libraryPath] = found
                onFound(files.count)
            }
            return
        }
        // The enumerator walks (and reports) the real path, e.g. /private/var/… for /var/…; map results back.
        guard let realPath = url.realPath else { return }
        let isDirectory = values.isDirectory == true
            || (isRoot && values.isSymbolicLink == true
                && (try? URL(fileURLWithPath: realPath).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)
        guard isDirectory else { return }
        func rebased(_ item: URL) -> URL {
            let path = item.path
            guard realPath != url.path, path.hasPrefix(realPath + "/") else { return item }
            return url.appending(path: String(path.dropFirst(realPath.count + 1)))
        }

        let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: realPath, isDirectory: true), includingPropertiesForKeys: Self.keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, error in
                Log.library.error("Can't list \(url.lastPathComponent, privacy: .public) (\(url.path, privacy: .private(mask: .hash))): \(error.localizedDescription, privacy: .public)")
                return true
            }
        )
        guard let enumerator else { return }
        var visited = 0
        while let item = enumerator.nextObject() as? URL {
            visited += 1
            if visited.isMultiple(of: 256) { try Task.checkCancellation() }
            if item.pathExtension.lowercased() == "musiclibrary" { // before reading anything of it
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? item.resourceValues(forKeys: Self.keySet) else { continue }
            if values.isDirectory == true {
                if !ignoredPaths.isEmpty, isIgnored(rebased(item).libraryPath) { enumerator.skipDescendants() }
                continue
            }
            let fileURL = rebased(item)
            guard let found = Self.found(fileURL, values: values, extensions: extensions) else { continue }
            files[fileURL.libraryPath] = found
            onFound(files.count)
        }
    }

    private static func found(_ url: URL, values: URLResourceValues, extensions: Set<String>) -> Found? {
        guard values.isRegularFile == true, extensions.contains(url.pathExtension.lowercased()),
              let size = values.fileSize, size > 0, let date = values.contentModificationDate
        else { return nil }
        return Found(url: url, stamp: FileStamp(size: Int64(size), modifiedAt: date), fileID: values.fileIdentifier)
    }

    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .fileIdentifierKey,
    ]
    private static let keySet = Set(keys)
}
