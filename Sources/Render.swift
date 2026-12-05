import AppKit

// MARK: - Render (development and CI)

/// `RUBIN_RENDER=<dir> buddy`: draws what he looks like to PNG files and exits,
/// without a window on screen. CI uploads them, so a change to the panel or the
/// art can be reviewed from any machine, no Mac or Screen Recording needed.
enum Render {
    /// An NSView drawn offscreen at 2x, the way a Retina display shows it.
    static func write(_ view: NSView, to url: URL, appearance: NSAppearance? = nil) {
        if let appearance { view.appearance = appearance }
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return }
        rep.size = bounds.size
        let draw = {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            view.displayIgnoringOpacity(bounds, in: NSGraphicsContext.current!)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let appearance { appearance.performAsCurrentDrawingAppearance(draw) } else { draw() }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Every animation as a row of frames on paper, the way the app draws them.
    static func frameSheet(_ sprites: SpriteSet, to url: URL, pixel: CGFloat = 4) {
        let names = sprites.animations.keys.sorted()
        let cellW = CGFloat(sprites.pixelWidth) * pixel + 8
        let cellH = CGFloat(sprites.pixelHeight) * pixel + 22
        let columns = sprites.animations.values.map(\.frames.count).max() ?? 1
        let sheet = NSView(frame: NSRect(x: 0, y: 0, width: cellW * CGFloat(columns) + 120,
                                         height: cellH * CGFloat(names.count) + 8))
        sheet.wantsLayer = true
        sheet.layer?.backgroundColor = PAPER.cgColor
        for (row, name) in names.enumerated() {
            let y = sheet.bounds.height - CGFloat(row + 1) * cellH
            let label = NSTextField(labelWithString: name)
            label.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
            label.frame = NSRect(x: 6, y: y + cellH / 2 - 7, width: 110, height: 14)
            sheet.addSubview(label)
            for (column, frame) in (sprites.animations[name]?.frames ?? []).enumerated() {
                let view = SpriteView(frame: NSRect(x: 120 + CGFloat(column) * cellW, y: y + 4,
                    width: CGFloat(sprites.pixelWidth) * pixel, height: CGFloat(sprites.pixelHeight) * pixel))
                view.image = frame.image
                sheet.addSubview(view)
            }
        }
        write(sheet, to: url)
    }

    static func run(to directory: URL, sprites: SpriteSet) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        frameSheet(sprites, to: directory.appendingPathComponent("frames.png"))
        renderScene(to: directory.appendingPathComponent("scene.png"), sprites: sprites)
        for (name, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
            renderPanels(to: directory, suffix: name, sprites: sprites, appearance: appearance)
        }
    }
}
