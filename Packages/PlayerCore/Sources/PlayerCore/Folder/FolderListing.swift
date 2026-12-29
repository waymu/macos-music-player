import Darwin
import Foundation
import os
import UniformTypeIdentifiers

/// A folder as the sidebar and the track list show it (docs/design/v2-simple.md §1.2, §1.3): everything below it, in
/// Finder's name order walked depth-first, with files and subfolders sorted together at each level ("00 Introduction"
/// before "Lesson 1/…", Lesson 1's files before Lesson 2's). Only subfolders with audio somewhere below are kept.
public struct ScannedFolder: Equatable, Sendable {
    public enum Entry: Equatable, Sendable {
        case file(Track)
        case folder(ScannedFolder)
    }

    public let url: URL
    /// Its ``Foundation/URL/libraryPath``, worked out once where the tree is built (off the main actor): the sidebar and
    /// ``folder(at:)`` compare paths for every folder.
    public let path: String
    /// Its audio files and subfolders, in Finder's order.
    public let entries: [Entry]
    /// The audio files below it, at any depth.
    public let trackCount: Int

    public init(url: URL, entries: [Entry] = []) {
        self.url = url
        path = url.libraryPath
        self.entries = entries
        trackCount = entries.reduce(0) { count, entry in
            switch entry {
            case .file: count + 1
            case .folder(let folder): count + folder.trackCount
            }
        }
    }

    public var name: String { url.lastPathComponent }

    /// Its subfolders that have audio below them.
    public var folders: [ScannedFolder] {
        entries.compactMap { if case .folder(let folder) = $0 { folder } else { nil } }
    }

    /// Every audio file below it, in list order.
    public var tracks: [Track] {
        var tracks: [Track] = []
        tracks.reserveCapacity(trackCount)
        appendTracks(to: &tracks)
        return tracks
    }

    /// This folder or the one below it at `path`, if it has audio.
    public func folder(at path: String) -> ScannedFolder? {
        if path == self.path { return self }
        guard path.isPath(within: self.path) else { return nil }
        for folder in folders {
            if let found = folder.folder(at: path) { return found }
        }
        return nil
    }

    private func appendTracks(to tracks: inout [Track]) {
        for entry in entries {
            switch entry {
            case .file(let track): tracks.append(track)
            case .folder(let folder): folder.appendTracks(to: &tracks)
            }
        }
    }
}

public enum FolderListing {
    /// Lower-cased extensions AVFoundation can decode on macOS 26 (verified, including Ogg Vorbis and Opus).
    public static let audioExtensions: Set<String> = [
        "aac", "aif", "aifc", "aiff", "caf", "flac", "m4a", "m4b", "mp3", "oga", "ogg", "opus", "wav",
    ]

    /// Folders never read: a JavaScript project's packages hold no course audio, and often tens of thousands of files.
    static let skippedFolderNames: Set<String> = ["node_modules"]
    /// Packages whose types their apps declare (Logic, Photos, Xcode), so a Mac without the app wouldn't know them.
    static let knownPackageExtensions: Set<String> = ["logicx", "photoslibrary", "xcodeproj"]

    /// Reads `folder` and everything below it. Left out: hidden items (dot names and Finder-hidden ones), packages and
    /// bundles (.app, .photoslibrary, .logicx, .framework…), node_modules folders, and subfolders that can't be read.
    /// Symbolic links to folders aren't followed (no cycles).
    ///
    /// With a `cache` file, a folder whose modification date is the one saved there isn't read again: the date changes
    /// whenever an item in it is added, removed or renamed. The others are read (every one without a usable cache), the
    /// audio files' sizes are always read again, and this read is saved there (§6).
    ///
    /// `previous`, the last read's result, is returned as it is when this read finds the same files (paths and sizes) in
    /// the same order: an unchanged folder makes no new tree (a Documents-sized one's is ~2 MB of URLs and paths).
    ///
    /// Blocking: call it off the main actor. A cancelled task stops early with what it has, and saves nothing.
    /// `progress` gets the files found so far, in list order, every `progressEvery` files.
    public static func scan(_ folder: URL, cache: URL? = nil, previous: ScannedFolder? = nil, progressEvery: Int = 500,
                            progress: (([Track]) -> Void)? = nil) -> ScannedFolder {
        let saved = cache.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
        var walk = Walk(folder, after: saved.flatMap(FolderListingCacheFile.items(in:)), progressEvery: progressEvery, progress: progress)
        if walk.run(), let cache {
            let files = walk.found.map { FolderListingCacheFile.File(path: $0.path, size: $0.size) }
            if !(saved.map { FolderListingCacheFile.holds(files: files, items: walk.items, in: $0) } ?? false) {
                try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FolderListingCacheFile.encode(files: files, items: walk.items).write(to: cache, options: .atomic)
            }
        }
        if let previous, holds(previous, walk.found) { return previous }
        return tree(of: walk.found, tracks: walk.tracks, in: folder)
    }

    /// The list ``scan(_:cache:progressEvery:progress:)`` last saved in `cache` for `folder`, if it's there and intact:
    /// what to show while the folder is read. Reads only the list, not what the next read compares with. Blocking.
    public static func cachedScan(of folder: URL, in cache: URL) -> ScannedFolder? {
        guard let data = try? Data(contentsOf: cache, options: .mappedIfSafe), let files = FolderListingCacheFile.files(in: data)
        else { return nil }
        return tree(of: files.map { ($0.path, $0.size) }, in: folder)
    }

    /// The audio file at `url` as a read of its folder finds it (its size), or `nil` if it isn't there: the last file
    /// at launch, before any folder is read (decision 45). Blocking: call it off the main actor.
    public static func track(at url: URL) -> Track? {
        var info = stat()
        guard isAudio(url), lstat(url.path, &info) == 0, [S_IFREG, S_IFLNK].contains(info.st_mode & S_IFMT) else { return nil }
        return Track(url: url, size: Int64(info.st_size))
    }

    public static func isAudio(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    /// Finder's order: numbers by value, case- and width-insensitive, localized.
    public static func inNameOrder(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedAscending
    }

    /// Whether `tree` holds exactly `files` (paths below its folder, and sizes), in order.
    private static func holds(_ tree: ScannedFolder, _ files: [(path: String, size: Int64)]) -> Bool {
        guard tree.trackCount == files.count else { return false }
        let prefix = tree.path == "/" ? "/" : tree.path + "/"
        return zip(tree.tracks, files).allSatisfy { $0.size == $1.size && $0.id == prefix + $1.path } // == : NFC or NFD alike
    }

    /// The tree of `files` (in list order, with their paths below `folder`): each subfolder sits where its first file is.
    /// `tracks`, if there are as many, are the files' tracks, already made.
    static func tree(of files: [(path: String, size: Int64)], tracks: [Track] = [], in folder: URL) -> ScannedFolder {
        var open: [(path: String, entries: [ScannedFolder.Entry])] = [("", [])]
        func closeLast() {
            let (path, entries) = open.removeLast()
            open[open.count - 1].entries.append(.folder(ScannedFolder(url: folder.appending(path: path, directoryHint: .isDirectory), entries: entries)))
        }
        for (index, (path, size)) in files.enumerated() {
            let track = tracks.count == files.count ? tracks[index] : Track(url: fileURL(path, in: folder), size: size)
            let parent = path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
            while let last = open.last?.path, !last.isEmpty, parent != last, !parent.hasPrefix(last + "/") { closeLast() }
            var below = open[open.count - 1].path
            for name in parent.dropFirst(below.isEmpty ? 0 : below.count + 1).split(separator: "/") {
                below = below.isEmpty ? String(name) : below + "/" + name
                open.append((below, []))
            }
            open[open.count - 1].entries.append(.file(track))
        }
        while open.count > 1 { closeLast() }
        return ScannedFolder(url: folder, entries: open[0].entries)
    }

    private static func fileURL(_ path: String, in folder: URL) -> URL {
        folder.appending(path: path, directoryHint: .notDirectory)
    }

    /// Whether folders with an extension are packages or bundles, as LaunchServices has them registered (each asked once).
    private static let registeredPackages = OSAllocatedUnfairLock<[String: Bool]>(initialState: [:])

    /// A folder to read: not a package, a bundle or node_modules.
    fileprivate static func isFolderToRead(_ name: String) -> Bool {
        guard !skippedFolderNames.contains(name) else { return false }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return true }
        let ext = name[name.index(after: dot)...].lowercased()
        guard !knownPackageExtensions.contains(ext) else { return false }
        if let isPackage = registeredPackages.withLock({ $0[ext] }) { return !isPackage }
        let type = UTType(filenameExtension: ext, conformingTo: .directory)
        let isPackage = type.map { $0.conforms(to: .package) || $0.conforms(to: .bundle) } ?? false
        registeredPackages.withLock { $0[ext] = isPackage }
        return !isPackage
    }

    fileprivate static func isAudio(name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return audioExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// One read of a folder tree, depth-first in list order, taking a folder's items from the last read when its date
    /// is the one saved then.
    private struct Walk {
        typealias Items = FolderListingCacheFile.Items

        /// The audio files found: their paths below the folder, and sizes.
        private(set) var found: [(path: String, size: Int64)] = []
        /// Their tracks, made as they're found only for `progress` (a first read, whose tree is made anyway).
        private(set) var tracks: [Track] = []
        /// Every folder and audio file gone through, for the next read.
        private(set) var items = Items()
        private let folder: URL
        private let previous: Items
        private let progressEvery: Int
        private let progress: (([Track]) -> Void)?
        /// Dates from here on aren't kept: a change later in the same tick of a coarse clock (FAT keeps 2 s) wouldn't
        /// change the date again. Those folders are read again next time.
        private let recent = (Int64(Date.now.timeIntervalSince1970) - 2) * 1_000_000_000
        private var isCancelled = false

        init(_ folder: URL, after previous: Items?, progressEvery: Int, progress: (([Track]) -> Void)?) {
            self.folder = folder
            self.previous = previous ?? Items()
            items = Items(byteCount: self.previous.byteCount + 4096, count: self.previous.count + 64)
            self.progressEvery = progressEvery
            self.progress = progress
        }

        /// Reads the tree; false if the folder can't be read or the task was cancelled.
        mutating func run() -> Bool {
            var info = stat()
            let path = folder.path
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return false }
            return visit(path, below: "", name: "", date: Self.date(info), was: previous.count == 0 ? nil : 0) && !isCancelled
        }

        /// Reads the folder at `path` (`relative` below the one read) and what's in it; `old` is its place in the last
        /// read. Returns false if it can't be read.
        @discardableResult
        private mutating func visit(_ path: String, below relative: String, name: String, date: Int64, was old: Int?) -> Bool {
            guard !Task.isCancelled else {
                isCancelled = true
                return false
            }
            let index = items.append(name, isFolder: true, date: date >= recent ? FolderListingCacheFile.unknownDate : date)
            defer { items.setSize(items.count - index, at: index) }
            let children: [(name: String, old: Int?)]
            if let old, previous.date(old) == date {
                children = childIndices(of: old).map { (previous.name($0), $0) }
            } else if let names = Self.list(path) {
                let known = old.map { Dictionary(childIndices(of: $0).map { (previous.name($0), $0) }) { first, _ in first } } ?? [:]
                children = names.map { ($0, known[$0]) }
            } else {
                items.setDate(FolderListingCacheFile.unknownDate, at: index) // read again next time: it may be readable then
                return false
            }
            for child in children {
                let childPath = path == "/" ? "/" + child.name : path + "/" + child.name
                let childRelative = relative.isEmpty ? child.name : relative + "/" + child.name
                var info = stat()
                guard lstat(childPath, &info) == 0 else { continue }
                // Finder-hidden items stay in the read, unread, so that they're looked at again (the date of the
                // folder holding them doesn't change when they're shown).
                let isHidden = info.st_flags & UInt32(UF_HIDDEN) != 0
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    guard FolderListing.isFolderToRead(child.name) else { continue }
                    if isHidden {
                        _ = items.append(child.name, isFolder: true, date: FolderListingCacheFile.unknownDate)
                    } else {
                        let was = child.old.flatMap { previous.isFolder($0) ? $0 : nil }
                        visit(childPath, below: childRelative, name: child.name, date: Self.date(info), was: was)
                    }
                case S_IFREG, S_IFLNK:
                    guard FolderListing.isAudio(name: child.name) else { continue }
                    _ = items.append(child.name, isFolder: false, date: 0)
                    guard !isHidden else { continue }
                    found.append((childRelative, Int64(info.st_size)))
                    if let progress {
                        tracks.append(Track(url: FolderListing.fileURL(childRelative, in: folder), size: Int64(info.st_size)))
                        if found.count.isMultiple(of: progressEvery) { progress(tracks) }
                    }
                default:
                    continue
                }
                if isCancelled { break }
            }
            return true
        }

        /// The places of the items directly in the last read's item at `index`.
        private func childIndices(of index: Int) -> [Int] {
            var children: [Int] = []
            var child = index + 1
            while child < index + previous.size(index) {
                children.append(child)
                child += previous.size(child)
            }
            return children
        }

        /// The names in the folder at `path` that may be a folder to read or an audio file, in Finder's order (§1.3), or
        /// nil if it can't be read. The `lstat` each gets next tells which: `d_type` only narrows the list down, and some
        /// file systems leave it unknown.
        private static func list(_ path: String) -> [String]? {
            guard let directory = opendir(path) else { return nil }
            defer { closedir(directory) }
            var names: [String] = []
            while let entry = readdir(directory) {
                let bytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry) + nameOffset, count: Int(entry.pointee.d_namlen))
                guard bytes.first != UInt8(ascii: ".") else { continue } // hidden, and "." and ".."
                let type = Int32(entry.pointee.d_type)
                let name = String(decoding: bytes, as: UTF8.self)
                let mayBeFolder = type == DT_DIR || type == DT_UNKNOWN
                let mayBeFile = type == DT_REG || type == DT_LNK || type == DT_UNKNOWN
                if mayBeFolder && FolderListing.isFolderToRead(name) || mayBeFile && FolderListing.isAudio(name: name) { names.append(name) }
            }
            return names.sorted(by: FolderListing.inNameOrder)
        }

        private static let nameOffset = MemoryLayout<dirent>.offset(of: \dirent.d_name)!

        /// A modification date in nanoseconds since 1970.
        private static func date(_ info: stat) -> Int64 {
            Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        }
    }
}
