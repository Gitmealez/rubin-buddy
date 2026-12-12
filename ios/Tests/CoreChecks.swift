// Appended to RickCore.swift and RickLife.swift by ios/check-core.sh and run
// with the repo's lines.txt, frames folder, ios/quotes.txt and ios/actions.txt.

let linesPath = CommandLine.arguments[1]
let framesPath = CommandLine.arguments[2]
let quotesPath = CommandLine.arguments[3]
let actionsPath = CommandLine.arguments[4]

func check(_ ok: Bool, _ what: String) {
    if !ok {
        print("FAIL: \(what)")
        exit(1)
    }
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "America/New_York")!
func day(_ text: String) -> Date {
    let format = DateFormatter()
    format.calendar = calendar
    format.timeZone = calendar.timeZone
    format.dateFormat = "yyyy-MM-dd HH:mm"
    return format.date(from: text)!
}

// Lines: the real file parses, themes and all.
let thoughts = Lines.parse(try! String(contentsOfFile: linesPath, encoding: .utf8))
check(thoughts.count > 300, "lines.txt parses (\(thoughts.count) lines)")
check(!thoughts.contains { $0.text.hasPrefix("#") }, "no comments leak in as lines")
check(thoughts.contains { $0.theme == "week's end" }, "themes are read")

// Quotes: each says who and where, fits the widget, appears once, and isn't
// one of his own lines. Words with no one behind them are never his.
let quotes = Quotes.parse(try! String(contentsOfFile: quotesPath, encoding: .utf8))
check(quotes.count >= 40, "quotes.txt parses (\(quotes.count) quotes)")
check(quotes.allSatisfy { $0.author?.isEmpty == false && $0.source?.isEmpty == false }, "every quote says who and where")
let tooLong = quotes.filter { $0.text.count > 120 }.map(\.text)
check(tooLong.isEmpty, "quotes fit the widget: \(tooLong)")
check(Set(quotes.map(\.text)).count == quotes.count, "no quote twice")
check(Set(quotes.map(\.text)).isDisjoint(with: thoughts.map(\.text)), "no quote is also one of his lines")
check(!quotes.contains { $0.text.hasPrefix("\u{201C}") || $0.text.hasPrefix("\"") }, "quotes carry no marks of their own")
check(Quotes.parse("Words with no one behind them.\n# a comment\nA line |  \n").isEmpty,
      "unattributed lines are skipped")
check(Quotes.parse("Simplify, simplify. | Thoreau | Walden | https://example.com").first?.source == "Walden",
      "who and where are read; a link after them is ignored")
let deck = Deck(thoughts + quotes)

// A calendar week of hours (each week is its own shuffle): no line twice,
// outside the moment themes.
let weekStart = calendar.dateInterval(of: .weekOfYear, for: day("2026-12-08 12:00"))!.start
var seen = Set<String>()
var repeats = 0
for hour in 0..<168 {
    let date = calendar.date(byAdding: .hour, value: hour, to: weekStart)!
    let thought = deck.thought(at: date, skip: 0, calendar: calendar)
    if Deck.momentTheme(at: date, calendar: calendar) == nil {
        if !seen.insert(thought.text).inserted { repeats += 1 }
    }
}
check(repeats == 0, "no repeats within a week (\(repeats))")

// The same hour gives the same line every time it's asked: widgets agree.
let noon = day("2026-12-08 12:30")
check(deck.thought(at: noon, calendar: calendar) == deck.thought(at: noon, calendar: calendar), "stable per hour")
check(deck.thought(at: noon, skip: 1, calendar: calendar) != deck.thought(at: noon, calendar: calendar), "another thought changes it")
check(deck.thought(at: day("2026-12-11 18:00"), calendar: calendar).theme == "week's end", "Friday evening")
check(deck.thought(at: day("2026-12-08 07:00"), calendar: calendar).theme == "beginnings and endings", "mornings")
check(!Deck.momentThemes.contains(deck.thought(at: day("2026-12-08 07:00"), skip: 1, calendar: calendar).theme),
      "asking for another leaves the morning theme for the general deck")

// Seasons.
check(Schedule.outfit(on: day("2026-12-08 12:00"), calendar: calendar) == "beanie", "Dec 8: beanie")
check(Schedule.outfit(on: day("2026-12-24 12:00"), calendar: calendar) == "santa", "Christmas Eve: Santa")
check(Schedule.outfit(on: day("2026-10-28 12:00"), calendar: calendar) == "witch", "Halloween week: witch")
check(Schedule.outfit(on: day("2027-01-01 12:00"), calendar: calendar) == "party", "New Year's Day: party")
check(Schedule.outfit(on: day("2026-07-04 12:00"), calendar: calendar) == nil, "summer: no hat")

// Every pose of every hour is a real frame, and has its hat where one exists.
let manifest = try! JSONDecoder().decode(
    Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: framesPath + "/manifest.json")))
var dressedPoses = 0
for quarter in 0..<96 {
    for date in [day("2026-12-08 00:00"), day("2026-07-08 00:00")] {
        let at = calendar.date(byAdding: .minute, value: quarter * 15, to: date)!
        let pose = Schedule.pose(at: at, calendar: calendar)
        check(manifest.animations[pose.animation] != nil, "pose \(pose.animation) exists")
        let outfit = Schedule.outfit(on: at, calendar: calendar)
        guard let file = manifest.file(for: pose, outfit: outfit) else { check(false, "file for \(pose)"); continue }
        check(FileManager.default.fileExists(atPath: framesPath + "/" + file), "\(file) is on disk")
        if outfit != nil, file.contains("~") { dressedPoses += 1 }
    }
}
check(dressedPoses == 96, "every December pose wears the beanie (\(dressedPoses)/96)")

// A day of widget snapshots: now, then each hour on the hour.
let moments = Moment.day(from: noon, hours: 24, skip: 0, deck: deck, calendar: calendar)
check(moments.count == 97, "97 snapshots: now, then every quarter hour for a day (\(moments.count))")
check(moments[1].date == day("2026-12-08 12:45"), "the second is on the next quarter hour")
check(moments[2].date == day("2026-12-08 13:00"), "then the hour")
check(Set(moments.prefix(9).map(\.pose)).count > 1, "the pose changes through the day")
check(moments[1].thought == moments[0].thought && moments[2].thought != moments[1].thought,
      "the line holds through the hour and changes on it")
check(Moment.day(from: noon, hours: 0, skip: 0, deck: deck, calendar: calendar).count == 1, "just now")
check(Schedule.pose(at: day("2026-12-08 02:00"), calendar: calendar).animation == "sleep", "asleep at 2am")

// Actions: every line you can mark done is one of his, word for word.
let actions = Actions.parse(try! String(contentsOfFile: actionsPath, encoding: .utf8))
let lineTexts = Set(thoughts.map(\.text))
check(actions.count >= 20, "actions.txt parses (\(actions.count))")
check(actions.isSubset(of: lineTexts), "every action is one of his lines: \(actions.subtracting(lineTexts).sorted())")

// One thing today: named in the morning, asked about in the evening, quiet at night.
var life = Life()
let morning = day("2026-12-08 09:00")
check(life.phase(at: morning, calendar: calendar) == .prompt, "morning, nothing named: the prompt")
check(life.phase(at: day("2026-12-08 19:00"), calendar: calendar) == .quiet, "evening, nothing named: quiet")
check(life.setToday("  Finish the chorus ", at: morning, calendar: calendar), "naming it changes the day")
check(!life.setToday("Finish the chorus", at: morning, calendar: calendar), "the same words change nothing")
check(life.phase(at: day("2026-12-08 12:00"), calendar: calendar) == .pending("Finish the chorus"), "named: pending, trimmed")
check(life.phase(at: day("2026-12-08 18:00"), calendar: calendar) == .ask("Finish the chorus"), "six o'clock: did you?")
check(life.phase(at: day("2026-12-08 23:30"), calendar: calendar) == .quiet, "night: quiet")
check(life.phase(at: day("2026-12-09 09:00"), calendar: calendar) == .prompt, "the next morning starts fresh")
check(life.madeCount == 0, "nothing in the room yet")
check(life.didToday(at: day("2026-12-08 20:00"), calendar: calendar), "did it")
check(!life.didToday(at: day("2026-12-08 20:05"), calendar: calendar), "did it twice counts once")
check(life.madeCount == 1 && life.inbox.first?.kind == .oneThing, "one thing in the room")
check(life.phase(at: day("2026-12-08 21:00"), calendar: calendar) == .done("Finish the chorus"), "done shows done")
check(life.reaction(at: day("2026-12-08 20:10")) == .did, "he reacts")
check(life.reaction(at: day("2026-12-08 20:25")) == nil, "for twenty minutes")
check(!life.restToday(at: day("2026-12-08 20:30"), calendar: calendar), "done can't become not today")
check(!life.setToday("Something else", at: day("2026-12-08 20:40"), calendar: calendar)
      && life.intention(on: morning, calendar: calendar)?.text == "Finish the chorus", "a day done can't be renamed")

var resting = Life()
_ = resting.setToday("Call Mum", at: morning, calendar: calendar)
check(resting.restToday(at: day("2026-12-08 19:00"), calendar: calendar), "not today")
check(resting.madeCount == 0 && resting.phase(at: day("2026-12-08 19:30"), calendar: calendar) == .quiet,
      "not today adds nothing and goes quiet")
check(resting.reaction(at: day("2026-12-08 19:01")) == .rest, "he takes it calmly")

// His lines you can act on: once a day each.
check(life.didLine("Ten minutes of sky.", at: morning, calendar: calendar), "a line done")
check(!life.didLine("Ten minutes of sky.", at: day("2026-12-08 15:00"), calendar: calendar), "the same line once a day")
check(life.didLine("Ten minutes of sky.", at: day("2026-12-09 10:00"), calendar: calendar), "and again tomorrow")
check(life.doneLines.count == 1, "yesterday's done lines are dropped (\(life.doneLines))")
check(life.madeCount == 3, "two lines and the one thing (\(life.madeCount))")

// A studio hour: running, then asking what was made, then quiet.
var studio = Life()
_ = studio.setToday("Finish the chorus", at: morning, calendar: calendar)
let session = studio.startStudio(minutes: 25, at: day("2026-12-08 10:00"), calendar: calendar)
check(session.thing == "Finish the chorus" && session.end == day("2026-12-08 10:25"), "25 minutes on the one thing")
check(studio.studio(at: day("2026-12-08 10:10")) == .running(end: day("2026-12-08 10:25"), thing: "Finish the chorus"), "running")
check(studio.studio(at: day("2026-12-08 11:00")) == .over(thing: "Finish the chorus"), "time's up: what did you make?")
check(studio.studio(at: day("2026-12-08 13:00")) == nil, "it stops asking after two hours")
check(studio.finishStudio(note: "  ", at: day("2026-12-08 10:30")) && studio.madeCount == 0, "nothing said, nothing added")
_ = studio.startStudio(minutes: 50, at: day("2026-12-08 14:00"), calendar: calendar)
check(studio.finishStudio(note: "The bridge", at: day("2026-12-08 14:50")) && studio.madeCount == 1, "what was made goes in")
check(studio.studioMinutes == 50, "the last length is remembered")

// The idea jar: kept once each, one a day round the jar, picked into today.
var jar = Life()
check(jar.suggestion(on: morning, calendar: calendar) == nil, "an empty jar suggests nothing")
check(jar.addIdea("  Record the hum ", at: morning), "an idea goes in, trimmed")
check(!jar.addIdea("record the hum", at: morning), "the same idea is kept once")
check(!jar.addIdea("   ", at: morning), "nothing said, nothing kept")
_ = jar.addIdea("Paint the door", at: morning)
let first = jar.suggestion(on: morning, calendar: calendar)
check(first != nil && first == jar.suggestion(on: day("2026-12-08 17:00"), calendar: calendar), "the same idea all day")
check(first != jar.suggestion(on: day("2026-12-09 09:00"), calendar: calendar), "another tomorrow")
_ = jar.setToday("Fix the bike", at: morning, calendar: calendar)
check(jar.pickIdea(first!.id, at: morning, calendar: calendar), "picked")
check(jar.intention(on: morning, calendar: calendar)?.text == first!.text, "it's today's one thing")
check(!jar.ideas.contains(where: { $0.id == first!.id }) && jar.ideas.contains(where: { $0.text == "Fix the bike" }),
      "it leaves the jar; what it replaced goes in")
_ = jar.didToday(at: day("2026-12-08 19:00"), calendar: calendar)
check(!jar.pickIdea(jar.ideas[0].id, at: day("2026-12-08 20:00"), calendar: calendar), "a day already done stays done")
for n in 0..<(Life.maxIdeas + 5) { _ = jar.addIdea("Idea \(n)", at: morning) }
check(jar.ideas.count == Life.maxIdeas && jar.ideas.last?.text == "Idea \(Life.maxIdeas + 4)", "the jar keeps the newest hundred")
check(jar.setMorning(8 * 60 + 30) && !jar.setMorning(8 * 60 + 30) && jar.morningMinutes == 510, "a morning time")
let jarRound = try! JSONDecoder().decode(Life.self, from: JSONEncoder().encode(jar))
check(jarRound == jar, "the jar survives the keychain")

// Filing: the app takes what's waiting; the count holds.
let ids = Set(life.inbox.prefix(2).map(\.id))
life.filed(ids, total: 2)
check(life.inbox.count == 1 && life.madeCount == 3, "filed two, one waiting, three in all")
let round = try! JSONDecoder().decode(Life.self, from: JSONEncoder().encode(life))
check(round == life, "the day survives the keychain")
check((try? JSONDecoder().decode(Life.self, from: Data("{}".utf8)))?.madeCount == 0, "an empty copy reads as an empty day")
check((try? JSONDecoder().decode(Life.self, from: Data(#"{"archived":7,"future":true}"#.utf8)))?.madeCount == 7,
      "unknown fields are ignored, known ones kept")

print("iPhone core checks passed: \(thoughts.count) lines and \(quotes.count) quotes, a week without repeats, seasons, every pose drawn, \(actions.count) actions, the day's one thing, the room, the studio and the idea jar.")
