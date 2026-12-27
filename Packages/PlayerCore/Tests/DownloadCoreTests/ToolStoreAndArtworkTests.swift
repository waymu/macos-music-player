import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DownloadCore
@testable import DownloadService
@testable import DownloadMetadata

import UniformTypeIdentifiers
@Suite("Tool manifest and store")
struct ToolStoreTests {
    @Test func versionCompare() throws {
        let v = { (text: String) throws -> ToolVersion in try #require(ToolVersion(text)) }
        #expect(try v("2026.12.12") < v("2026.12.22"))
        #expect(try v("2026.12.22") < v("2026.12.22.232701"))
        #expect(try v("2026.12.22.000000") == v("2026.12.22"))
        #expect(try v("2026.9.1") < v("2026.10.1"))
        #expect(try v("v0.19.0") == v("0.19.0"))
        #expect(ToolVersion("latest") == nil)
        #expect(ToolVersion("2026..1") == nil)
        #expect(ToolVersion("") == nil)
    }

    @Test func parsesSHA256Sums() {
        let text = """
        a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90  yt-dlp
        7d5cb645b74e3c3f69b5b3b1c0467851d8d6e597c6edff12f60492a5af09e662 *yt-dlp_macos
        not-a-hash  junk
        DEADBEEF  short
        ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff  yt-dlp_macos
        """
        let sums = SHA256Sums.parse(text)
        #expect(sums["yt-dlp_macos"] == "7d5cb645b74e3c3f69b5b3b1c0467851d8d6e597c6edff12f60492a5af09e662") // first wins
        #expect(sums["yt-dlp"]?.count == 64)
        #expect(sums["junk"] == nil && sums["short"] == nil)
    }

    @Test func releaseTagFromRedirect() throws {
        let url = try #require(URL(string: "https://github.com/yt-dlp/yt-dlp-nightly-builds/releases/tag/2026.12.22.232701"))
        #expect(UpdateChannel.version(fromReleaseURL: url) == "2026.12.22.232701")
        #expect(UpdateChannel.version(fromReleaseURL: try #require(URL(string: "https://github.com/yt-dlp/yt-dlp/releases"))) == nil)
        #expect(UpdateChannel.nightly.assetURL(version: "2026.12.22.232701", asset: "SHA2-256SUMS")?.absoluteString
            == "https://github.com/yt-dlp/yt-dlp-nightly-builds/releases/download/2026.12.22.232701/SHA2-256SUMS")
    }

    @Test func updatePolicy() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(UpdatePolicy.isCheckDue(lastCheck: nil, now: now))
        #expect(!UpdatePolicy.isCheckDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(UpdatePolicy.isCheckDue(lastCheck: now.addingTimeInterval(-25 * 3600), now: now))
        #expect(UpdatePolicy.isCheckDue(lastCheck: now.addingTimeInterval(3 * 3600), now: now)) // clock went back
    }

    @Test func pinnedRuntimeHasBothArchitectures() {
        let runtime = PinnedRuntime.current
        #expect(runtime.assets.keys.sorted() == ["arm64", "x86_64"])
        for asset in runtime.assets.values {
            #expect(asset.sha256.count == 64 && asset.url.scheme == "https" && asset.url.host == "github.com")
        }
        #expect(runtime.assetForThisMac != nil)
    }

    @Test func installSwitchesAtomicallyAndKeepsPrevious() async throws {
        let store = try TemporaryStore()
        defer { store.remove() }
        try await store.install("1.0")
        #expect(store.store.currentVersion(.ytdlp) == "1.0")
        #expect(store.store.executable(.ytdlp) != nil)
        try await store.install("2.0")
        #expect(store.store.currentVersion(.ytdlp) == "2.0")
        #expect(store.store.previousVersion(.ytdlp) == "1.0")
        try await store.install("3.0")
        // Only current and previous are kept.
        let entries = try FileManager.default.contentsOfDirectory(atPath: store.store.folder(.ytdlp).path).sorted()
        #expect(entries == ["2.0", "3.0", "current", "previous"])
        #expect(store.store.size() > 0)
    }

    @Test func failedSelfTestLeavesCurrentUntouched() async throws {
        let store = try TemporaryStore()
        defer { store.remove() }
        try await store.install("1.0")
        await #expect(throws: ToolStore.StoreError.self) { try await store.install("2.0", selfTestPasses: false) }
        #expect(store.store.currentVersion(.ytdlp) == "1.0")
        #expect(store.store.executable(.ytdlp) != nil)
        let entries = try FileManager.default.contentsOfDirectory(atPath: store.store.folder(.ytdlp).path)
        #expect(!entries.contains("2.0") && !entries.contains { $0.hasPrefix(".partial") })
    }

    @Test func rollback() async throws {
        let store = try TemporaryStore()
        defer { store.remove() }
        #expect(throws: ToolStore.StoreError.noPreviousVersion) { try store.store.rollback(.ytdlp) }
        try await store.install("1.0")
        try await store.install("2.0")
        #expect(try store.store.rollback(.ytdlp) == "1.0")
        #expect(store.store.currentVersion(.ytdlp) == "1.0")
        #expect(store.store.previousVersion(.ytdlp) == "2.0")
        try store.store.removeAll()
        #expect(store.store.currentVersion(.ytdlp) == nil)
        #expect(store.store.size() == 0)
    }

    @Test func pruneLeavesAnotherInstallsFreshWorkFolderAlone() async throws {
        let store = try TemporaryStore()
        defer { store.remove() }
        try await store.install("1.0")
        let inProgress = store.store.folder(.ytdlp).appending(path: ".partial-other")
        try FileManager.default.createDirectory(at: inProgress, withIntermediateDirectories: true)
        try await store.install("2.0")
        #expect(FileManager.default.fileExists(atPath: inProgress.path))
    }

    @Test func installRejectsAVersionThatIsntOne() async throws {
        let store = try TemporaryStore()
        defer { store.remove() }
        await #expect(throws: ToolStore.StoreError.invalidVersion("../evil")) { try await store.install("../evil") }
        #expect(store.store.currentVersion(.ytdlp) == nil)
    }

    @Test func reinstallingTheSameVersionReplacesIt() async throws {
        let store = try TemporaryStore()
        defer { store.remove() }
        try await store.install("1.0", contents: "old")
        try await store.install("1.0", contents: "new")
        let binary = try #require(store.store.executable(.ytdlp))
        #expect(try String(contentsOf: binary, encoding: .utf8).contains("new"))
        #expect(store.store.previousVersion(.ytdlp) == nil)
    }

    @Test func checksum() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "smp-sha-\(UUID().uuidString)")
        try Data("hello".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try ToolStore.verify(file, sha256: "2CF24DBA5FB0A30E26E83B2AC5B9E29E1B161E5C1FA7425E73043362938B9824")
        #expect(throws: ToolStore.StoreError.self) { try ToolStore.verify(file, sha256: String(repeating: "0", count: 64)) }
    }
}

/// A ToolStore in a temporary folder, installing small shell scripts as "yt-dlp".
private struct TemporaryStore {
    let root: URL
    let store: ToolStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "smp-toolstore-\(UUID().uuidString)")
        store = ToolStore(root: root.appending(path: "Tools"))
    }

    func install(_ version: String, contents: String = "", selfTestPasses: Bool = true) async throws {
        let staged = root.appending(path: "staged-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho \(version) \(contents)\n".utf8).write(to: staged)
        try await store.install(.ytdlp, version: version, from: staged) { binary in
            #expect(FileManager.default.isExecutableFile(atPath: binary.path))
            if !selfTestPasses { throw CocoaError(.featureUnsupported) }
        }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Suite("ArtworkCropper")
struct ArtworkCropperTests {
    @Test func trimsLetterboxAndCropsSquare() throws {
        // 480×360 "hqdefault": black bars top and bottom around a 480×270 picture with a red square in the middle.
        let data = try TestPicture.png(width: 480, height: 360) { context in
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 480, height: 360))
            context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
            context.fill(CGRect(x: 0, y: 45, width: 480, height: 270))
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 105, y: 45, width: 270, height: 270))
        }
        let jpeg = try #require(ArtworkCropper.squareJPEG(from: data))
        let image = try TestPicture.decode(jpeg)
        #expect(image.width == image.height)
        #expect(image.width == 270)
        let center = try TestPicture.pixel(image, x: 135, y: 135)
        #expect(center.r > 200 && center.g < 60) // the red square, not the black bar
        let corner = try TestPicture.pixel(image, x: 2, y: 2)
        #expect(corner.r > 200) // no black left at the edges
    }

    @Test func capsTheSize() throws {
        let data = try TestPicture.png(width: 2000, height: 1600) { context in
            context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.3, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 2000, height: 1600))
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 900, y: 700, width: 200, height: 200))
        }
        let image = try TestPicture.decode(try #require(ArtworkCropper.squareJPEG(from: data)))
        #expect(image.width == 1200 && image.height == 1200)
    }

    @Test func darkArtworkIsntEaten() throws {
        // A uniformly dark image (all "border") keeps its full extent.
        let data = try TestPicture.png(width: 300, height: 300) { context in
            context.setFillColor(CGColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        }
        let image = try TestPicture.decode(try #require(ArtworkCropper.squareJPEG(from: data)))
        #expect(image.width == 300)
    }

    @Test func rejectsNonImages() {
        #expect(ArtworkCropper.squareJPEG(from: Data("not an image".utf8)) == nil)
        #expect(ArtworkCropper.squareJPEG(from: Data()) == nil)
    }
}

enum TestPicture {
    struct Pixel { var r, g, b: Int }

    static func png(width: Int, height: Int, draw: (CGContext) -> Void) throws -> Data {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.featureUnsupported) }
        draw(context)
        let output = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.featureUnsupported) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.featureUnsupported) }
        return output as Data
    }

    static func decode(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw CocoaError(.featureUnsupported) }
        return image
    }

    /// Top-left origin.
    static func pixel(_ image: CGImage, x: Int, y: Int) throws -> Pixel {
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.featureUnsupported) }
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return Pixel(r: Int(bytes[0]), g: Int(bytes[1]), b: Int(bytes[2]))
    }
}
