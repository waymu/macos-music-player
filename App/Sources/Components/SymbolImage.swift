import AppKit
import os

/// SF Symbols drawn from bitmaps that are made once per symbol, colour, appearance and scale, for buttons that many
/// views show (the loop lines' − / +, their boxes and Delete). A symbol image's first draw rasterizes it, which a new
/// line paid for each of its buttons (8–16 ms a line, sampled; the 16 ms rule, §8). ``warm(_:for:scale:)`` makes the
/// bitmaps off the main thread after launch, so neither the first line nor the idle main thread pays for them.
nonisolated enum SymbolImage {
    /// Sendable by hand: its only non-Sendable part is an NSColor, which is immutable.
    struct Symbol: Hashable, @unchecked Sendable {
        let name: String
        let pointSize: CGFloat
        let weight: NSFont.Weight
        /// The colour, resolved for the appearance it's drawn in.
        let color: NSColor
        /// Room right of the symbol (a checkbox's gap before its title).
        var gap: CGFloat = 0
    }

    private struct Key: Hashable {
        let symbol: Symbol
        let appearance: NSAppearance.Name
        let scale: CGFloat
    }

    /// Sendable by hand: its images are only reached under `cache`'s lock, and an image isn't changed once it's in.
    private struct Cache: @unchecked Sendable {
        var bitmaps: [Key: CGImage] = [:]
        var images: [Symbol: NSImage] = [:]
    }

    private static let cache = OSAllocatedUnfairLock(initialState: Cache())
    private static let renderer = DispatchQueue(label: "io.github.waymu.abloopplayer.symbols", qos: .utility)

    /// The image for `symbol` (one per symbol): it draws the bitmap for the appearance and scale it's drawn in.
    static func image(_ symbol: Symbol) -> NSImage {
        if let image = cache.withLock({ $0.images[symbol] }) { return image }
        let base = Self.base(symbol)
        let size = NSSize(width: (base?.size.width ?? 0) + symbol.gap, height: base?.size.height ?? 0)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext,
                  let bitmap = bitmap(symbol, appearance: NSAppearance.currentDrawing(), scale: context.userSpaceToDeviceSpaceTransform.a)
            else { return false }
            context.draw(bitmap, in: CGRect(x: rect.minX, y: rect.minY, width: rect.width - symbol.gap, height: rect.height))
            return true
        }
        cache.withLock { $0.images[symbol] = image }
        return image
    }

    /// Makes the bitmaps for `symbols` in `appearance` on a background queue, ready for their first draw.
    static func warm(_ symbols: [Symbol], for appearance: NSAppearance, scale: CGFloat) {
        let name = Self.name(of: appearance)
        renderer.async {
            for symbol in symbols { _ = bitmap(symbol, appearanceName: name, scale: scale) }
        }
    }

    /// Rasterizes AppKit's own symbol `images` off the main thread, at the main screen's scale in the app's appearance, so
    /// their first draw (in the window's first frame) finds them made: their CoreUI glyphs and the images' own cached
    /// representations. Their views draw them as before, so they look exactly the same. Call it before the window shows.
    @MainActor
    static func warm(images: [NSImage]) {
        struct Images: @unchecked Sendable { let images: [NSImage] } // drawn, never changed: NSImage is safe to draw on any thread
        let batch = Images(images: images)
        let name = Self.name(of: NSApp.effectiveAppearance), scale = NSScreen.main?.backingScaleFactor ?? 2
        renderer.async {
            let hints: [NSImageRep.HintKey: Any] = [.ctm: NSAffineTransform(transform: AffineTransform(scale: scale))]
            (NSAppearance(named: name) ?? NSAppearance(named: .aqua))?.performAsCurrentDrawingAppearance {
                for image in batch.images {
                    var rect = NSRect(origin: .zero, size: image.size)
                    _ = image.cgImage(forProposedRect: &rect, context: nil, hints: hints)
                }
            }
        }
    }

    private static func bitmap(_ symbol: Symbol, appearance: NSAppearance, scale: CGFloat) -> CGImage? {
        bitmap(symbol, appearanceName: name(of: appearance), scale: scale)
    }

    /// The bitmap, made here (on whichever thread asks first) if it isn't made yet.
    private static func bitmap(_ symbol: Symbol, appearanceName: NSAppearance.Name, scale: CGFloat) -> CGImage? {
        let key = Key(symbol: symbol, appearance: appearanceName, scale: scale)
        if let bitmap = cache.withLock({ $0.bitmaps[key] }) { return bitmap }
        guard let bitmap = render(symbol, appearanceName: appearanceName, scale: scale) else { return nil }
        cache.withLock { $0.bitmaps[key] = bitmap }
        return bitmap
    }

    private static func name(of appearance: NSAppearance) -> NSAppearance.Name {
        appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) ?? .aqua
    }

    private static func base(_ symbol: Symbol) -> NSImage? {
        NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: symbol.pointSize, weight: symbol.weight))
    }

    /// The symbol filled with its colour as `appearanceName` resolves it, at `scale`, in a bitmap of its own.
    private static func render(_ symbol: Symbol, appearanceName: NSAppearance.Name, scale: CGFloat) -> CGImage? {
        guard let base = base(symbol), let appearance = NSAppearance(named: appearanceName) else { return nil }
        let width = Int((base.size.width * scale).rounded(.up)), height = Int((base.size.height * scale).rounded(.up))
        var bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard width > 0, height > 0, let shape = base.cgImage(forProposedRect: &bounds, context: nil, hints: nil),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        var color = symbol.color.cgColor
        appearance.performAsCurrentDrawingAppearance { color = symbol.color.cgColor }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(shape, in: rect)
        context.setBlendMode(.sourceAtop)
        context.setFillColor(color)
        context.fill(rect)
        return context.makeImage()
    }
}
