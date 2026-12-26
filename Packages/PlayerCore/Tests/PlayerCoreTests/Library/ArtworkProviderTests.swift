import CoreGraphics
import Foundation
import Testing
@testable import PlayerCore

@Suite("ArtworkProvider", .enabled(if: Fixtures.isAvailable))
struct ArtworkProviderTests {
    /// A provider with its own disk cache; call `cache.remove()` when done.
    private func makeProvider(usesFolderImages: Bool = false) throws -> (ArtworkProvider, TemporaryFolder) {
        let cache = try TemporaryFolder()
        let provider = ArtworkProvider(configuration: .init(diskCacheDirectory: cache.url, usesFolderImages: usesFolderImages))
        return (provider, cache)
    }

    @Test(arguments: [Fixtures.mp3WithSyncedLyrics, Fixtures.m4aWithPlainLyrics, Fixtures.flacMultiGenre])
    func thumbnailIsBoundedBySizeBucket(track: URL) async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        let image = try #require(await provider.image(for: track, maxPixelSize: 100))
        // Covers are 600×600; 100 px rounds up to the 128 px bucket.
        #expect(image.width == 128)
        #expect(image.height == 128)
    }

    @Test func smallSourcesAreNotUpscaled() async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        let image = try #require(await provider.image(for: Fixtures.mp3WithSyncedLyrics, maxPixelSize: 2000))
        #expect(image.width == 600)
    }

    @Test func memoryCacheHitReturnsSameImage() async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        let first = try #require(await provider.image(for: Fixtures.flacMultiGenre, maxPixelSize: 64))
        let second = try #require(await provider.image(for: Fixtures.flacMultiGenre, maxPixelSize: 60))
        #expect(first === second) // 60 and 64 share the 64 px bucket

        await provider.invalidate(Fixtures.flacMultiGenre)
        let third = try #require(await provider.image(for: Fixtures.flacMultiGenre, maxPixelSize: 64))
        #expect(first !== third)
    }

    @Test func concurrentRequestsAreCoalesced() async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        let images = await withTaskGroup(of: CGImage?.self) { group in
            for _ in 0..<20 {
                group.addTask { await provider.image(for: Fixtures.m4aWithPlainLyrics, maxPixelSize: 256) }
            }
            return await group.reduce(into: [CGImage?]()) { $0.append($1) }
        }
        let first = try #require(images.first ?? nil)
        #expect(images.allSatisfy { $0 === first })
    }

    @Test func diskCacheIsReusedByANewProvider() async throws {
        let cache = try TemporaryFolder()
        defer { cache.remove() }
        let configuration = ArtworkProvider.Configuration(diskCacheDirectory: cache.url)
        let first = try #require(await ArtworkProvider(configuration: configuration).image(for: Fixtures.mp3WithSyncedLyrics, maxPixelSize: 96))
        let files = try FileManager.default.subpathsOfDirectory(atPath: cache.url.path).filter { $0.count > 3 }
        #expect(files.count == 1)

        let second = try #require(await ArtworkProvider(configuration: configuration).image(for: Fixtures.mp3WithSyncedLyrics, maxPixelSize: 96))
        #expect(second.width == first.width)

        // Trimming to zero evicts everything.
        await ArtworkProvider(configuration: configuration).trimDiskCache(toBytes: 0)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: cache.url.path).filter { $0.count > 3 }.isEmpty)
    }

    @Test func tracksWithoutArtworkReturnNil() async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        #expect(await provider.image(for: Fixtures.untaggedWav, maxPixelSize: 128) == nil)
        #expect(await provider.image(for: Fixtures.untaggedMp3, maxPixelSize: 128) == nil)
        #expect(await provider.image(for: URL(fileURLWithPath: "/nonexistent.mp3"), maxPixelSize: 128) == nil)
        #expect(await provider.artworkData(for: Fixtures.untaggedWav) == nil)
    }

    @Test func artworkDataIsFullSizeImage() async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        let data = try #require(await provider.artworkData(for: Fixtures.m4aWithPlainLyrics))
        let image = try #require(ImageDownsampler.thumbnail(from: data, maxPixelSize: 10_000))
        #expect(image.width == 600)
    }

    @Test func folderImageFallbackIsOptIn() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let track = try folder.copyFixture("Unsorted/untitled jam.mp3", to: "Album/jam.mp3")
        try folder.copyFixture("Aurora Fields/Northern Lights (2019)/cover.png", to: "Album/Cover.PNG")

        let (plain, plainCache) = try makeProvider()
        defer { plainCache.remove() }
        #expect(await plain.image(for: track, maxPixelSize: 64) == nil)

        let (withFolder, folderCache) = try makeProvider(usesFolderImages: true)
        defer { folderCache.remove() }
        let image = try #require(await withFolder.image(for: track, maxPixelSize: 64))
        #expect(image.width == 64)
        #expect(await withFolder.artworkData(for: track) != nil)
    }

    @Test func folderImagePreference() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        for name in ["album.jpg", "front.jpeg", "Folder.png", "cover.gif", "song.mp3"] {
            try folder.write("x", to: name)
        }
        let track = folder.url.appending(path: "song.mp3")
        #expect(ArtworkProvider.folderImageURL(for: track)?.lastPathComponent == "Folder.png")
    }

    @Test func sizeBuckets() {
        #expect(ArtworkProvider.sizeBucket(for: 1) == 32)
        #expect(ArtworkProvider.sizeBucket(for: 64) == 64)
        #expect(ArtworkProvider.sizeBucket(for: 65) == 96)
        #expect(ArtworkProvider.sizeBucket(for: 600) == 768)
        #expect(ArtworkProvider.sizeBucket(for: 10_000) == 2048)
    }

    @Test func loadsAreCappedAndCancelledWhenNobodyWaits() async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        let files = try FileManager.default.subpathsOfDirectory(atPath: Fixtures.root.path)
            .filter { ["mp3", "m4a", "flac"].contains(($0 as NSString).pathExtension) }
            .map(Fixtures.url)
        await withTaskGroup(of: Void.self) { group in
            for url in files { group.addTask { _ = await provider.image(for: url, maxPixelSize: 200) } }
        }
        #expect(await provider.peakConcurrentLoads <= ArtworkProvider.maxConcurrentLoads)
        #expect(await provider.inFlightCount == 0)

        // A request whose caller goes away is cancelled and leaves nothing behind.
        let request = Task { await provider.image(for: Fixtures.flacMultiGenre, maxPixelSize: 1_000) }
        request.cancel()
        #expect(await request.value == nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await provider.inFlightCount == 0)
    }

    @Test func stampsAndInvalidationKeyTheMemoryCache() async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        let url = Fixtures.mp3WithSyncedLyrics
        let old = FileStamp(size: 1, modifiedAt: .distantPast)
        let new = FileStamp(size: 2, modifiedAt: .now)
        let first = try #require(await provider.image(for: url, stamp: old, maxPixelSize: 64))
        #expect(await provider.image(for: url, stamp: old, maxPixelSize: 64) === first)
        #expect(await provider.image(for: url, stamp: new, maxPixelSize: 64) !== first) // edited file: new entry
        await provider.invalidate(url)
        #expect(await provider.image(for: url, stamp: old, maxPixelSize: 64) !== first)
    }

    @Test func trackConvenienceSkipsTracksWithoutArtwork() async throws {
        let (provider, cache) = try makeProvider()
        defer { cache.remove() }
        let track = Track(
            id: 1, url: Fixtures.mp3WithSyncedLyrics, metadata: TrackMetadata(duration: 1, hasArtwork: false),
            stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast
        )
        #expect(await provider.image(for: track, maxPixelSize: 64) == nil)
    }
}
