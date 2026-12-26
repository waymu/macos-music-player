import Foundation
import Testing
@testable import PlayerCore

/// Pasted or dropped pictures must become something every tag writer accepts (parity T-5).
@Suite("Artwork normalizer")
struct ArtworkNormalizerTests {
    @Test func smallJPEGAndPNGAreKeptAsIs() throws {
        let jpeg = try TestImage.jpeg()
        let png = try TestImage.png()
        #expect(ArtworkNormalizer.normalized(jpeg) == jpeg)
        #expect(ArtworkNormalizer.normalized(png) == png)
    }

    @Test func otherFormatsBecomeJPEG() throws {
        let tiff = try TestImage.tiff()
        #expect(ArtworkImage(tiff) == nil, "the writers reject TIFF")
        let normalized = try #require(ArtworkNormalizer.normalized(tiff))
        let image = try #require(ArtworkImage(normalized))
        #expect(image.kind == .jpeg)
        #expect(image.width == 32)
    }

    @Test func largePicturesAreScaledDown() throws {
        let big = try TestImage.jpeg(width: 3000, height: 1500)
        let image = try #require(ArtworkNormalizer.normalized(big).flatMap(ArtworkImage.init))
        #expect(image.width == ArtworkNormalizer.maxPixelSize)
        #expect(image.height == ArtworkNormalizer.maxPixelSize / 2)
    }

    @Test func nonImagesAreRejected() {
        #expect(ArtworkNormalizer.normalized(Data("not an image".utf8)) == nil)
    }
}
