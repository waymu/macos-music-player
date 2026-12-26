import Foundation
import Testing
@testable import PlayerCore

@Suite("TagWriter – safety and errors")
struct EditingSafetyTests {
    @Test func canEditByExtension() {
        for name in ["a.mp3", "b.FLAC", "c.m4a", "d.M4B", "e.ogg", "f.opus", "g.oga"] {
            #expect(TagWriter.canEdit(URL(fileURLWithPath: "/x/\(name)")), "\(name)")
        }
        for name in ["a.wav", "b.aiff", "c.aif", "d.caf", "h.aac", "i.txt", "noext"] {
            #expect(!TagWriter.canEdit(URL(fileURLWithPath: "/x/\(name)")), "\(name)")
        }
        #expect(TagWriter.editableExtensions.allSatisfy { TagWriter.canEdit(URL(fileURLWithPath: "/x/a.\($0)")) })
    }

    @Test func errorMessagesMatchTheUISpec() {
        #expect(TagWriterError.unsupportedFormat.errorDescription == "This file format doesn’t support editing tags.")
        #expect(TagWriterError.permissionDenied.errorDescription == "You don’t have permission to change this file.")
        #expect(TagWriterError.failed("Reason.").errorDescription == "Reason.")
        #expect(TagWriterError(CocoaError(.fileWriteNoPermission)) == .permissionDenied)
        #expect(TagWriterError(POSIXError(.EACCES)) == .permissionDenied)
        #expect(TagWriterError(TagFormatError.unsupported("x")) == .unsupportedFormat)
    }

    @Test func editNormalization() throws {
        #expect(TagEdit().isEmpty)
        #expect(!TagEdit(title: .some(nil)).isEmpty)
        let edit = try NormalizedEdit(TagEdit(title: "  Hi\n", artist: " ", genres: [" Rock ; pop", "rock", ""], trackNumber: 0, discNumber: 4))
        #expect(edit.title == .set("Hi"))
        #expect(edit.artist == .remove)
        #expect(edit.genres == .set(["Rock", "pop"]))
        #expect(edit.trackNumber == .remove)
        #expect(edit.discNumber == .set(4))
        #expect(try NormalizedEdit(TagEdit(genres: [" ", ","])).genres == .remove)
        #expect(throws: TagWriterError.self) { try NormalizedEdit(TagEdit(trackNumber: 70_000)) }
        #expect(throws: TagWriterError.self) { try NormalizedEdit(TagEdit(artwork: .replace(Data("not an image".utf8)))) }
    }
}

@Suite("TagWriter – safety with files", .enabled(if: Fixtures.isAvailable))
struct EditingFileSafetyTests {
    let writer = TagWriter()

    @Test func wavIsUnsupported() async throws {
        let copy = try EditableCopy(Fixtures.untaggedWav)
        defer { copy.remove() }
        let before = try copy.bytes()
        await #expect(throws: TagWriterError.unsupportedFormat) { try await writer.write(TagEdit(title: "x"), to: copy.url) }
        #expect(try copy.bytes() == before)
    }

    @Test func emptyEditDoesNothing() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        let snapshot = try FileSnapshot(copy.url)
        try await writer.write(TagEdit(), to: copy.url)
        try await writer.write(TagEdit(genres: nil, artwork: .unchanged), to: copy.url)
        #expect(try FileSnapshot(copy.url) == snapshot)
    }

    @Test func readOnlyFileIsPermissionDenied() async throws {
        let copy = try EditableCopy(Fixtures.flacMultiGenre)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.url.path)
            copy.remove()
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: copy.url.path)
        let before = try copy.bytes()
        await #expect(throws: TagWriterError.permissionDenied) { try await writer.write(TagEdit(title: "x"), to: copy.url) }
        #expect(try copy.bytes() == before)
    }

    @Test func readOnlyFolderIsPermissionDenied() async throws {
        let copy = try EditableCopy(Fixtures.m4aWithPlainLyrics)
        let folder = copy.url.deletingLastPathComponent()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            copy.remove()
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let before = try copy.bytes()
        await #expect(throws: TagWriterError.permissionDenied) { try await writer.write(TagEdit(title: "x"), to: copy.url) }
        #expect(try copy.bytes() == before)
    }

    @Test(arguments: [Fixtures.mp3WithSyncedLyrics, Fixtures.flacMultiGenre, Fixtures.m4aWithPlainLyrics])
    func concurrentModificationIsDetected(fixture: URL) async throws {
        let copy = try EditableCopy(fixture)
        defer { copy.remove() }
        let recorder = URLRecorder()
        let changed = Data("changed by another app".utf8)
        let racingWriter = TagWriter(hooks: .init(beforeReplace: { original, temporary in
            await recorder.record(temporary)
            let handle = try FileHandle(forWritingTo: original)
            try handle.seekToEnd()
            try handle.write(contentsOf: changed)
            try handle.close()
        }))
        let before = try copy.bytes()

        await #expect(throws: TagWriterError.fileChanged) { try await racingWriter.write(TagEdit(title: "x"), to: copy.url) }

        #expect(try copy.bytes() == before + changed, "the other app's change is kept, ours is discarded")
        let temporary = try #require(await recorder.urls.first)
        #expect(!FileManager.default.fileExists(atPath: temporary.path), "temporary file deleted")
        #expect(!FileManager.default.fileExists(atPath: temporary.deletingLastPathComponent().path))
    }

    @Test(arguments: [
        (Fixtures.mp3WithSyncedLyrics, 3000), // cut inside the ID3 tag
        (Fixtures.flacMultiGenre, 2000),      // cut inside the PICTURE block
        (Fixtures.m4aWithPlainLyrics, -2000), // drop the end of the trailing moov atom
    ])
    func truncatedFilesFailUntouched(fixture: URL, cut: Int) async throws {
        let full = try Data(contentsOf: fixture)
        let truncated = cut > 0 ? full.prefix(cut) : full.dropLast(-cut)
        let copy = try EditableCopy(contents: Data(truncated), name: fixture.lastPathComponent)
        defer { copy.remove() }
        await #expect {
            try await writer.write(TagEdit(title: "x"), to: copy.url)
        } throws: { error in
            if case .failed = error as? TagWriterError { true } else { false }
        }
        #expect(try copy.bytes() == truncated)
    }

    @Test func garbageFileFailsUntouched() async throws {
        let garbage = Data((0..<50_000).map { UInt8(truncatingIfNeeded: $0 &* 7919 &+ 13) })
        let copy = try EditableCopy(contents: garbage, name: "garbage.mp3")
        defer { copy.remove() }
        await #expect { try await writer.write(TagEdit(title: "x"), to: copy.url) } throws: { error in
            if case .failed = error as? TagWriterError { true } else { false }
        }
        #expect(try copy.bytes() == garbage)
    }

    @Test func invalidArtworkFailsUntouched() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        let before = try copy.bytes()
        await #expect(throws: TagWriterError.failed("The artwork must be a JPEG or PNG image.")) {
            try await writer.write(TagEdit(title: "x", artwork: .replace(Data("GIF89a not supported".utf8))), to: copy.url)
        }
        #expect(try copy.bytes() == before)
    }

    @Test func keepsPermissionsCreationDateAndExtendedAttributes() async throws {
        let copy = try EditableCopy(Fixtures.flacMultiGenre)
        defer { copy.remove() }
        let created = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o640, .creationDate: created], ofItemAtPath: copy.url.path)
        let attribute = Data("kept".utf8)
        let status = copy.url.withUnsafeFileSystemRepresentation { path in
            attribute.withUnsafeBytes { setxattr(path, "dev.simplemusicplayer.test", $0.baseAddress, attribute.count, 0, 0) }
        }
        #expect(status == 0)

        try await writer.write(TagEdit(title: "Kept attributes"), to: copy.url)

        let attributes = try FileManager.default.attributesOfItem(atPath: copy.url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o640)
        #expect(attributes[.creationDate] as? Date == created)
        var buffer = [UInt8](repeating: 0, count: 16)
        let length = copy.url.withUnsafeFileSystemRepresentation { getxattr($0, "dev.simplemusicplayer.test", &buffer, 16, 0, 0) }
        #expect(length == 4 && Data(buffer.prefix(4)) == attribute)
        #expect(try await MetadataReader().read(copy.url).title == "Kept attributes")
    }

    @Test func writesThroughSymbolicLinks() async throws {
        let copy = try EditableCopy(Fixtures.mp3WithSyncedLyrics)
        defer { copy.remove() }
        let link = copy.folder.url.appending(path: "link.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: copy.url)

        try await writer.write(TagEdit(title: "Via link"), to: link)

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == copy.url.path)
        #expect(try await MetadataReader().read(copy.url).title == "Via link")
    }
}
