import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PlayerCore

/// A fixture copied into its own temporary folder (fixtures themselves are never written to).
struct EditableCopy {
    let folder: TemporaryFolder
    let url: URL

    init(_ fixture: URL, name: String? = nil) throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: name ?? fixture.lastPathComponent)
        try FileManager.default.copyItem(at: fixture, to: url)
    }

    /// A new file in its own temporary folder.
    init(contents: Data, name: String) throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: name)
        try contents.write(to: url)
    }

    func bytes() throws -> Data {
        try Data(contentsOf: url)
    }

    func remove() {
        folder.remove()
    }
}

enum TagTestError: Error {
    case imageEncoding, malformedFixture(String), toolFailed(String)
}

/// Images generated in-test with CoreGraphics + ImageIO.
enum TestImage {
    static func png(width: Int = 64, height: Int = 48, red: CGFloat = 0.9) throws -> Data {
        try encode(width: width, height: height, red: red, type: .png)
    }

    static func jpeg(width: Int = 80, height: Int = 80, red: CGFloat = 0.2) throws -> Data {
        try encode(width: width, height: height, red: red, type: .jpeg)
    }

    static func tiff(width: Int = 32, height: Int = 32) throws -> Data {
        try encode(width: width, height: height, red: 0.5, type: .tiff)
    }

    private static func encode(width: Int, height: Int, red: CGFloat, type: UTType) throws -> Data {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw TagTestError.imageEncoding }
        context.setFillColor(CGColor(red: red, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 3))
        let output = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
        else { throw TagTestError.imageEncoding }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw TagTestError.imageEncoding }
        return output as Data
    }
}

/// Extracts the audio payload of a file to prove it wasn't touched.
enum AudioPayload {
    /// MP3: the bytes after the ID3v2 tag, without a trailing ID3v1 tag.
    static func mp3(_ data: Data) throws -> Data {
        let start = try ID3v2Tag.totalSize(header: data.prefix(10)) ?? 0
        let hasID3v1 = data.count >= start + 128 && data.suffix(128).hasBytes(Array("TAG".utf8))
        return data.subdata(in: start..<(data.count - (hasID3v1 ? 128 : 0)))
    }

    /// FLAC: the bytes after the last metadata block.
    static func flac(_ data: Data) throws -> Data {
        try data.subdata(in: flacAudioStart(data)..<data.count)
    }

    static func flacAudioStart(_ data: Data) throws -> Int {
        var offset = try ID3v2Tag.totalSize(header: data.prefix(10)) ?? 0
        guard data.hasBytes(Array("fLaC".utf8), at: offset) else { throw TagTestError.malformedFixture("no fLaC") }
        offset += 4
        while true {
            let header = [UInt8](data[offset..<offset + 4])
            offset += 4 + (Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3]))
            if header[0] & 0x80 != 0 { return offset }
        }
    }

    /// FLAC metadata blocks (type, body) in file order.
    static func flacBlocks(_ data: Data) throws -> [FLACTagWriter.Block] {
        var offset = try ID3v2Tag.totalSize(header: data.prefix(10)) ?? 0
        offset += 4
        var blocks: [FLACTagWriter.Block] = []
        while true {
            let header = [UInt8](data[offset..<offset + 4])
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            blocks.append(.init(type: header[0] & 0x7F, body: data.subdata(in: offset + 4..<offset + 4 + length)))
            offset += 4 + length
            if header[0] & 0x80 != 0 { return blocks }
        }
    }

    /// The decoded-format description and every compressed sample of an MP4's audio track.
    struct MP4Samples: Equatable {
        var formatID: AudioFormatID
        var sampleRate: Double
        var channels: UInt32
        var framesPerPacket: UInt32
        var magicCookie: Data
        var sampleCount: Int
        var bytes: Data
        var duration: Double
    }

    static func mp4(_ url: URL) async throws -> MP4Samples {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let format = try #require(try await track.load(.formatDescriptions).first)
        let basic = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee)
        var cookieSize = 0
        let cookie = CMAudioFormatDescriptionGetMagicCookie(format, sizeOut: &cookieSize)
        let read = try await compressedSamples(of: track, in: asset)
        #expect(read.started && read.completed && read.copiesSucceeded)
        let (bytes, count) = (read.bytes, read.count)
        return MP4Samples(
            formatID: basic.mFormatID, sampleRate: basic.mSampleRate, channels: basic.mChannelsPerFrame,
            framesPerPacket: basic.mFramesPerPacket,
            magicCookie: cookie.map { Data(bytes: $0, count: cookieSize) } ?? Data(),
            sampleCount: count, bytes: bytes, duration: try await asset.load(.duration).seconds
        )
    }

    /// Every compressed sample of `track`. `copyNextSampleBuffer` blocks while CoreMedia reads, so the loop runs on a
    /// dispatch thread (GCD adds threads when its threads block; the cooperative pool can't): three tests blocked in it
    /// at once took every concurrency thread of a 3-core CI runner and deadlocked the suite (run 51961884130).
    private static func compressedSamples(of track: AVAssetTrack, in asset: AVURLAsset) async throws
        -> (bytes: Data, count: Int, started: Bool, completed: Bool, copiesSucceeded: Bool) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    let reader = try AVAssetReader(asset: asset)
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                    reader.add(output)
                    let started = reader.startReading()
                    var bytes = Data()
                    var count = 0
                    var copiesSucceeded = true
                    while let buffer = output.copyNextSampleBuffer() { // blocking-ok: on a GCD thread (see above)
                        count += CMSampleBufferGetNumSamples(buffer)
                        guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                        let length = CMBlockBufferGetDataLength(block)
                        var chunk = Data(count: length)
                        let status = chunk.withUnsafeMutableBytes { pointer in
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: pointer.baseAddress!)
                        }
                        copiesSucceeded = copiesSucceeded && status == noErr
                        bytes.append(chunk)
                    }
                    return (bytes, count, started, reader.status == .completed, copiesSucceeded)
                })
            }
        }
    }

    /// Top-level MP4 atoms as (type, range).
    static func mp4Atoms(_ url: URL) throws -> [MP4TopLevelAtom] {
        try MP4TopLevelAtom.list(in: SourceFile(url: url)).atoms
    }

    /// The `ilst` items of an MP4 file.
    static func mp4Items(_ url: URL) throws -> [MP4Box] {
        let data = try Data(contentsOf: url)
        let atom = try #require(try mp4Atoms(url).first { $0.type == "moov" })
        let moov = try MP4Box(type: "moov", content: data.subdata(in: Int(atom.range.lowerBound) + atom.headerSize..<Int(atom.range.upperBound)))
        let udta = try #require(moov.children?.first { $0.type == "udta" })
        let meta = try #require(udta.children?.first { $0.type == "meta" })
        let ilst = try #require(meta.children?.first { $0.type == "ilst" })
        return ilst.children ?? []
    }
}

/// Optional command-line tools (Homebrew ffmpeg) for extra cross-checks; tests skip when absent.
enum MediaTools {
    static let ffprobe = "/opt/homebrew/bin/ffprobe"
    static let ffmpeg = "/opt/homebrew/bin/ffmpeg"

    static var hasFFprobe: Bool { FileManager.default.isExecutableFile(atPath: ffprobe) }
    static var hasFFmpeg: Bool { FileManager.default.isExecutableFile(atPath: ffmpeg) }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit() // blocking-ok: waits only for an external process, which needs none of our threads
        guard process.terminationStatus == 0 else { throw TagTestError.toolFailed(arguments.joined(separator: " ")) }
        return output
    }

    /// Container-level tags as ffprobe sees them (keys lower-cased).
    static func ffprobeTags(_ url: URL) throws -> [String: String] {
        let output = try run(ffprobe, ["-v", "error", "-show_entries", "format_tags", "-of", "json", url.path])
        let json = try JSONSerialization.jsonObject(with: output) as? [String: Any]
        let tags = (json?["format"] as? [String: Any])?["tags"] as? [String: String] ?? [:]
        return Dictionary(tags.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    /// Decodes the whole file with ffmpeg (fails on corrupt audio).
    static func ffmpegDecodes(_ url: URL) -> Bool {
        (try? run(ffmpeg, ["-v", "error", "-xerror", "-i", url.path, "-f", "null", "-"])) != nil
    }
}

/// Collects a URL passed to a test hook.
actor URLRecorder {
    private(set) var urls: [URL] = []

    func record(_ url: URL) {
        urls.append(url)
    }
}

/// An edit that sets every field (with non-ASCII text).
func fullEdit(artwork: Data) -> TagEdit {
    TagEdit(
        title: "Été Indien", artist: "Zoë Laurent", album: "Ünïcødé — 日本語", albumArtist: "Ça Va Records",
        genres: ["Chanson", "Pop", "Hip-Hop/Rap", "R&B"], trackNumber: 3, discNumber: 2,
        comment: "Комментарий: “quoted” ✓", lyrics: sampleLRC, artwork: .replace(artwork)
    )
}

/// An edit that removes every field.
let clearingEdit = TagEdit(
    title: .some(nil), artist: "", album: .some(nil), albumArtist: "  ", genres: [], trackNumber: .some(nil),
    discNumber: 0, comment: .some(nil), lyrics: .some(nil), artwork: .remove
)

let sampleLRC = "[ti:Été]\n[00:01.00]Première ligne\n[00:04.50]Second line — ✓\n\n[00:09.00][00:12.00]日本語の歌詞"
