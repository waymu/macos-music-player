import Foundation
import ImageIO

/// A validated JPEG or PNG image to embed as cover art.
struct ArtworkImage: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case jpeg, png

        var mimeType: String {
            switch self {
            case .jpeg: "image/jpeg"
            case .png: "image/png"
            }
        }
    }

    let data: Data
    let kind: Kind
    let width: Int
    let height: Int
    /// Bits per pixel (FLAC `PICTURE` block "color depth").
    let bitsPerPixel: Int

    /// `nil` unless `data` is a JPEG or PNG that ImageIO can decode.
    init?(_ data: Data) {
        if data.hasBytes([0xFF, 0xD8, 0xFF]) {
            kind = .jpeg
        } else if data.hasBytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            kind = .png
        } else {
            return nil
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0
        else { return nil }
        let depth = properties[kCGImagePropertyDepth] as? Int ?? 8
        let colorModel = properties[kCGImagePropertyColorModel] as? String
        let components = if colorModel == kCGImagePropertyColorModelGray as String {
            1
        } else if colorModel == kCGImagePropertyColorModelCMYK as String {
            4
        } else {
            3
        }
        let alpha = (properties[kCGImagePropertyHasAlpha] as? Bool ?? false) ? 1 : 0
        self.data = data
        self.width = width
        self.height = height
        self.bitsPerPixel = depth * (components + alpha)
    }
}

/// Prepares pasted, dropped or chosen pictures for embedding as cover art.
public enum ArtworkNormalizer {
    /// The longest side of embedded cover art; larger pictures are scaled down (Android uses about 1000 px).
    public static let maxPixelSize = 1400

    /// JPEG or PNG data within ``maxPixelSize`` is kept as is. Any other image ImageIO can read (HEIC, TIFF,
    /// GIF, WebP, …), or a larger one, is scaled down and re-encoded as JPEG (PNG when it has transparency),
    /// since the tag writers accept only JPEG and PNG. `nil` when the data isn't an image.
    public static func normalized(_ data: Data) -> Data? {
        if let image = ArtworkImage(data), max(image.width, image.height) <= maxPixelSize { return data }
        guard let image = ImageDownsampler.thumbnail(from: data, maxPixelSize: maxPixelSize) else { return nil }
        return ImageDownsampler.encode(image)
    }
}
