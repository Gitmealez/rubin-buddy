import AppKit

// MARK: - Controls for the 2.0 panels
//
// Drawn by hand rather than stock bezels: they match his paper-and-ink look in
// light and dark, and they draw the same offscreen, so RUBIN_RENDER shows the
// panels exactly as you'd see them.

enum Palette {
    /// Claude orange: work in progress.
    static let working = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    /// A warmer red for "needs you".
    static let waiting = NSColor(srgbRed: 0.77, green: 0.28, blue: 0.18, alpha: 1)
    /// Done and ready to look at.
    static let ready = NSColor(srgbRed: 0.33, green: 0.56, blue: 0.38, alpha: 1)
    static let quiet = NSColor.tertiaryLabelColor

    static func color(for phase: String?) -> NSColor {
        switch phase {
        case "waiting": return waiting
        case "working": return working
        case "ready": return ready
        default: return quiet
        }
    }

    /// The paper his thoughts are written on: warm in light mode, a soft
    /// charcoal in dark.
    static var card: NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.18, green: 0.17, blue: 0.16, alpha: 1)
                : NSColor(srgbRed: 0.965, green: 0.953, blue: 0.925, alpha: 1)
        }
    }

    static var tile: NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.045)
        }
    }

    static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let copy = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        return copy
    }

    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }
}

/// A button drawn as a soft tile (icon over a title and a small subtitle), a
/// bare icon, or a text link.
final class TileButton: NSControl {
    enum Style { case tile, icon, link, pill }

    var style: Style = .tile { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var title = "" { didSet { setAccessibilityLabel(title); invalidateIntrinsicContentSize(); needsDisplay = true } }
    var subtitle = "" { didSet { needsDisplay = true } }
    var symbolName: String? { didSet { needsDisplay = true } }
    /// On: a sit or a quiet hour in progress. Drawn tinted.
    var isOn = false { didSet { needsDisplay = true } }
    var tint: NSColor = Palette.working { didSet { needsDisplay = true } }
    var onPress: (() -> Void)?

    private var hovering = false { didSet { needsDisplay = true } }
    private var pressing = false { didSet { needsDisplay = true } }

    convenience init(_ style: Style, title: String, subtitle: String = "", symbol: String? = nil,
                     onPress: (() -> Void)? = nil) {
        self.init(frame: .zero)
        self.style = style
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbol
        self.onPress = onPress
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        translatesAutoresizingMaskIntoConstraints = false
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var intrinsicContentSize: NSSize {
        switch style {
        case .tile: return NSSize(width: NSView.noIntrinsicMetric, height: 68)
        case .icon: return NSSize(width: 30, height: 30)
        case .pill:
            let width = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width
            return NSSize(width: ceil(width) + 16, height: 20)
        case .link:
            let width = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
            return NSSize(width: ceil(width) + 4, height: 22)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false; pressing = false }
    override func mouseDown(with event: NSEvent) { if isEnabled { pressing = true } }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressing = false
        if inside, isEnabled { press() }
    }
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " || event.keyCode == 36 { press() } else { super.keyDown(with: event) }
    }
    override func accessibilityPerformPress() -> Bool { press(); return true }

    private func press() {
        onPress?()
        if let action { NSApp.sendAction(action, to: target, from: self) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = isEnabled ? NSColor.labelColor : NSColor.tertiaryLabelColor
        switch style {
        case .tile:
            let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
            (isOn ? tint.withAlphaComponent(0.16) : Palette.tile).setFill()
            shape.fill()
            if hovering || pressing {
                NSColor.labelColor.withAlphaComponent(pressing ? 0.10 : 0.05).setFill()
                shape.fill()
            }
            if isOn {
                tint.withAlphaComponent(0.55).setStroke()
                shape.lineWidth = 1
                shape.stroke()
            }
            if let name = symbolName, let image = Palette.symbol(name, size: 15, weight: .medium) {
                let tinted = Palette.tinted(image, isOn ? tint : ink)
                let origin = NSPoint(x: 12, y: 11)
                tinted.draw(in: NSRect(origin: origin, size: image.size), from: .zero, operation: .sourceOver,
                            fraction: 1, respectFlipped: true, hints: nil)
            }
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: ink]
            (title as NSString).draw(at: NSPoint(x: 12, y: 33), withAttributes: titleAttrs)
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
            (subtitle as NSString).draw(at: NSPoint(x: 12, y: 49), withAttributes: subAttrs)
        case .icon:
            if hovering || pressing || isOn {
                let shape = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
                (isOn ? tint.withAlphaComponent(0.16) : NSColor.labelColor.withAlphaComponent(pressing ? 0.12 : 0.07)).setFill()
                shape.fill()
            }
            if let name = symbolName, let image = Palette.symbol(name, size: 13, weight: .medium) {
                let tinted = Palette.tinted(image, isOn ? tint : NSColor.secondaryLabelColor)
                let rect = NSRect(x: (bounds.width - image.size.width) / 2, y: (bounds.height - image.size.height) / 2,
                                  width: image.size.width, height: image.size.height)
                tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        case .pill:
            let shape = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
            tint.withAlphaComponent(hovering ? 0.22 : 0.14).setFill()
            shape.fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: tint]
            let size = (title as NSString).size(withAttributes: attrs)
            (title as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                                     withAttributes: attrs)
        case .link:
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: hovering ? NSColor.labelColor : NSColor.secondaryLabelColor,
                .underlineStyle: hovering ? NSUnderlineStyle.single.rawValue : 0]
            let size = (title as NSString).size(withAttributes: attrs)
            (title as NSString).draw(at: NSPoint(x: 2, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        }
    }
}

/// A checkbox with a label and an optional note under it, drawn by hand.
final class CheckRow: NSControl {
    var title = ""
    var note = ""
    var isOn = false { didSet { needsDisplay = true; setAccessibilityValue(isOn) } }
    var onToggle: ((Bool) -> Void)?

    convenience init(title: String, note: String = "", isOn: Bool, onToggle: ((Bool) -> Void)? = nil) {
        self.init(frame: .zero)
        self.title = title
        self.note = note
        self.isOn = isOn
        self.onToggle = onToggle
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
        setAccessibilityValue(isOn)
        translatesAutoresizingMaskIntoConstraints = false
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: note.isEmpty ? 24 : 38) }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { flip() }
    }
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " { flip() } else { super.keyDown(with: event) }
    }
    override func accessibilityPerformPress() -> Bool { flip(); return true }

    private func flip() {
        isOn.toggle()
        onToggle?(isOn)
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(x: 0, y: 3, width: 17, height: 17)
        let shape = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        if isOn {
            Palette.working.setFill()
            shape.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: 4.5, y: 11.5))
            tick.line(to: NSPoint(x: 7.5, y: 14.5))
            tick.line(to: NSPoint(x: 12.5, y: 8))
            tick.lineWidth = 2
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            NSColor.white.setStroke()
            tick.stroke()
        } else {
            NSColor.tertiaryLabelColor.setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }
        (title as NSString).draw(at: NSPoint(x: 27, y: 3), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
        if !note.isEmpty {
            (note as NSString).draw(at: NSPoint(x: 27, y: 21), withAttributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        }
    }
}

/// A small caps section heading.
func sectionLabel(_ text: String) -> NSTextField {
    let label = NSTextField(labelWithString: text.uppercased())
    label.font = .systemFont(ofSize: 10.5, weight: .semibold)
    label.textColor = .tertiaryLabelColor
    label.attributedStringValue = NSAttributedString(string: text.uppercased(), attributes: [
        .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
        .foregroundColor: NSColor.tertiaryLabelColor, .kern: 0.8])
    return label
}
