// Appended to RickCore.swift by ios/check-core.sh and run with the repo's
// lines.txt and frames folder as arguments.

let linesPath = CommandLine.arguments[1]
let framesPath = CommandLine.arguments[2]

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
let deck = Deck(thoughts)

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
for hour in 0..<24 {
    for date in [day("2026-12-08 00:00"), day("2026-07-08 00:00")] {
        let at = calendar.date(byAdding: .hour, value: hour, to: date)!
        let pose = Schedule.pose(at: at, calendar: calendar)
        check(manifest.animations[pose.animation] != nil, "pose \(pose.animation) exists")
        let outfit = Schedule.outfit(on: at, calendar: calendar)
        guard let file = manifest.file(for: pose, outfit: outfit) else { check(false, "file for \(pose)"); continue }
        check(FileManager.default.fileExists(atPath: framesPath + "/" + file), "\(file) is on disk")
        if outfit != nil, file.contains("~") { dressedPoses += 1 }
    }
}
check(dressedPoses == 24, "every December pose wears the beanie (\(dressedPoses)/24)")

// A day of widget snapshots: now, then each hour on the hour.
let moments = Moment.day(from: noon, hours: 24, skip: 0, deck: deck, calendar: calendar)
check(moments.count == 25, "25 snapshots")
check(moments[1].date == day("2026-12-08 13:00"), "the second is on the hour")
check(Schedule.pose(at: day("2026-12-08 02:00"), calendar: calendar).animation == "sleep", "asleep at 2am")

print("iPhone core checks passed: \(thoughts.count) lines, a week without repeats, seasons, every pose drawn.")
