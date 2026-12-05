import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// MARK: - Speech bubble

final class BubbleView: NSView {
    var text = ""
    var pixel: Double = 3
    var tailX: Double = 20
    var tailDown = true
    var font: NSFont = .monospacedSystemFont(ofSize: 11, weight: .medium)
    /// The wrap width the window was sized against. Laying the text out at any
    /// other width here can pull a word onto the previous line, and then the
    /// height the window was built for no longer matches what's drawn.
    var wrapWidth: Double = 190

    static let tailDepth: Double = 3  // in sprite pixels

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current else { return }
        let p = min(pixel, 2)
        let tail = p * Self.tailDepth
        let cut = p * 3  // soft bevel, while preserving the pixel character

        let body = NSRect(
            x: 0, y: tailDown ? tail : 0, width: bounds.width, height: bounds.height - tail)

        // One path for bubble + tail, so the border comes out uniform on both.
        let path = NSBezierPath()
        let tipY = tailDown ? 0 : bounds.height
        let baseY = tailDown ? body.minY : body.maxY
        let tx = min(max(tailX, body.minX + cut + p * 2), body.maxX - cut - p * 2)

        path.move(to: NSPoint(x: body.minX + cut, y: baseY))
        path.line(to: NSPoint(x: tx - p * 2, y: baseY))
        path.line(to: NSPoint(x: tx, y: tipY))
        path.line(to: NSPoint(x: tx + p * 2, y: baseY))
        path.line(to: NSPoint(x: body.maxX - cut, y: baseY))
        let farY = tailDown ? body.maxY : body.minY
        let step = tailDown ? -cut : cut
        path.line(to: NSPoint(x: body.maxX, y: baseY - step))
        path.line(to: NSPoint(x: body.maxX, y: farY + step))
        path.line(to: NSPoint(x: body.maxX - cut, y: farY))
        path.line(to: NSPoint(x: body.minX + cut, y: farY))
        path.line(to: NSPoint(x: body.minX, y: farY + step))
        path.line(to: NSPoint(x: body.minX, y: baseY - step))
        path.close()

        // Hard edges on the bevels and the tail — this is meant to look drawn
        // on a grid, not vector-smooth.
        ctx.saveGraphicsState()
        ctx.shouldAntialias = true
        PAPER.setFill()
        path.fill()
        // Stroking at 2x width against the path's own clip leaves a border
        // exactly `pixel` thick, all the way around the tail included.
        path.addClip()
        INK.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        ctx.restoreGraphicsState()

        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: INK]
        let size = (text as NSString).boundingRect(
            with: NSSize(width: wrapWidth, height: body.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs
        ).size
        (text as NSString).draw(
            in: NSRect(
                x: body.minX + (body.width - size.width) / 2,
                y: body.minY + (body.height - size.height) / 2,
                width: size.width, height: size.height),
            withAttributes: attrs)
    }
}

final class Bubble {
    private let window: NSWindow
    private let view = BubbleView()
    private var hideWork: DispatchWorkItem?

    private static let maxTextWidth: Double = 260

    init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        window.ignoresMouseEvents = true  // never in the way of a click
        window.contentView = view
    }

    var isVisible: Bool { window.isVisible }

    private var size = NSSize.zero
    private var pixel: Double = 2

    func show(
        _ text: String, over buddy: NSRect, pixel: Double, screen: NSScreen?,
        duration: Double? = nil
    ) {
        let pixel = min(pixel, 2)
        self.pixel = pixel
        let savedSize = preferences.double(forKey: "buddyTextSize")
        let fontSize = savedSize > 0 ? max(13, min(22, savedSize)) : 15
        let font = NSFont(name: "Georgia", size: fontSize)
            ?? .monospacedSystemFont(ofSize: fontSize, weight: .medium)

        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = (text as NSString).boundingRect(
            with: NSSize(width: Self.maxTextWidth, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs
        ).size

        let padX = pixel * 3
        let padY = pixel * 2
        let tail = pixel * BubbleView.tailDepth
        size = NSSize(
            width: (textSize.width + padX * 2 + pixel * 2).rounded(.up),
            height: (textSize.height + padY * 2 + pixel * 2).rounded(.up) + tail)

        view.text = text
        view.setAccessibilityElement(true)
        view.setAccessibilityLabel(text)
        view.pixel = pixel
        view.font = font
        view.wrapWidth = Self.maxTextWidth
        view.needsDisplay = true
        place(over: buddy, screen: screen)
        window.orderFrontRegardless()

        hideWork?.cancel()
        // Dense scripts read slower than their character count suggests: one
        // CJK ideograph is a whole word, and anyone studying the line is
        // reading it three times over (hanzi, romanization, meaning). Those
        // lines linger 14-20s; everything else keeps the quick 3-9s.
        let dense = text.unicodeScalars.contains {
            (0x3400...0x9FFF).contains($0.value)      // CJK ideographs
                || (0x3040...0x30FF).contains($0.value)  // kana
                || (0xAC00...0xD7AF).contains($0.value)  // hangul
        }
        // Spelled out step by step: as one ?? / ?: expression this took Swift
        // 6.4's type-checker past its time limit, and every install builds it.
        let characters = Double(text.count)
        let reading: Double = dense
            ? min(20.0, max(14.0, 3.0 + characters * 0.2))
            : min(9.0, max(3.0, 2.0 + characters * 0.07))
        let seconds = duration ?? reading
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// He moves now — riding a window, hopping to another — and the bubble
    /// goes with him rather than being left talking to an empty spot.
    func follow(_ buddy: NSRect, screen: NSScreen?) {
        guard window.isVisible else { return }
        place(over: buddy, screen: screen)
    }

    private func place(over buddy: NSRect, screen: NSScreen?) {
        let (w, h) = (size.width, size.height)
        let area = (screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let gap = pixel

        // Prefer above him; flip below if there isn't room.
        var tailDown = true
        var y = buddy.maxY + gap
        if y + h > area.maxY {
            tailDown = false
            y = buddy.minY - h - gap
        }
        var x = buddy.midX - w / 2
        x = min(max(x, area.minX + 4), area.maxX - w - 4)

        if view.tailDown != tailDown || view.tailX != buddy.midX - x {
            view.tailDown = tailDown
            view.tailX = buddy.midX - x
            view.needsDisplay = true
        }
        window.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        window.orderOut(nil)
    }
}
