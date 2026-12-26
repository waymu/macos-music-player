import Foundation

/// File names for downloaded songs: `<Artist> - <Title>.m4a`, or `<Title>.m4a` without an artist.
public enum FilenameSanitizer {
    /// Longest base name in UTF-8 bytes (leaves room for " (99).m4a" under the 255-byte file-name limit).
    public static let maxBaseNameBytes = 200

    /// The sanitized base name (no extension). Never empty: falls back to `fallback`.
    public static func baseName(artist: String?, title: String?, fallback: String = "Untitled") -> String {
        let artist = TextNormalizer.normalize(artist)
        let title = TextNormalizer.normalize(title)
        let raw = [artist, title].compactMap(\.self).joined(separator: " - ")
        let sanitized = sanitize(raw)
        return sanitized.isEmpty ? sanitize(fallback).nonEmpty ?? "Untitled" : sanitized
    }

    /// Replaces `/` and `:` with "-", drops control characters, trims leading/trailing dots and spaces, applies NFC
    /// and truncates to ``maxBaseNameBytes`` UTF-8 bytes on a character boundary.
    public static func sanitize(_ name: String) -> String {
        var text = name.precomposedStringWithCanonicalMapping
        text = String(text.unicodeScalars.map { scalar -> String in
            if scalar == "/" || scalar == ":" { return "-" }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { return " " }
            if scalar.properties.generalCategory == .control { return "" }
            return String(scalar)
        }.joined())
        text = TextNormalizer.normalize(text) ?? ""
        text = trimDotsAndSpaces(text)
        if text.utf8.count > maxBaseNameBytes {
            var truncated = ""
            for character in text {
                if truncated.utf8.count + String(character).utf8.count > maxBaseNameBytes { break }
                truncated.append(character)
            }
            text = trimDotsAndSpaces(truncated)
        }
        return text
    }

    /// A URL in `folder` that doesn't exist yet: `Name.m4a`, `Name (2).m4a`, `Name (3).m4a`, … Never overwrites.
    public static func uniqueURL(in folder: URL, baseName: String, fileExtension: String = "m4a",
                                 exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let first = folder.appending(path: "\(baseName).\(fileExtension)", directoryHint: .notDirectory)
        guard exists(first) else { return first }
        var counter = 2
        while true {
            let candidate = folder.appending(path: "\(baseName) (\(counter)).\(fileExtension)", directoryHint: .notDirectory)
            if !exists(candidate) { return candidate }
            counter += 1
        }
    }

    private static func trimDotsAndSpaces(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
