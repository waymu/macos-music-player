import Foundation

/// A folder as the sidebar and the track list show it (docs/design/v2-simple.md §1.2, §1.3): everything below it, in
/// Finder's name order walked depth-first, with files and subfolders sorted together at each level ("00 Introduction"
/// before "Lesson 1/…", Lesson 1's files before Lesson 2's). Only subfolders with audio somewhere below are kept.
public struct ScannedFolder: Equatable, Sendable {
    public enum Entry: Equatable, Sendable {
        case file(Track)
        case folder(ScannedFolder)
    }

    public let url: URL
    /// Its audio files and subfolders, in Finder's order.
    public let entries: [Entry]
    /// The audio files below it, at any depth.
    public let trackCount: Int

    public init(url: URL, entries: [Entry] = []) {
        self.url = url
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
        let own = url.libraryPath
        if path == own { return self }
        guard path.isPath(within: own) else { return nil }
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

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]

    /// Reads `folder` and everything below it. Hidden items and packages are left out, symbolic links to folders aren't
    /// followed (no cycles), and a subfolder that can't be read is skipped. Blocking: call it off the main actor. A
    /// cancelled task stops early with what it has. `progress` gets the files found so far, in list order, every
    /// `progressEvery` files.
    public static func scan(_ folder: URL, progressEvery: Int = 500, progress: (([Track]) -> Void)? = nil) -> ScannedFolder {
        var found: [Track] = []
        return walk(folder, found: &found) { found in
            if found.count.isMultiple(of: progressEvery) { progress?(found) }
        }
    }

    private static func walk(_ folder: URL, found: inout [Track], foundOne: ([Track]) -> Void) -> ScannedFolder {
        guard !Task.isCancelled,
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        else { return ScannedFolder(url: folder) }
        var listed: [(name: String, url: URL, isFolder: Bool, size: Int64?)] = []
        for item in items {
            guard let values = try? item.resourceValues(forKeys: keys) else { continue }
            if values.isDirectory == true, values.isSymbolicLink != true {
                if values.isPackage != true { listed.append((item.lastPathComponent, item, true, nil)) }
            } else if values.isRegularFile == true || values.isSymbolicLink == true, isAudio(item) {
                listed.append((item.lastPathComponent, item, false, values.fileSize.map(Int64.init)))
            }
        }
        listed.sort { inNameOrder($0.name, $1.name) }
        var entries: [ScannedFolder.Entry] = []
        for item in listed {
            if item.isFolder {
                let subfolder = walk(item.url, found: &found, foundOne: foundOne)
                if subfolder.trackCount > 0 { entries.append(.folder(subfolder)) }
            } else {
                let track = Track(url: item.url, size: item.size)
                entries.append(.file(track))
                found.append(track)
                foundOne(found)
            }
        }
        return ScannedFolder(url: folder, entries: entries)
    }

    /// The audio file at `url` as a read of its folder finds it (its size), or `nil` if it isn't there: the last file
    /// at launch, before any folder is read (decision 45). Blocking: call it off the main actor.
    public static func track(at url: URL) -> Track? {
        guard isAudio(url), let values = try? url.resourceValues(forKeys: keys),
              values.isRegularFile == true || values.isSymbolicLink == true
        else { return nil }
        return Track(url: url, size: values.fileSize.map(Int64.init))
    }

    public static func isAudio(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    /// Finder's order: numbers by value, case- and width-insensitive, localized.
    public static func inNameOrder(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedAscending
    }
}
