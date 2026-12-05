import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

// MARK: - Frame loading

struct Frame {
    let image: NSImage
    let hold: Int
    /// The same frame wearing each seasonal outfit, where his dome shows.
    let outfits: [String: NSImage]

    func image(wearing outfit: String?) -> NSImage {
        outfit.flatMap { outfits[$0] } ?? image
    }
}

struct Animation {
    let frames: [Frame]
    /// Animation to settle into once this one finishes a cycle; nil loops.
    let next: String?
    /// Where the shades sit when this animation ends: "up" or "down".
    let shades: String
    /// Where they sat when it started. Only differs for transitions.
    let from: String
    let isTransition: Bool
    /// A step the app plays on its way somewhere else (a hop, the headphones
    /// going on). Kept out of the Pose menu.
    let isInternal: Bool
}

struct SpriteSet {
    let pixelWidth: Int
    let pixelHeight: Int
    /// Image rows below the ground line his feet stand on.
    let baseline: Int
    /// Image rows above his head kept clear for marks and hats.
    let headroom: Int
    let animations: [String: Animation]
    let menuIcon: NSImage?

    init(framesDir: URL) throws {
        func fail(_ message: String) -> NSError {
            NSError(domain: "buddy", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }

        let data = try Data(contentsOf: framesDir.appendingPathComponent("manifest.json"))
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let width = root["width"] as? Int,
            let height = root["height"] as? Int,
            let anims = root["animations"] as? [String: [String: Any]]
        else { throw fail("malformed manifest.json") }

        var loaded: [String: Animation] = [:]
        for (name, spec) in anims {
            guard let frames = spec["frames"] as? [[String: Any]] else {
                throw fail("\(name): no frames")
            }
            let parsed = try frames.map { entry -> Frame in
                guard
                    let file = entry["file"] as? String,
                    let hold = entry["hold"] as? Int,
                    let image = NSImage(contentsOf: framesDir.appendingPathComponent(file))
                else { throw fail("\(name): bad frame") }
                var outfits: [String: NSImage] = [:]
                for (outfit, file) in entry["outfits"] as? [String: String] ?? [:] {
                    outfits[outfit] = NSImage(contentsOf: framesDir.appendingPathComponent(file))
                }
                return Frame(image: image, hold: hold, outfits: outfits)
            }
            let shades = spec["shades"] as? String ?? "down"
            loaded[name] = Animation(
                frames: parsed,
                next: spec["next"] as? String,
                shades: shades,
                from: spec["from"] as? String ?? shades,
                isTransition: spec["transition"] as? Bool ?? false,
                isInternal: spec["internal"] as? Bool ?? false)
        }

        self.pixelWidth = width
        self.pixelHeight = height
        self.baseline = root["baseline"] as? Int ?? 2
        self.headroom = root["headroom"] as? Int ?? 1
        self.animations = loaded

        if let icon = NSImage(contentsOf: framesDir.appendingPathComponent("menubar.png")) {
            icon.size = NSSize(width: 16, height: 16)
            icon.isTemplate = true  // macOS recolours it per menu bar appearance
            self.menuIcon = icon
        } else {
            self.menuIcon = nil
        }
    }

    /// The gesture that moves the shades between two positions, if there is one.
    func transition(from: String, to: String) -> String? {
        animations.first { $0.value.isTransition && $0.value.from == from && $0.value.shades == to }?
            .key
    }
}

// MARK: - Sprite view

final class SpriteView: NSView {
    var image: NSImage?
    var onClick: (() -> Void)?
    var onGrab: (() -> Void)?
    /// The press became a drag: he's been picked up.
    var onDragStart: (() -> Void)?
    /// Let go after a drag, with how fast he was moving (points per second).
    var onDragEnd: ((CGVector) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    /// Facing left: the profile frames are drawn facing right.
    var mirrored = false
    /// 0...1: a Claude-orange glow round his outline while Claude works.
    var glow: CGFloat = 0
    /// The glow's softness, in points; set from his pixel size.
    var glowRadius: CGFloat = 5

    private var grabOffset: NSPoint = .zero
    private var didDrag = false
    /// The last few drag positions, for the speed of a throw.
    private var trail: [(at: TimeInterval, point: NSPoint)] = []

    static let glowColor = NSColor(srgbRed: 0.91, green: 0.48, blue: 0.32, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        if mirrored {
            let flip = NSAffineTransform()
            flip.translateX(by: bounds.width, yBy: 0)
            flip.scaleX(by: -1, yBy: 1)
            flip.concat()
        }
        if glow > 0 {
            let shadow = NSShadow()
            shadow.shadowColor = Self.glowColor.withAlphaComponent(glow)
            shadow.shadowBlurRadius = glowRadius
            shadow.shadowOffset = .zero
            shadow.set()
        }
        // Nearest-neighbour, or the pixel art turns to mush when scaled up.
        image.draw(
            in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0,
            respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        context.restoreGraphicsState()
    }

    override func mouseDown(with event: NSEvent) {
        grabOffset = event.locationInWindow
        didDrag = false
        trail = [(event.timestamp, NSEvent.mouseLocation)]
        onGrab?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        if !didDrag { didDrag = true; onDragStart?() }
        let cursor = NSEvent.mouseLocation
        let proposed = NSPoint(x: cursor.x - grabOffset.x, y: cursor.y - grabOffset.y)
        // Refuse a move that would put him entirely off every display. Crossing
        // between monitors still works; vanishing doesn't.
        let frame = NSRect(origin: proposed, size: window.frame.size)
        guard NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) else { return }
        window.setFrameOrigin(proposed)
        trail.append((event.timestamp, cursor))
        trail.removeAll { event.timestamp - $0.at > 0.1 }
    }

    override func mouseUp(with event: NSEvent) {
        guard didDrag else { return onClick?() ?? () }
        // Speed over the last tenth of a second. A drag that stopped before
        // letting go reads as a drop, not a throw.
        var velocity = CGVector.zero
        if let first = trail.first, let last = trail.last,
            event.timestamp - last.at < 0.06, last.at - first.at > 0.01
        {
            let span = last.at - first.at
            velocity = CGVector(dx: (last.point.x - first.point.x) / span, dy: (last.point.y - first.point.y) / span)
        }
        onDragEnd?(velocity)
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }
}
