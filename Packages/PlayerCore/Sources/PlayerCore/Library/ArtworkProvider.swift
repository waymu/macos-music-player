import CoreGraphics
import Foundation

/// Loads track artwork for display: embedded images, downsampled with ImageIO and cached in memory and
/// on disk. Safe to call from any context; concurrent requests for the same image share one load.
///
/// Like the Android app, artwork comes from the file's embedded picture. Folder images (`cover.jpg`,
/// `folder.png`, …) are an opt-in fallback (``Configuration/usesFolderImages``).
public actor ArtworkProvider {
    public struct Configuration: Sendable {
        /// Where thumbnails are cached; `nil` disables the disk cache.
        public var diskCacheDirectory: URL?
        /// Memory cache budget in bytes of decoded pixels.
        public var memoryCostLimit: Int
        /// Fall back to an image file next to the track when it has no embedded artwork.
        public var usesFolderImages: Bool

        public init(
            diskCacheDirectory: URL? = Configuration.defaultDiskCacheDirectory,
            memoryCostLimit: Int = 64 << 20, usesFolderImages: Bool = false
        ) {
            self.diskCacheDirectory = diskCacheDirectory
            self.memoryCostLimit = memoryCostLimit
            self.usesFolderImages = usesFolderImages
        }

        /// `~/Library/Caches/<bundle id>/Artwork` (inside the container when sandboxed).
        public static var defaultDiskCacheDirectory: URL {
            URL.cachesDirectory
                .appending(path: Bundle.main.bundleIdentifier ?? Log.subsystem, directoryHint: .isDirectory)
                .appending(path: "Artwork", directoryHint: .isDirectory)
        }
    }

    /// Thumbnail sizes are rounded up to one of these (pixels) so nearby view sizes share cache entries.
    public static let sizeBuckets = [32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048]

    private let configuration: Configuration
    private let reader = MetadataReader()
    private let disk: ArtworkDiskCache?
    private let memory = NSCache<NSString, CacheEntry>()
    private var inFlight: [String: Task<CGImage?, Never>] = [:]

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        disk = configuration.diskCacheDirectory.map(ArtworkDiskCache.init(directory:))
        memory.totalCostLimit = configuration.memoryCostLimit
    }

    /// The track's artwork, downsampled so its longer side is at most ``sizeBucket(for:)`` of `maxPixelSize`
    /// (never upscaled). Pass the view size in pixels (points × display scale). `nil` if there is no artwork.
    public func image(for trackURL: URL, maxPixelSize: Int) async -> CGImage? {
        let size = Self.sizeBucket(for: maxPixelSize)
        let path = trackURL.libraryPath
        let key = Self.memoryKey(path: path, size: size)
        if let entry = memory.object(forKey: key as NSString) { return entry.image }
        if let task = inFlight[key] { return await task.value }

        let task = Task { [reader, disk, configuration] in
            await Self.loadImage(trackURL, path: path, size: size, reader: reader, disk: disk,
                                 usesFolderImages: configuration.usesFolderImages)
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        memory.setObject(CacheEntry(image), forKey: key as NSString, cost: image.map { $0.bytesPerRow * $0.height } ?? 1)
        return image
    }

    /// The full-size artwork bytes (JPEG/PNG) for Now Playing or the tag editor; not cached.
    public nonisolated func artworkData(for trackURL: URL) async -> Data? {
        if let data = try? await reader.artworkData(trackURL) { return data }
        guard configuration.usesFolderImages, let url = Self.folderImageURL(for: trackURL) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Forgets cached images of a track, e.g. after its artwork was edited in the app.
    /// (Disk entries are keyed by the file's stamp, so a changed file misses them anyway.)
    public func invalidate(_ trackURL: URL) {
        let path = trackURL.libraryPath
        for size in Self.sizeBuckets {
            memory.removeObject(forKey: Self.memoryKey(path: path, size: size) as NSString)
        }
    }

    /// Clears the memory and disk caches.
    public func removeAllCachedImages() {
        memory.removeAllObjects()
        disk?.removeAll()
    }

    /// Evicts least recently used thumbnails until the disk cache is at most `maxBytes`. Call occasionally,
    /// e.g. at launch.
    public nonisolated func trimDiskCache(toBytes maxBytes: Int = 256 << 20) async {
        disk?.trim(toBytes: maxBytes)
    }

    /// The bucket `maxPixelSize` is rounded up to (clamped to the largest bucket).
    public static func sizeBucket(for maxPixelSize: Int) -> Int {
        sizeBuckets.first { $0 >= maxPixelSize } ?? sizeBuckets[sizeBuckets.count - 1]
    }

    // MARK: Loading (off the actor)

    private static func loadImage(
        _ url: URL, path: String, size: Int, reader: MetadataReader, disk: ArtworkDiskCache?, usesFolderImages: Bool
    ) async -> CGImage? {
        guard let stamp = FileStamp(contentsOf: url) else { return nil }
        let diskKey = ArtworkDiskCache.key(path: path, stamp: stamp, size: size)
        if let image = disk?.image(for: diskKey) { return image }

        if let data = try? await reader.artworkData(url), let image = ImageDownsampler.thumbnail(from: data, maxPixelSize: size) {
            disk?.store(image, for: diskKey)
            return image
        }
        // Folder images are cheap to downsample straight from the file and may change independently of the
        // track, so they're only cached in memory.
        guard usesFolderImages, let imageURL = folderImageURL(for: url) else { return nil }
        return ImageDownsampler.thumbnail(contentsOf: imageURL, maxPixelSize: size)
    }

    /// Folder image names, in order of preference (case-insensitive, `.jpg`/`.jpeg`/`.png`).
    static let folderImageNames = ["cover", "folder", "front", "album"]

    static func folderImageURL(for trackURL: URL) -> URL? {
        let folder = trackURL.deletingLastPathComponent()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        let candidates = names.compactMap { name -> (rank: Int, name: String)? in
            let lowercased = name.lowercased() as NSString
            guard ["jpg", "jpeg", "png"].contains(lowercased.pathExtension),
                  let rank = folderImageNames.firstIndex(of: lowercased.deletingPathExtension) else { return nil }
            return (rank, name)
        }
        return candidates.min { $0.rank < $1.rank }.map { folder.appending(path: $0.name) }
    }

    private static func memoryKey(path: String, size: Int) -> String {
        "\(size)|\(path)"
    }
}

/// Memory cache value; `image == nil` remembers that a track has no artwork.
private final class CacheEntry {
    let image: CGImage?
    init(_ image: CGImage?) { self.image = image }
}
