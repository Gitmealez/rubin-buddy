import AppKit

// MARK: - Helpers (2.0)
//
// One little apprentice in a Claude-orange cap for every subagent an agent has
// running, standing on his ground line beside him. They live in their own
// child window, like the candle, so they move wherever he goes.

final class HelpersView: NSView {
    /// The helper animation's frames; each is a full canvas with the figure in
    /// its bottom-left corner.
    var frames: [Frame] = [] { didSet { columns = Self.opaqueColumns(frames.map(\.image)) } }
    var count = 0 { didSet { if count != oldValue { syncPhases(); needsDisplay = true } } }
    /// Sprite pixel size, in points.
    var pixel: CGFloat = 4 { didSet { needsDisplay = true } }
    /// Drawn right to left from his side, so the first helper stands closest.
    var growsLeft = true { didSet { needsDisplay = true } }

    static let shownMax = 4
    /// The figure's columns within the canvas, found from the art itself.
    private(set) var columns: ClosedRange<Int> = 0...10
    private var phases: [(frame: Int, ticks: Int)] = []

    var shown: Int { min(count, Self.shownMax) }
    /// Width of one helper plus a pixel of air, in points.
    var helperWidth: CGFloat { CGFloat(columns.count + 1) * pixel }
    var neededWidth: CGFloat { CGFloat(shown) * helperWidth + (count > Self.shownMax ? 8 * pixel : 0) }

    private func syncPhases() {
        // Each newcomer starts a little out of step, so they never bob in unison.
        while phases.count < shown {
            let start = frames.isEmpty ? 0 : (phases.count * 2 + 1) % frames.count
            phases.append((start, phases.count * 5))
        }
        if phases.count > shown { phases.removeLast(phases.count - shown) }
    }

    func step() {
        guard !frames.isEmpty, shown > 0 else { return }
        var changed = false
        for i in phases.indices {
            phases[i].ticks += 1
            if phases[i].ticks >= max(1, frames[phases[i].frame % frames.count].hold) {
                phases[i].ticks = 0
                phases[i].frame = (phases[i].frame + 1) % frames.count
                changed = true
            }
        }
        if changed { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !frames.isEmpty, shown > 0 else { return }
        let canvas = frames[0].image.size
        let source = NSRect(x: CGFloat(columns.lowerBound), y: 0, width: CGFloat(columns.count), height: canvas.height)
        let height = canvas.height * pixel
        for i in 0..<shown {
            let frame = frames[phases.indices.contains(i) ? phases[i].frame % frames.count : 0]
            let offset = CGFloat(i) * helperWidth
            let x = growsLeft ? bounds.width - offset - helperWidth + pixel : offset
            frame.image.draw(
                in: NSRect(x: x, y: 0, width: CGFloat(columns.count) * pixel, height: height),
                from: source, operation: .sourceOver, fraction: 1, respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.none.rawValue])
        }
        if count > Self.shownMax {
            // "+3", small, at the far end of the line.
            let more = "+\(count - Self.shownMax)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: max(10, pixel * 3), weight: .semibold),
                .foregroundColor: Palette.working]
            let size = more.size(withAttributes: attrs)
            let x = growsLeft ? 0 : bounds.width - size.width
            more.draw(at: NSPoint(x: x, y: pixel * 6), withAttributes: attrs)
        }
    }

    /// The columns any frame paints, so the window is only as wide as the
    /// helpers. Falls back to the left eleven columns if the art can't be read.
    static func opaqueColumns(_ images: [NSImage]) -> ClosedRange<Int> {
        var low = Int.max
        var high = Int.min
        for image in images {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let width = cg.width, height = cg.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { continue }
            for y in 0..<height {
                for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 0 {
                    low = min(low, x)
                    high = max(high, x)
                }
            }
        }
        return low <= high ? low...high : 0...10
    }
}

extension Render {
    /// Him knocking, with three helpers, the way it looks on a desktop.
    static func renderScene(to url: URL, sprites: SpriteSet, pixel: CGFloat = 5) {
        let size = NSSize(width: CGFloat(sprites.pixelWidth) * pixel, height: CGFloat(sprites.pixelHeight) * pixel)
        let helpers = HelpersView(frame: .zero)
        helpers.frames = sprites.animations["helper"]?.frames ?? []
        helpers.pixel = pixel
        helpers.count = 3
        let scene = NSView(frame: NSRect(x: 0, y: 0, width: helpers.neededWidth + size.width + 40, height: size.height + 20))
        scene.wantsLayer = true
        scene.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.2, alpha: 1).cgColor
        helpers.frame = NSRect(x: 20, y: 10, width: helpers.neededWidth, height: size.height)
        scene.addSubview(helpers)
        let rick = SpriteView(frame: NSRect(x: 20 + helpers.neededWidth, y: 10, width: size.width, height: size.height))
        rick.image = sprites.animations["knock"]?.frames[1].image ?? sprites.animations["idle"]?.frames.first?.image
        scene.addSubview(rick)
        write(scene, to: url)
    }
}
