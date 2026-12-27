import Foundation

/// Input of a ``LibraryScanner`` run.
public struct ScanRequest: Sendable {
    /// Library folders to scan recursively.
    public var roots: [URL]
    /// Folders (and their subtrees) to exclude.
    public var ignoredFolders: [URL]
    /// Files already in the library, keyed by ``URL/libraryPath`` (see `AppDatabase.fetchFileStamps()`).
    public var knownFiles: [String: FileStamp]
    /// Files with a known duration shorter than this are left out (Android default: 10 s).
    /// Files whose duration can't be determined are kept, as on Android.
    public var minimumDuration: TimeInterval
    /// Lower-cased file extensions to include.
    public var extensions: Set<String>
    /// Restricts the scan to these files/folders (e.g. paths from ``FolderWatcher``); `nil` scans all roots.
    /// Known files outside these paths are left untouched and not counted.
    public var paths: [URL]?
    /// Known files whose tags couldn't be read when they were added (see `AppDatabase.fetchUnreadablePaths()`): read
    /// again even when unchanged, so a file that was busy or on a slow volume gets its tags.
    public var unreadableFiles: Set<String>

    public init(
        roots: [URL], ignoredFolders: [URL] = [], knownFiles: [String: FileStamp] = [:],
        minimumDuration: TimeInterval = 10, extensions: Set<String> = AudioFileTypes.defaultExtensions,
        paths: [URL]? = nil, unreadableFiles: Set<String> = []
    ) {
        self.roots = roots
        self.ignoredFolders = ignoredFolders
        self.knownFiles = knownFiles
        self.minimumDuration = minimumDuration
        self.extensions = extensions
        self.paths = paths
        self.unreadableFiles = unreadableFiles
    }
}

/// The difference between the known library and what is on disk.
///
/// Every known file in scope ends up in exactly one of `updated`, `removed`, `excluded`, `unreadable` or
/// `unchangedCount` (known files under an unavailable root are not counted at all).
public struct ScanResult: Sendable, Equatable {
    /// New audio files, with metadata and file identity (moved files are matched by ``ScannedFile/fileID``).
    /// A new file whose tags can't be read is here too, flagged ``ScannedFile/isUnreadable``. Sorted by path.
    public var added: [ScannedFile] = []
    /// Known files whose size or modification date changed, with fresh metadata. Sorted by path.
    public var updated: [ScannedFile] = []
    /// ``URL/libraryPath``s of known files that no longer exist (deleted, moved or renamed). Android keeps
    /// these as *missing*, so a file that comes back (or is found at a new path) keeps its playlists.
    public var removed: [String] = []
    /// ``URL/libraryPath``s of known files excluded by an explicit choice: inside an ignored folder, hidden,
    /// no longer a supported type, or — read reliably — now shorter than the minimum duration.
    /// Never inferred from transient states (empty, unreadable, still changing) or from being outside the roots.
    public var excluded: [String] = []
    /// Known files that couldn't be read reliably: unreadable, read with an unknown duration, or changed while being
    /// read. Not in `updated`; they keep their library entry as it was (and are retried when they change again).
    public var unreadable: [URL] = []
    /// Known files left as they are: present and unchanged, temporarily not audio (e.g. empty while being
    /// rewritten), in a folder that couldn't be listed, or outside every root (removing a root is explicit).
    public var unchangedCount = 0
    /// Roots that don't exist or aren't reachable right now (e.g. an unmounted drive). Their known files
    /// are left untouched rather than reported as removed.
    public var unavailableRoots: [URL] = []

    public init() {}

    /// Whether applying this result would change the library.
    public var hasChanges: Bool {
        !(added.isEmpty && updated.isEmpty && removed.isEmpty && excluded.isEmpty)
    }
}

/// Progress of a running scan, reported at most every ~100 ms and once per phase change.
public struct ScanProgress: Sendable, Hashable {
    public enum Phase: Sendable, Hashable {
        /// Walking the folders.
        case discovering
        /// Reading tags of new and changed files.
        case reading
    }

    public var phase: Phase
    /// Audio files found on disk so far.
    public var filesFound: Int
    /// New or changed files whose tags need reading.
    public var filesToRead: Int
    /// Files read so far (including unreadable ones).
    public var filesRead: Int

    /// 0…1 during ``Phase/reading``; `nil` while discovering (the total isn't known yet).
    public var fractionCompleted: Double? {
        guard phase == .reading else { return nil }
        return filesToRead == 0 ? 1 : Double(filesRead) / Double(filesToRead)
    }
}
