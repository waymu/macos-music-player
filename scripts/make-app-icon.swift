#!/usr/bin/env swift
// Renders the app icon (full-bleed artwork; macOS applies the rounded-square mask) into the asset catalog.
// Usage: swift scripts/make-app-icon.swift [output .appiconset dir]
import AppKit

let output = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "App/Resources/Assets.xcassets/AppIcon.appiconset"

func render(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    let rect = CGRect(x: 0, y: 0, width: size, height: size)

    // Background: deep purple → violet diagonal gradient (Android brand purple #673AB7).
    let colors = [
        NSColor(srgbRed: 0.27, green: 0.15, blue: 0.63, alpha: 1).cgColor, // #4527A0
        NSColor(srgbRed: 0.40, green: 0.23, blue: 0.72, alpha: 1).cgColor, // #673AB7
        NSColor(srgbRed: 0.58, green: 0.46, blue: 0.80, alpha: 1).cgColor, // #9575CD
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.55, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size, y: size), options: [])

    // Soft top highlight for depth.
    let highlight = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [NSColor(white: 1, alpha: 0.18).cgColor, NSColor(white: 1, alpha: 0).cgColor] as CFArray,
        locations: [0, 1]
    )!
    context.drawRadialGradient(
        highlight, startCenter: CGPoint(x: size * 0.3, y: size * 0.85), startRadius: 0,
        endCenter: CGPoint(x: size * 0.3, y: size * 0.85), endRadius: size * 0.75, options: []
    )

    // Glyph: SF Symbol music note in white with a subtle shadow.
    let config = NSImage.SymbolConfiguration(pointSize: size * 0.52, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let glyph = symbol.size
        let origin = CGPoint(x: (size - glyph.width) / 2 - size * 0.02, y: (size - glyph.height) / 2)
        context.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.03, color: NSColor(white: 0, alpha: 0.25).cgColor)
        symbol.draw(in: CGRect(origin: origin, size: glyph))
    }
    _ = rect
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for (points, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for scale in scales {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! render(pixels: points * scale).write(to: URL(fileURLWithPath: "\(output)/\(name)"))
        images.append(["idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: URL(fileURLWithPath: "\(output)/Contents.json"))
print("Wrote \(images.count) icon images to \(output)")
