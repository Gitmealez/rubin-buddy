// What a widget shows at one moment, once your day is taken into account: his
// line (or his word on what you just did, or the studio hour), the pose to go
// with it, and the strip along the bottom of the bubble — the day's one thing
// and its buttons.
//
// Shared with the app so its -widgetGallery can draw every state.

import AppIntents
import SwiftUI

struct Glance: Hashable {
    var moment: Moment
    var phase: TodayPhase
    var studio: StudioPhase?
    /// The line is one you can go and do, not done yet today, and no strip is in the way.
    var markable: Bool
    var roomCount: Int
    /// He's saying something about your day instead of his line: Another has nothing to change.
    var replaced: Bool
    /// Nothing named yet today: the jar's idea for the day, if there's anything in the jar.
    var suggestion: Idea? = nil
    /// When the studio hour that's on began, for the Lock Screen's ring.
    var studioStart: Date? = nil

    static func make(_ base: Moment, life: Life, calendar: Calendar = .current) -> Glance {
        let date = base.date
        var moment = base
        let phase = life.phase(at: date, calendar: calendar)
        let studio = life.studio(at: date)
        let quarter = calendar.component(.minute, from: date) / 15
        func say(_ text: String, _ theme: String, _ pose: Pose) {
            moment = Moment(date: date, thought: Thought(text: text, theme: theme), pose: pose, outfit: base.outfit)
        }
        switch (studio, life.reaction(at: date)) {
        case (.running(let end, _), _):
            say("In the studio until \(end.formatted(date: .omitted, time: .shortened)).", "studio hour",
                Pose(animation: "groove", frame: quarter % 4))
        case (.over, _):
            say("Time. What did you make?", "studio hour", Pose(animation: "proud", frame: 6))
        case (nil, .did):
            say(Life.reactionLine(.did, count: life.madeCount), "the room", Pose(animation: "fistpump", frame: 1))
        case (nil, .rest):
            say(Life.reactionLine(.rest, count: life.madeCount), "today", Pose(animation: "nod", frame: 2))
        case (nil, nil):
            if case .ask(let thing) = phase { say(thing, "did you do it?", base.pose) }
        }
        let stripShown: Bool = {
            switch phase {
            case .pending, .ask: return true
            default: return false
            }
        }()
        // Your own idea from the jar comes before one of his lines to go and do.
        let suggestion = phase == .prompt && studio == nil ? life.suggestion(on: date, calendar: calendar) : nil
        let markable = moment == base && !stripShown && studio == nil && suggestion == nil
            && RickArt.actions.contains(base.thought.text) && !life.didLine(base.thought.text, on: date, calendar: calendar)
        return Glance(moment: moment, phase: phase, studio: studio, markable: markable, roomCount: life.madeCount,
                      replaced: moment != base, suggestion: suggestion, studioStart: studio == nil ? nil : life.studio?.start)
    }

    /// Where tapping the widget goes: the studio while an hour is on, else the line.
    var link: URL {
        studio != nil ? URL(string: "rick://studio")! : moment.thought.link
    }

    /// Whether the bubble's line is the day's one thing, asked about.
    var asking: Bool {
        if case .ask = phase, studio == nil, moment.thought.theme == "did you do it?" { return true }
        return false
    }
}

/// The strip along the bottom of the bubble: the day's one thing, with Did it
/// and a studio hour for it; in the evening, Did it or Not today; in the
/// morning, a way in to name it. Or, under a line you can go and do, Did it.
struct TodayStrip: View {
    let glance: Glance
    let ink: Color
    let accented: Bool
    /// Room for words: the large widget has more than the medium.
    var roomy = false

    private var accent: AnyShapeStyle { accented ? AnyShapeStyle(.primary) : AnyShapeStyle(RickArt.orange) }

    var body: some View {
        if glance.studio == nil { content }
    }

    @ViewBuilder private var content: some View {
        switch glance.phase {
        case .prompt where !glance.markable && glance.suggestion != nil:
            // Nothing named, and an idea in the jar: offer it. The words open
            // the app to name something else instead.
            let idea = glance.suggestion!
            HStack(spacing: 8) {
                Image(systemName: "lightbulb")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Link(destination: URL(string: "rick://today")!) {
                    Text(idea.text)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button(intent: PickIdea(idea.id)) {
                    Text("Today")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Capsule().strokeBorder(accent, lineWidth: 1.2))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Make \(idea.text) today's one thing")
            }
        case .prompt where !glance.markable:
            Link(destination: URL(string: "rick://today")!) {
                HStack(spacing: 4) {
                    Text("What's your one thing today?")
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        case .pending(let thing):
            // A to-do: tick it off at the front, start a studio hour for it at
            // the end. Fingertip-sized targets round small glyphs, a whole
            // line apart so they never overlap; the words open the app to change it.
            HStack(spacing: 8) {
                icon(DidToday(), "circle", label: "Did it: \(thing)")
                Link(destination: URL(string: "rick://today")!) {
                    Text(thing)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                icon(StartStudio(), "headphones", label: "Start a studio hour for it")
                    .padding(.leading, 6)
            }
        case .ask:
            if glance.asking {
                HStack(spacing: 10) {
                    Button(intent: DidToday()) {
                        Label("Did it", systemImage: "checkmark")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(accented ? AnyShapeStyle(Color.primary.opacity(0.2)) : AnyShapeStyle(RickArt.orange)))
                            .foregroundStyle(accented ? AnyShapeStyle(.primary) : AnyShapeStyle(RickArt.paper))
                    }
                    .buttonStyle(.plain)
                    Button(intent: RestToday()) {
                        Text("Not today")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .foregroundStyle(ink.opacity(0.7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        case .done(let thing) where roomy:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                Text(thing).lineLimit(1).foregroundStyle(ink.opacity(0.7))
            }
            .font(.system(size: 13, weight: .semibold))
        default:
            if glance.markable {
                HStack {
                    Spacer()
                    Button(intent: DidLine(glance.moment.thought.text)) {
                        Label("Did it", systemImage: "circle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("I did it")
                }
            }
        }
    }

    private func icon(_ intent: some AppIntent, _ symbol: String, label: String) -> some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .padding(-14)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
