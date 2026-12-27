import Foundation

/// A folder as the app lists it (docs/design/v2-simple.md §1.2): subfolders first, then the audio files, each in
/// Finder's name order ("2" before "10"; Japanese names sort correctly). Hidden items, packages and other files
/// are left out.
public struct FolderContents: Equatable, Sendable {
    public var folders: [URL]
    public var files: [Track]

    public init(folders: [URL] = [], files: [Track] = []) {
        self.folders = folders
        self.files = files
    }

    public var isEmpty: Bool { folders.isEmpty && files.isEmpty }
}

public enum FolderListing {
    /// Lower-cased extensions AVFoundation can decode on macOS 26 (verified, including Ogg Vorbis and Opus).
    public static let audioExtensions: Set<String> = [
        "aac", "aif", "aifc", "aiff", "caf", "flac", "m4a", "m4b", "mp3", "oga", "ogg", "opus", "wav",
    ]

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .fileSizeKey]

    /// Reads `folder` (not its subfolders). Blocking: call it off the main actor for large folders.
    public static func contents(of folder: URL) throws -> FolderContents {
        let items = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        var contents = FolderContents()
        for item in items {
            guard let values = try? item.resourceValues(forKeys: keys) else { continue }
            if values.isDirectory == true, values.isPackage != true {
                contents.folders.append(item)
            } else if values.isRegularFile == true, isAudio(item) {
                contents.files.append(Track(url: item, size: values.fileSize.map(Int64.init)))
            }
        }
        contents.folders.sort { inNameOrder($0.lastPathComponent, $1.lastPathComponent) }
        contents.files.sort { inNameOrder($0.fileName, $1.fileName) }
        return contents
    }

    /// The number of audio files directly in `folder` ("8 files" on its row), or `nil` if it can't be read.
    public static func audioFileCount(in folder: URL) -> Int? {
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return nil }
        return items.count(where: isAudio)
    }

    public static func isAudio(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    /// Finder's order: numbers by value, case- and width-insensitive, localized.
    public static func inNameOrder(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedAscending
    }
}
