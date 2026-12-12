// Otto for iPhone: what you do with the day, not just what he says about it.
//
// One thing today: you name it in the morning, the widget keeps it in front
// of you, and in the evening it asks whether you did it. A Did it — on that,
// on one of his lines you can act on, or at the end of a studio hour — puts
// one more thing in his room. Nothing is taken away for a day you didn't.
//
// Foundation only, like RickCore.swift: ios/check-core.sh checks it with a
// plain swiftc. The keychain that the app and its widgets share it through is
// in SharedStore.swift.

import Foundation

/// One thing you made or did, kept for the room and the app's list.
struct Made: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case oneThing, action, studio }
    var id: String
    var date: Date
    var note: String
    var kind: Kind

    init(date: Date, note: String, kind: Kind) {
        id = UUID().uuidString
        self.date = date
        self.note = note
        self.kind = kind
    }
}

/// An idea for another day, kept in the jar until it becomes a day's one thing.
struct Idea: Codable, Hashable, Identifiable {
    var id: String
    var date: Date
    var text: String

    init(text: String, date: Date) {
        id = UUID().uuidString
        self.text = text
        self.date = date
    }
}

/// The one thing for a day, and how it went.
struct Intention: Codable, Hashable {
    enum Outcome: String, Codable { case did, rest }
    var text: String
    var day: String
    var outcome: Outcome?
}

/// His answer to a Did it or a Not today, shown on the widget for a while.
struct Reaction: Codable, Hashable {
    enum Kind: String, Codable { case did, rest }
    var date: Date
    var kind: Kind
}

/// A studio hour: from when, until when, and what it's for.
struct Studio: Codable, Hashable {
    var start: Date
    var end: Date
    var thing: String?
}

/// What the widget's strip at the bottom of the bubble shows at a moment.
enum TodayPhase: Hashable {
    case prompt                // morning or day, nothing named yet
    case pending(String)       // named, not done
    case ask(String)           // evening, not answered: did you?
    case done(String)          // did it
    case quiet                 // night, or a day you let go
}

/// Where a studio hour stands at a moment.
enum StudioPhase: Hashable {
    case running(end: Date, thing: String?)
    case over(thing: String?)  // time's up, not told yet what was made
}

/// Everything the app and its widgets share about your day. Stored as JSON in
/// the shared keychain; every field decodes with a default, so an older or
/// newer copy still reads.
struct Life: Codable, Equatable {
    var today: Intention?
    /// Made from a widget, waiting for the app to move it into its own list.
    var inbox: [Made] = []
    /// How many the app's list holds, set by the app each time it files the inbox.
    var archived: Int = 0
    var reaction: Reaction?
    var studio: Studio?
    /// The lines marked done today, as "day|line".
    var doneLines: [String] = []
    var studioMinutes: Int = 25
    /// The idea jar, oldest first.
    var ideas: [Idea] = []
    /// When to ask each morning for the day's one thing, in minutes after
    /// midnight; nil: don't ask.
    var morningMinutes: Int?

    /// The evening question starts at six; the night is quiet from eleven to five.
    static let eveningHour = 18
    static let nightHour = 23
    static let morningHour = 5
    /// How long his reaction stays on the widget.
    static let reactionMinutes = 20
    /// After this long unanswered, an ended studio hour stops asking.
    static let studioAskHours = 2
    /// The jar keeps the newest hundred.
    static let maxIdeas = 100

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        today = try? c.decodeIfPresent(Intention.self, forKey: .today)
        inbox = (try? c.decodeIfPresent([Made].self, forKey: .inbox)) ?? []
        archived = (try? c.decodeIfPresent(Int.self, forKey: .archived)) ?? 0
        reaction = try? c.decodeIfPresent(Reaction.self, forKey: .reaction)
        studio = try? c.decodeIfPresent(Studio.self, forKey: .studio)
        doneLines = (try? c.decodeIfPresent([String].self, forKey: .doneLines)) ?? []
        studioMinutes = (try? c.decodeIfPresent(Int.self, forKey: .studioMinutes)) ?? 25
        ideas = (try? c.decodeIfPresent([Idea].self, forKey: .ideas)) ?? []
        morningMinutes = try? c.decodeIfPresent(Int.self, forKey: .morningMinutes)
    }

    /// Everything in the room: what the app has filed plus what's waiting.
    var madeCount: Int { archived + inbox.count }

    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The one thing named for that date's day, if there is one.
    func intention(on date: Date, calendar: Calendar = .current) -> Intention? {
        guard let today, today.day == Self.day(date, calendar: calendar) else { return nil }
        return today
    }

    func phase(at date: Date, calendar: Calendar = .current) -> TodayPhase {
        let hour = calendar.component(.hour, from: date)
        if hour >= Self.nightHour || hour < Self.morningHour { return .quiet }
        let evening = hour >= Self.eveningHour
        guard let it = intention(on: date, calendar: calendar) else { return evening ? .quiet : .prompt }
        switch it.outcome {
        case .did: return .done(it.text)
        case .rest: return .quiet
        case nil: return evening ? .ask(it.text) : .pending(it.text)
        }
    }

    func reaction(at date: Date) -> Reaction.Kind? {
        guard let reaction, date >= reaction.date,
              date < reaction.date.addingTimeInterval(Double(Self.reactionMinutes) * 60) else { return nil }
        return reaction.kind
    }

    func studio(at date: Date) -> StudioPhase? {
        guard let studio, date >= studio.start else { return nil }
        if date < studio.end { return .running(end: studio.end, thing: studio.thing) }
        if date < studio.end.addingTimeInterval(Double(Self.studioAskHours) * 3600) { return .over(thing: studio.thing) }
        return nil
    }

    func didLine(_ text: String, on date: Date, calendar: Calendar = .current) -> Bool {
        doneLines.contains("\(Self.day(date, calendar: calendar))|\(text)")
    }

    // MARK: Changes. Each says whether anything changed, so nothing is written for nothing.

    mutating func setToday(_ text: String, at date: Date, calendar: Calendar = .current) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let day = Self.day(date, calendar: calendar)
        if words.isEmpty {
            guard today?.day == day, today?.outcome == nil else { return false }
            today = nil
            return true
        }
        if var it = intention(on: date, calendar: calendar) {
            // A day already done or let go stays as it was.
            guard it.outcome == nil, it.text != words else { return false }
            it.text = words
            today = it
        } else {
            today = Intention(text: words, day: day, outcome: nil)
        }
        return true
    }

    /// Did the one thing: it goes in the room.
    mutating func didToday(at date: Date, calendar: Calendar = .current) -> Bool {
        guard var it = intention(on: date, calendar: calendar), it.outcome != .did else { return false }
        it.outcome = .did
        today = it
        inbox.append(Made(date: date, note: it.text, kind: .oneThing))
        reaction = Reaction(date: date, kind: .did)
        return true
    }

    /// Not today. Nothing lost.
    mutating func restToday(at date: Date, calendar: Calendar = .current) -> Bool {
        guard var it = intention(on: date, calendar: calendar), it.outcome == nil else { return false }
        it.outcome = .rest
        today = it
        reaction = Reaction(date: date, kind: .rest)
        return true
    }

    /// Did what one of his lines said — once a day per line.
    mutating func didLine(_ text: String, at date: Date, calendar: Calendar = .current) -> Bool {
        guard !didLine(text, on: date, calendar: calendar) else { return false }
        let day = Self.day(date, calendar: calendar)
        doneLines = doneLines.filter { $0.hasPrefix(day + "|") } + ["\(day)|\(text)"]
        inbox.append(Made(date: date, note: text, kind: .action))
        reaction = Reaction(date: date, kind: .did)
        return true
    }

    mutating func startStudio(minutes: Int, at date: Date, calendar: Calendar = .current) -> Studio {
        let thing = intention(on: date, calendar: calendar).flatMap { $0.outcome == nil ? $0.text : nil }
        let session = Studio(start: date, end: date.addingTimeInterval(Double(minutes) * 60), thing: thing)
        studio = session
        studioMinutes = minutes
        return session
    }

    /// The studio hour is over: what was made goes in the room; nothing said, nothing added.
    mutating func finishStudio(note: String, at date: Date) -> Bool {
        guard studio != nil else { return false }
        studio = nil
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
            inbox.append(Made(date: date, note: words, kind: .studio))
            reaction = Reaction(date: date, kind: .did)
        }
        return true
    }

    // MARK: The idea jar

    /// Into the jar. The same idea twice is kept once.
    mutating func addIdea(_ text: String, at date: Date) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty,
              !ideas.contains(where: { $0.text.caseInsensitiveCompare(words) == .orderedSame })
        else { return false }
        ideas.append(Idea(text: words, date: date))
        if ideas.count > Self.maxIdeas { ideas.removeFirst(ideas.count - Self.maxIdeas) }
        return true
    }

    mutating func removeIdea(_ id: String) -> Bool {
        let before = ideas.count
        ideas.removeAll { $0.id == id }
        return ideas.count != before
    }

    /// The jar's idea for a day: the same one all day, a different one the
    /// next, round the whole jar.
    func suggestion(on date: Date, calendar: Calendar = .current) -> Idea? {
        guard !ideas.isEmpty else { return nil }
        let ordinal = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        return ideas[ordinal % ideas.count]
    }

    /// An idea from the jar becomes today's one thing and leaves the jar. One
    /// already named and not done goes back in the jar in its place; a day
    /// already done or let go stays as it is.
    mutating func pickIdea(_ id: String, at date: Date, calendar: Calendar = .current) -> Bool {
        guard let idea = ideas.first(where: { $0.id == id }) else { return false }
        let current = intention(on: date, calendar: calendar)
        guard current?.outcome == nil else { return false }
        ideas.removeAll { $0.id == id }
        if let current { _ = addIdea(current.text, at: date) }
        _ = setToday(idea.text, at: date, calendar: calendar)
        return true
    }

    mutating func setMorning(_ minutes: Int?) -> Bool {
        let value = minutes.map { min(max($0, 0), 24 * 60 - 1) }
        guard value != morningMinutes else { return false }
        morningMinutes = value
        return true
    }

    /// The app filed these into its own list, which now holds `total`.
    mutating func filed(_ ids: Set<String>, total: Int) {
        inbox.removeAll { ids.contains($0.id) }
        archived = total
    }

    /// His word after a Did it or a Not today. Picked by the count, so it changes.
    static func reactionLine(_ kind: Reaction.Kind, count: Int) -> String {
        let lines = kind == .did ? didLines : restLines
        return lines[abs(count) % lines.count]
    }

    static let didLines = [
        "Good. One more for the room.",
        "Made, not consumed.",
        "That's the work. Done.",
        "See? It was in you.",
    ]
    static let restLines = [
        "Fine. Tomorrow.",
        "Rest is part of it.",
        "Let it wait. It will.",
    ]
}

/// ios/actions.txt: those of his lines you can go and do today. One line each,
/// word for word as in lines.txt; blank lines and # comments ignored.
enum Actions {
    static func parse(_ raw: String) -> Set<String> {
        Set(raw.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") })
    }
}
