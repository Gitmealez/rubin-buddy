// Rick for iPhone: what he says and how he looks at a given moment — which
// line, which pose, which hat — shared by the app and its widgets.
//
// Foundation only, on purpose: ios/check-core.sh compiles this with a plain
// macOS swiftc and checks it against the repo's real lines.txt and frames,
// no Xcode needed.

import Foundation

/// One of his lines, and the theme it sits under in lines.txt — or a quote,
/// word for word, with who said it and where.
struct Thought: Hashable, Codable {
    let text: String
    let theme: String
    var author: String? = nil
    var source: String? = nil

    var isQuote: Bool { author != nil }

    /// The words as shown: a quote in its quotation marks, his own lines bare.
    var shown: String { isQuote ? "\u{201C}\(text)\u{201D}" : text }
}

enum Lines {
    /// lines.txt as the Mac app reads it: one line per entry, blank lines and
    /// `#` comments ignored, themes taken from the `# ── Theme ──` headers.
    static func parse(_ raw: String) -> [Thought] {
        var theme = ""
        var thoughts: [Thought] = []
        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                if line.contains("──") {
                    let name = line.replacingOccurrences(of: "#", with: "")
                        .replacingOccurrences(of: "─", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { theme = name.lowercased() }
                }
                continue
            }
            if !line.isEmpty { thoughts.append(Thought(text: line, theme: theme)) }
        }
        return thoughts
    }
}

enum Quotes {
    /// quotes.txt and my-quotes.txt: `the words | who | where`, one per line,
    /// blank lines and `#` comments ignored. Anything after a third `|` (a
    /// link to the text, say) is kept in the file for checking, not shown.
    /// A line that doesn't say who is skipped rather than shown as his.
    static func parse(_ raw: String) -> [Thought] {
        raw.split(separator: "\n").compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            let fields = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 2, !fields[0].isEmpty, !fields[1].isEmpty else { return nil }
            let source = fields.count > 2 && !fields[2].isEmpty ? fields[2] : nil
            return Thought(text: fields[0], theme: "quotes", author: fields[1], source: source)
        }
    }
}

/// Small, fast, and the same on every device and every run — so the home
/// screen widget, the Lock Screen widget and the app all agree on the line.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: String) {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325  // FNV-1a
        for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 }
        state = hash
    }
    mutating func next() -> UInt64 {  // SplitMix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A new line every hour. The week's 168 hours deal from one shuffle of the
/// deck — more than 300 lines — so nothing repeats within a week, and a new
/// week brings a new shuffle.
struct Deck {
    let all: [Thought]
    /// Themes kept for their moments, not dealt at random.
    static let momentThemes: Set<String> = ["beginnings and endings", "week's end", "return"]

    init(_ thoughts: [Thought]) { all = thoughts }

    private var general: [Thought] {
        let pool = all.filter { !Self.momentThemes.contains($0.theme) }
        return pool.isEmpty ? all : pool
    }

    /// Which hour of which week a date falls in, as a deck position and a seed.
    static func slot(of date: Date, calendar: Calendar) -> (week: String, hour: Int) {
        let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear, .weekday, .hour], from: date)
        let week = "\(parts.yearForWeekOfYear ?? 0)-W\(parts.weekOfYear ?? 0)"
        let hour = ((parts.weekday ?? 1) - 1) * 24 + (parts.hour ?? 0)
        return (week, hour)
    }

    /// The line for that hour. `skip` counts the "another thought" taps: each
    /// one moves the whole day along by one line. Early mornings lean to
    /// beginnings, and Friday evening gets the week's-end line — until you
    /// ask for another.
    func thought(at date: Date, skip: Int = 0, calendar: Calendar = .current) -> Thought {
        let (week, hour) = Self.slot(of: date, calendar: calendar)
        if skip == 0, let theme = Self.momentTheme(at: date, calendar: calendar) {
            let pool = all.filter { $0.theme == theme }
            if !pool.isEmpty {
                var random = SeededRandom(seed: "\(week)-\(theme)")
                return pool.shuffled(using: &random)[hour % pool.count]
            }
        }
        let deck = general
        guard !deck.isEmpty else { return Thought(text: "Let it breathe.", theme: "") }
        var random = SeededRandom(seed: week)
        let shuffled = deck.shuffled(using: &random)
        return shuffled[(hour + max(0, skip)) % shuffled.count]
    }

    static func momentTheme(at date: Date, calendar: Calendar) -> String? {
        let parts = calendar.dateComponents([.weekday, .hour], from: date)
        let hour = parts.hour ?? 12
        if parts.weekday == 6, (17..<23).contains(hour) { return "week's end" }  // Friday evening
        if (6..<9).contains(hour) { return "beginnings and endings" }
        return nil
    }
}

/// A still of him: one frame of one of his animations.
struct Pose: Hashable, Codable {
    let animation: String
    let frame: Int
}

enum Schedule {
    /// What he's doing at that moment. A few stills per stretch of the day,
    /// changing every quarter hour — a widget can't animate, but each glance
    /// can catch him doing something else. All of them frames the Mac plays.
    static func pose(at date: Date, calendar: Calendar = .current) -> Pose {
        let hour = calendar.component(.hour, from: date)
        let quarter = calendar.component(.minute, from: date) / 15
        let choices: [Pose]
        switch hour {
        case 23, 0..<6:   // asleep sitting up, Z's rising
            choices = [Pose(animation: "sleep", frame: 0), Pose(animation: "sleep", frame: 1),
                       Pose(animation: "sleep", frame: 2)]
        case 6..<9:       // the first cup
            choices = [Pose(animation: "tea", frame: 0), Pose(animation: "tea", frame: 3),
                       Pose(animation: "tea", frame: 1)]
        case 9..<12:
            choices = [Pose(animation: "think", frame: 1), Pose(animation: "glint", frame: 2),
                       Pose(animation: "idle", frame: 0), Pose(animation: "adjust", frame: 1),
                       Pose(animation: "glance", frame: 1)]
        case 12..<14:
            choices = [Pose(animation: "stretch", frame: 1), Pose(animation: "tea", frame: 3)]
        case 14..<18:
            choices = [Pose(animation: "stroke", frame: 1), Pose(animation: "glance", frame: 1),
                       Pose(animation: "look", frame: 0), Pose(animation: "idle", frame: 0),
                       Pose(animation: "tea", frame: 0), Pose(animation: "glint", frame: 3),
                       Pose(animation: "glance", frame: 3)]
        case 18..<21:     // evening practice
            choices = [Pose(animation: "meditate", frame: 0), Pose(animation: "meditate", frame: 1)]
        default:
            choices = [Pose(animation: "idle", frame: 0), Pose(animation: "adjust", frame: 1),
                       Pose(animation: "glint", frame: 3)]
        }
        let day = calendar.ordinality(of: .day, in: .year, for: date) ?? 0
        return choices[(day * 7 + hour * 4 + quarter) % choices.count]
    }

    /// The calendar's hat — the Mac app's rule: a witch's hat the last week
    /// of October, Santa around Christmas, a party hat for New Year's, a
    /// beanie the rest of the winter.
    static func outfit(on date: Date, calendar: Calendar = .current) -> String? {
        let parts = calendar.dateComponents([.month, .day], from: date)
        switch (parts.month ?? 0, parts.day ?? 0) {
        case (10, 25...31): return "witch"
        case (12, 20...26): return "santa"
        case (12, 31), (1, 1): return "party"
        case (12, _), (1, _), (2, _): return "beanie"
        default: return nil
        }
    }
}

/// One snapshot of him for a widget: the line, the pose, the hat, and when.
struct Moment: Hashable {
    let date: Date
    let thought: Thought
    let pose: Pose
    let outfit: String?

    /// Now, then every quarter hour after it — a day of widget snapshots
    /// worked out ahead, so the widget is right even if iOS rarely wakes it.
    /// The line changes on the hour; the pose on every quarter.
    static func day(from start: Date, hours: Int = 24, skip: Int, deck: Deck,
                    calendar: Calendar = .current) -> [Moment] {
        var dates = [start]
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
        var quarter = parts
        quarter.minute = ((parts.minute ?? 0) / 15) * 15
        if let base = calendar.date(from: quarter) {
            for i in 1...max(1, hours * 4) where hours > 0 {
                if let next = calendar.date(byAdding: .minute, value: 15 * i, to: base) { dates.append(next) }
            }
        }
        return dates.map {
            Moment(date: $0, thought: deck.thought(at: $0, skip: skip, calendar: calendar),
                   pose: Schedule.pose(at: $0, calendar: calendar),
                   outfit: Schedule.outfit(on: $0, calendar: calendar))
        }
    }
}

/// frames/manifest.json, as much of it as the phone needs: each frame's file,
/// how long it holds (in 30ths of a second), and its seasonal versions.
struct Manifest: Decodable {
    struct Frame: Decodable {
        let file: String
        let hold: Int
        let outfits: [String: String]?
    }
    struct Animation: Decodable {
        let frames: [Frame]
        let next: String?
    }
    let width: Int
    let height: Int
    let animations: [String: Animation]

    /// The file to draw for a pose, wearing the hat if that frame has one.
    func file(for pose: Pose, outfit: String?) -> String? {
        guard let frames = animations[pose.animation]?.frames, !frames.isEmpty else { return nil }
        let frame = frames[min(max(0, pose.frame), frames.count - 1)]
        if let outfit, let dressed = frame.outfits?[outfit] { return dressed }
        return frame.file
    }
}
