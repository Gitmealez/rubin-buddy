// Rick's room: a 108 × 52 pixel scene that fills up with what you make. Each
// Did it — the day's one thing, one of his lines you went and did, a studio
// hour's work — adds the next object, in a fixed order, so the room grows
// the same way for everyone: a plant first, then a record on the wall, a rug,
// a shelf and its books, a guitar… Nothing is ever taken out for a day you
// didn't. Past the last object the room is full and he keeps count.
//
// Drawn pixel by pixel into one small image, with his current frame standing
// in it, and scaled up by whole points so it stays crisp.

import SwiftUI
import UIKit

enum RoomArt {
    static let width = 108
    static let height = 52
    /// The furniture's layout is drawn on a 96 × 48 plan, set this far in
    /// from the edges so the room has some air round it.
    private static let inset = (x: 6, y: 4)
    /// Where he stands on that plan: the top-left of his 26 × 38 frame.
    static let rickAt = (x: 35, y: 10)

    struct Slot {
        let name: String
        let x: Int
        let y: Int
        let art: [String]
        /// Drawn behind him (wall, rug) or in front (things on the floor).
        let front: Bool
    }

    // MARK: The objects, one character per pixel ("." is empty).

    private static let colors: [Character: (Int, Int, Int)] = [
        "k": (23, 18, 15),     // ink, his outline
        "w": (246, 243, 236),  // paper
        "c": (226, 214, 190),  // cream
        "o": (217, 119, 87),   // his orange
        "O": (168, 84, 58),
        "g": (104, 146, 84),   // leaf
        "G": (62, 100, 60),
        "t": (194, 110, 74),   // terracotta
        "T": (140, 74, 52),
        "b": (150, 103, 66),   // wood
        "B": (102, 66, 42),
        "y": (238, 198, 98),   // honey
        "Y": (204, 160, 58),   // gold
        "r": (178, 64, 58),
        "u": (74, 104, 152),
        "U": (150, 182, 210),  // sky
        "p": (126, 94, 146),
        "s": (136, 132, 126),
        "S": (74, 70, 66),
        "n": (40, 36, 34),     // vinyl
        "m": (232, 228, 220),  // mug
        "l": (255, 236, 170),  // light
    ]

    private static func record(_ label: Character) -> [String] {
        ["..kkkkk..",
         ".knnnnnk.",
         "knnsnnnnk",
         "knn\(label)\(label)\(label)nnk",
         "knn\(label)w\(label)nnk",
         "knn\(label)\(label)\(label)nnk",
         "knnnnnsnk",
         ".knnnnnk.",
         "..kkkkk.."]
    }

    private static let goldRecord = [
        "kkkkkkkkkkk",
        "kBBBBBBBBBk",
        "kB.kkkkk.Bk",
        "kBkYYYYYkBk",
        "kBkYyYYYkBk",
        "kBkYYrYYkBk",
        "kBkYYYYYkBk",
        "kBkYYYyYkBk",
        "kB.kkkkk.Bk",
        "kBBBBBBBBBk",
        "kkkkkkkkkkk",
    ]

    private static let plant = [
        "..g...g..",
        ".gGg.gGg.",
        "gGgGgGgGg",
        ".gGgGgGg.",
        "..gGgGg..",
        "...gGg...",
        ".kkkkkkk.",
        ".ktttttk.",
        "..ktttk..",
        "..ktttk..",
        "..kTTTk..",
        "...kkk...",
    ]

    private static let rug = [
        "..kkkkkkkkkkkkkkkkkkkkkkkkkkkkkk..",
        ".krrooorrrrrooorrrrrooorrrrrooorrk.",
        "kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk",
    ]

    private static let shelf = [
        "kkkkkkkkkkkkkkkkkkkkkkkkkk",
        "kbbbbbbbbbbbbbbbbbbbbbbbbk",
        "kBBBBBBBBBBBBBBBBBBBBBBBBk",
        ".kk..................kk..",
        "..k...................k..",
    ]

    private static func book(_ color: Character, height: Int) -> [String] {
        var rows = ["kkk"]
        for row in 1..<(height - 1) { rows.append(row == 2 ? "kwk" : "k\(color)k") }
        rows.append("kkk")
        return rows
    }

    private static let guitar = [
        "..kkk..",
        "..kSk..",
        "..kkk..",
        "..kbk..",
        "..kbk..",
        "..kbk..",
        "..kbk..",
        "..kbk..",
        ".kyyyk.",
        "kyyyyyk",
        "kyykyyk",
        ".kyyyk.",
        "kyyyyyk",
        "kyyyyyk",
        "kyyByyk",
        "kyyyyyk",
        ".kyyyk.",
        "..kkk..",
    ]

    private static let lamp: [String] = {
        var rows = [".kkkkk.", "kyyyyyk", "kyyyyyk", "kkkkkkk"]
        rows += Array(repeating: "...S...", count: 20)
        rows += ["..kSk..", ".kSSSk.", ".kkkkk."]
        return rows
    }()

    private static let pages = [
        "..kkkkkk.",
        "..kwwwwk.",
        ".kkkkkkkk",
        ".kwwwwwwk",
        "kkkkkkkk.",
        "kwwwwwwk.",
        "kkkkkkkk.",
    ]

    private static let candle = [
        ".o.",
        ".y.",
        "kwk",
        "kwk",
        "kwk",
        "kkk",
    ]

    private static let picture = [
        "kkkkkkkkkkkk",
        "kbbbbbbbbbbk",
        "kbUUUUUUUUbk",
        "kbUUUUUyUUbk",
        "kbUUggUUUUbk",
        "kbUgGggUggbk",
        "kbgggGgggGbk",
        "kbbbbbbbbbbk",
        "kkkkkkkkkkkk",
    ]

    private static let amp = [
        "kkkkkkkkkk",
        "kSSSSSSSSk",
        "kSyySSSoSk",
        "kkkkkkkkkk",
        "knnnnnnnnk",
        "knsnsnsnsk",
        "knnnnnnnnk",
        "knsnsnsnsk",
        "knnnnnnnnk",
        "kkkkkkkkkk",
    ]

    private static let mug = [
        ".....w.",
        "....w..",
        "kkkkk..",
        "kmmmkkk",
        "kmomk.k",
        "kmmmkkk",
        "kkkkk..",
    ]

    private static let hangingPlant = [
        "....k....",
        "....k....",
        "....k....",
        "....k....",
        "....k....",
        "....k....",
        "....k....",
        "...k.k...",
        "..k...k..",
        ".kkkkkkk.",
        ".ktttttk.",
        "..kTTTk..",
        ".g.g.g.g.",
        "gGg.gGg.g",
        ".g...g...",
        ".....g...",
    ]

    private static let cushion = [
        "..kkkkkkkkk..",
        ".kpppppppppk.",
        "kppppppppppppk",
        "kkkkkkkkkkkkkk",
    ]

    private static let shelfPlant = [
        ".g.g.",
        "gGgGg",
        ".kkk.",
        ".ktk.",
        ".kkk.",
    ]

    /// In the order they arrive. Books and the candle need the shelf before
    /// them, the little plant the amp.
    static let slots: [Slot] = [
        Slot(name: "plant", x: 77, y: 35, art: plant, front: true),
        Slot(name: "record", x: 3, y: 5, art: record("o"), front: false),
        Slot(name: "rug", x: 27, y: 44, art: rug, front: false),
        Slot(name: "shelf", x: 62, y: 18, art: shelf, front: false),
        Slot(name: "book", x: 64, y: 10, art: book("u", height: 8), front: false),
        Slot(name: "guitar", x: 21, y: 29, art: guitar, front: true),
        Slot(name: "record", x: 14, y: 5, art: record("u"), front: false),
        Slot(name: "book", x: 67, y: 11, art: book("r", height: 7), front: false),
        Slot(name: "lamp", x: 88, y: 20, art: lamp, front: false),
        Slot(name: "pages", x: 61, y: 40, art: pages, front: true),
        Slot(name: "book", x: 70, y: 9, art: book("g", height: 9), front: false),
        Slot(name: "candle", x: 84, y: 12, art: candle, front: false),
        Slot(name: "picture", x: 4, y: 17, art: picture, front: false),
        Slot(name: "book", x: 73, y: 12, art: book("y", height: 6), front: false),
        Slot(name: "amp", x: 3, y: 37, art: amp, front: true),
        Slot(name: "mug", x: 70, y: 40, art: mug, front: true),
        Slot(name: "gold record", x: 63, y: 3, art: goldRecord, front: false),
        Slot(name: "book", x: 76, y: 10, art: book("p", height: 8), front: false),
        Slot(name: "hanging plant", x: 86, y: -4, art: hangingPlant, front: false),
        Slot(name: "cushion", x: 9, y: 44, art: cushion, front: true),
        Slot(name: "book", x: 79, y: 11, art: book("o", height: 7), front: false),
        Slot(name: "little plant", x: 5, y: 32, art: shelfPlant, front: true),
        Slot(name: "record", x: 24, y: 5, art: record("r"), front: false),
        Slot(name: "string lights", x: 0, y: 0, art: [], front: false),
    ]

    // MARK: Drawing

    private static var cache: [String: UIImage] = [:]

    /// The most extra wall the room grows to fill a tall space.
    static let maxWall = 16

    /// The room with the first `count` objects, him in it in this pose, lit
    /// for day or night, with `wall` more rows of wall above it than usual.
    static func image(count: Int, pose: Pose, outfit: String?, night: Bool, wall: Int = 0) -> UIImage? {
        let owned = min(max(0, count), slots.count)
        let wall = min(max(0, wall), maxWall)
        let key = "\(owned)-\(pose.animation)-\(pose.frame)-\(outfit ?? "")-\(night)-\(wall)"
        if let hit = cache[key] { return hit }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height + wall), format: format)
        let has = Set(slots.prefix(owned).map(\.name))
        let top = inset.y + wall
        let image = renderer.image { context in
            let cg = context.cgContext
            cg.interpolationQuality = .none
            drawRoom(cg, night: night, top: top, height: height + wall)
            if has.contains("string lights") { drawLights(cg, night: night) }
            if night, has.contains("lamp") { drawGlow(cg, top: top) }
            for slot in slots.prefix(owned) where !slot.front {
                // It hangs from the ceiling however high the wall goes.
                if slot.name == "hanging plant" { fill(cg, (23, 18, 15), slot.x + inset.x + 4, 0, 1, slot.y + top) }
                draw(slot.art, at: slot.x + inset.x, slot.y + top, in: cg)
            }
            if let file = RickArt.manifest?.file(for: pose, outfit: outfit), let rick = RickArt.image(file) {
                rick.draw(in: CGRect(x: rickAt.x + inset.x, y: rickAt.y + top, width: 26, height: 38))
            }
            for slot in slots.prefix(owned) where slot.front { draw(slot.art, at: slot.x + inset.x, slot.y + top, in: cg) }
        }
        if cache.count > 40 { cache.removeAll() }
        cache[key] = image
        return image
    }

    private static func fill(_ cg: CGContext, _ rgb: (Int, Int, Int), _ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1,
                             alpha: CGFloat = 1) {
        cg.setFillColor(red: CGFloat(rgb.0) / 255, green: CGFloat(rgb.1) / 255, blue: CGFloat(rgb.2) / 255, alpha: alpha)
        cg.fill(CGRect(x: x, y: y, width: w, height: h))
    }

    private static func draw(_ art: [String], at x: Int, _ y: Int, in cg: CGContext) {
        for (row, line) in art.enumerated() {
            for (column, character) in line.enumerated() {
                guard let rgb = colors[character] else { continue }
                fill(cg, rgb, x + column, y + row)
            }
        }
    }

    /// Wall with a faint stripe, a skirting board, a plank floor.
    private static func drawRoom(_ cg: CGContext, night: Bool, top: Int, height: Int) {
        let wall = night ? (62, 58, 76) : (226, 214, 192)
        let stripe = night ? (58, 54, 71) : (219, 206, 183)
        let skirting = night ? (92, 80, 76) : (196, 176, 146)
        let floor = night ? (78, 58, 48) : (156, 110, 72)
        let seam = night ? (58, 42, 36) : (124, 86, 56)
        let floorTop = 38 + top
        fill(cg, wall, 0, 0, width, floorTop - 2)
        for x in stride(from: 4, to: width, by: 8) { fill(cg, stripe, x, 0, 3, floorTop - 2) }
        fill(cg, skirting, 0, floorTop - 3, width, 2)
        fill(cg, (23, 18, 15), 0, floorTop - 1, width, 1)
        fill(cg, floor, 0, floorTop, width, height - floorTop)
        fill(cg, seam, 0, floorTop + 4, width, 1)
        for x in stride(from: 9, to: width, by: 22) { fill(cg, seam, x, floorTop, 1, 4) }
        for x in stride(from: 20, to: width, by: 22) { fill(cg, seam, x, floorTop + 5, 1, height - floorTop - 5) }
    }

    /// A sagging string of bulbs along the top of the wall; they glow at night.
    private static func drawLights(_ cg: CGContext, night: Bool) {
        let bulbs: [(Int, Int, Int)] = [(238, 198, 98), (217, 119, 87), (150, 182, 210), (104, 146, 84)]
        for x in 0..<width {
            let sag = Int((3.0 * sin(Double(x % 32) / 32.0 * .pi)).rounded())
            fill(cg, (23, 18, 15), x, 1 + sag)
            if x % 8 == 4 {
                let color = bulbs[(x / 8) % bulbs.count]
                if night { fill(cg, color, x - 1, 1 + sag, 3, 3, alpha: 0.35) }
                fill(cg, color, x, 2 + sag)
            }
        }
    }

    /// The lamp's warm pool of light on the wall at night.
    private static func drawGlow(_ cg: CGContext, top: Int) {
        for (radius, alpha) in [(14, 0.10), (10, 0.12), (6, 0.16)] {
            cg.setFillColor(red: 1, green: 0.86, blue: 0.55, alpha: alpha)
            cg.fillEllipse(in: CGRect(x: 91 + inset.x - radius, y: 22 + top - radius, width: radius * 2, height: radius * 2))
        }
    }
}

/// The room at the biggest whole number of points per pixel that fits,
/// its wall grown taller to fill the rest of the height.
struct RoomView: View {
    let count: Int
    let pose: Pose
    let outfit: String?
    let date: Date

    var body: some View {
        GeometryReader { space in
            let points = max(1, floor(min(space.size.width / CGFloat(RoomArt.width),
                                          space.size.height / CGFloat(RoomArt.height))))
            let wall = min(RoomArt.maxWall, max(0, Int(space.size.height / points) - RoomArt.height))
            if let image = RoomArt.image(count: count, pose: pose, outfit: outfit, night: Sky.isNight(at: date), wall: wall) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .widgetAccentedRenderingMode(.fullColor)
                    .frame(width: CGFloat(RoomArt.width) * points, height: CGFloat(RoomArt.height + wall) * points)
                    .clipShape(RoundedRectangle(cornerRadius: points * 2, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .accessibilityLabel("Rick's room, \(min(count, RoomArt.slots.count)) things in it")
            }
        }
    }
}
