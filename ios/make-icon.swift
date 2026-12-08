// Draws the app icon from his real idle frame: paper, and Rick at a whole
// number of pixels per sprite pixel so the art stays crisp.
//
//   swift ios/make-icon.swift      (from the repo root; Mac only)

import AppKit

let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let frame = repo.appendingPathComponent("frames/idle-0.png")
let out = repo.appendingPathComponent("ios/Rick/Assets.xcassets/AppIcon.appiconset/icon.png")

guard let sprite = NSImage(contentsOf: frame),
    let source = sprite.representations.first as? NSBitmapImageRep
else { fatalError("can't read \(frame.path)") }

let side = 1024
// The headroom rows above him are empty; leave them out of the fit.
let headroom = 5
let visible = source.pixelsHigh - headroom
let scale = (side * 78 / 100) / visible  // whole pixels per sprite pixel
let width = source.pixelsWide * scale
let height = source.pixelsHigh * scale

let canvas = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
NSGraphicsContext.current?.imageInterpolation = .none
NSColor(srgbRed: 0.965, green: 0.953, blue: 0.925, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: side, height: side).fill()
// Centre what's visible of him; the empty headroom hangs off the top.
let x = (side - width) / 2
let y = (side - visible * scale) / 2
sprite.draw(in: NSRect(x: x, y: y, width: width, height: height),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false,
            hints: [.interpolation: NSImageInterpolation.none.rawValue])
NSGraphicsContext.restoreGraphicsState()

try! FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
try! canvas.representation(using: .png, properties: [:])!.write(to: out)
print("wrote \(out.path) (\(scale)x)")
