import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns a YouTube thumbnail into square cover art: black letterbox/pillarbox bars trimmed, center-cropped to a
/// square, scaled down to at most ``maxSide`` pixels and encoded as JPEG (quality 0.9). Decodes anything ImageIO
/// reads, including WebP.
public enum ArtworkCropper {
    public static let maxSide = 1200

    /// The square JPEG, or `nil` if `data` isn't a decodable image.
    public static func squareJPEG(from data: Data, maxSide: Int = maxSide) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        let content = contentRect(of: image)
        let side = min(content.width, content.height)
        guard side >= 1 else { return nil }
        let square = CGRect(x: content.midX - side / 2, y: content.midY - side / 2, width: side, height: side).integral
        guard let cropped = image.cropping(to: square) else { return nil }
        let outputSide = min(Int(square.width), maxSide)
        guard let scaled = scale(cropped, to: outputSide) else { return nil }
        return encodeJPEG(scaled)
    }

    /// The image without letterbox/pillarbox bars: near-black rows/columns at opposite edges, of about equal size and
    /// under 40 % of the side each. Anything else (a solid-colour background, an all-dark cover) is left alone.
    static func contentRect(of image: CGImage) -> CGRect {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let pixels = RGBAPixels(image) else { return full }
        let w = pixels.width, h = pixels.height
        let isBarRow: (Int) -> Bool = { y in stride(from: 0, to: w, by: max(1, w / 64)).allSatisfy { pixels[$0, y].isNearBlack } }
        let isBarColumn: (Int) -> Bool = { x in stride(from: 0, to: h, by: max(1, h / 64)).allSatisfy { pixels[x, $0].isNearBlack } }
        let (top, bottom) = bars(count: h, isBar: isBarRow)
        let (left, right) = bars(count: w, isBar: isBarColumn)
        // Pixel rows are top-down; CGImage cropping uses the same orientation.
        return CGRect(x: left, y: top, width: w - left - right, height: h - top - bottom)
    }

    /// Sizes of the bars at both ends of one dimension, or (0, 0) if they aren't a plausible letterbox.
    private static func bars(count: Int, isBar: (Int) -> Bool) -> (Int, Int) {
        let limit = count * 2 / 5
        var start = 0, end = 0
        while start < limit, isBar(start) { start += 1 }
        while end < limit, isBar(count - 1 - end) { end += 1 }
        guard start > 0, end > 0, start < limit, end < limit, abs(start - end) <= max(4, count / 20) else { return (0, 0) }
        return (start, end)
    }

    private static func scale(_ image: CGImage, to side: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }

    private static func encodeJPEG(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// An image redrawn into 8-bit RGBA for border detection.
private struct RGBAPixels {
    struct Pixel {
        var r, g, b: Int
        /// Black allowing for JPEG noise.
        var isNearBlack: Bool { max(r, g, b) <= 40 }
    }

    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width * height <= 16_000_000 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        bytes = pixels
    }

    /// Row 0 is the top of the image.
    subscript(x: Int, y: Int) -> Pixel {
        let offset = (y * width + x) * 4
        return Pixel(r: Int(bytes[offset]), g: Int(bytes[offset + 1]), b: Int(bytes[offset + 2]))
    }
}
