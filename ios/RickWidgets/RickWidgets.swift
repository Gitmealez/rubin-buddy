// Otto on the home screen, the Lock Screen and the nightstand.
//
// A widget is a series of snapshots, not an animation: each one is a line
// and a still of him, worked out a day ahead — a new line every hour (his own,
// or a quote with who said it), a new pose every quarter hour, the seasonal
// hat by date. "Another thought" moves the whole day along by one line.
//
// Your day rides along (Shared/Glance.swift): the one thing you named, with
// Did it and a studio hour on the strip under his line; in the evening,
// whether you did it; his reaction when you do; the studio hour while it runs.
// The large widget shows his room, which fills up with what you make. Charging
// on its side at night (StandBy), the small one is just him, asleep, under stars.
//
// What it shares with the app (the Another count and your day) lives in the
// keychain (Shared/SharedStore.swift). Tapping it opens the app on that line.

import AppIntents
import SwiftUI
import WidgetKit

struct RickEntry: TimelineEntry {
    let date: Date
    let glance: Glance
}

struct RickProvider: TimelineProvider {
    func placeholder(in context: Context) -> RickEntry { entry(at: Date(), life: Life()) }

    func getSnapshot(in context: Context, completion: @escaping (RickEntry) -> Void) {
        completion(entry(at: Date(), life: SharedLife.current))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RickEntry>) -> Void) {
        let now = Date()
        let life = SharedLife.current
        let skip = SharedSkip.value
        var moments = Moment.day(from: now, hours: 24, skip: skip, deck: RickArt.deck)
        // Changes that don't fall on a quarter hour: a studio hour ending, its
        // question lapsing, his reaction fading.
        var extra: [Date] = []
        if let studio = life.studio {
            extra += [studio.end, studio.end.addingTimeInterval(Double(Life.studioAskHours) * 3600)]
        }
        if let reaction = life.reaction {
            extra.append(reaction.date.addingTimeInterval(Double(Life.reactionMinutes) * 60))
        }
        let last = moments.last?.date ?? now
        for date in extra where date > now && date < last && !moments.contains(where: { $0.date == date }) {
            moments += Moment.day(from: date, hours: 0, skip: skip, deck: RickArt.deck)
        }
        moments.sort { $0.date < $1.date }
        let entries = moments.map { RickEntry(date: $0.date, glance: Glance.make($0, life: life)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func entry(at date: Date, life: Life) -> RickEntry {
        let moment = Moment.day(from: date, hours: 0, skip: SharedSkip.value, deck: RickArt.deck)[0]
        return RickEntry(date: date, glance: Glance.make(moment, life: life))
    }
}

/// Tapped on the widget: the next line, now and for the rest of the day.
struct AnotherThought: AppIntent {
    static var title: LocalizedStringResource = "Another thought"
    static var description = IntentDescription("Otto says something else.")

    func perform() async throws -> some IntentResult {
        _ = SharedSkip.advance()
        return .result()
    }
}

struct RickWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.widgetContentMargins) private var margins
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    let entry: RickEntry

    /// Clear or Tinted home screen: iOS drops the background and tints
    /// everything but Rick.
    private var accented: Bool { rendering == .accented }
    private var moment: Moment { entry.glance.moment }

    /// On the Lock Screen a tap goes to the day's one thing when that's what it shows.
    private var link: URL {
        let lock = family == .accessoryRectangular || family == .accessoryInline
        guard lock, entry.glance.studio == nil else { return entry.glance.link }
        switch entry.glance.phase {
        case .prompt, .pending, .ask: return URL(string: "rick://today")!
        default: return entry.glance.link
        }
    }

    /// StandBy: the phone charging on its side, the background gone.
    private var nightstand: Bool { family == .systemSmall && !showsBackground && !accented }

    private var sprite: UIImage? {
        RickArt.image(for: moment.pose, outfit: moment.outfit)
    }

    var body: some View {
        content
            .widgetURL(link)
            .containerBackground(for: .widget) {
                if family == .systemMedium {
                    Sky.gradient(at: moment.date)
                } else {
                    scheme == .dark ? RickArt.night : RickArt.paper
                }
            }
    }

    @ViewBuilder private var content: some View {
        if nightstand {
            NightstandRick(moment: moment).padding(margins)
        } else if family == .systemMedium {
            // Edge to edge, so he can stand on the widget's floor.
            MediumRick(glance: entry.glance, accented: accented, another: another(compact: true))
        } else {
            framed.padding(margins)
        }
    }

    @ViewBuilder private var framed: some View {
        switch family {
        case .systemSmall:
            small
        case .systemLarge:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(entry.date, format: .dateTime.weekday(.wide).hour())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !entry.glance.replaced { another(compact: true) }
                }
                ThoughtText(text: moment.thought.shown, size: 22)
                    .lineLimit(4)
                    .layoutPriority(1)
                author.layoutPriority(1)
                RoomView(count: entry.glance.roomCount, pose: moment.pose, outfit: moment.outfit, date: moment.date)
                    .frame(maxHeight: .infinity)
                TodayStrip(glance: entry.glance, ink: .primary, accented: accented, roomy: true)
            }
        case .accessoryRectangular:
            rectangular
        case .accessoryInline:
            if entry.glance.studio == nil, case .pending(let thing) = entry.glance.phase {
                Text("Today: \(thing)")
            } else if entry.glance.studio == nil, case .done(let thing) = entry.glance.phase {
                Text("\(Image(systemName: "checkmark.circle")) \(thing)")
            } else if let who = moment.thought.author {
                Text("\(who): \(moment.thought.text)")
            } else {
                Text(moment.thought.text)
            }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if let icon = RickArt.image("menubar.png") {
                    Image(uiImage: icon)
                        .interpolation(.none)
                        .resizable()
                        .renderingMode(.template)
                        .padding(10)
                        .widgetAccentable()
                }
            }
        default:
            ThoughtText(text: moment.thought.text)
        }
    }

    /// The small widget: his line and him; in the evening, the question.
    @ViewBuilder private var small: some View {
        if entry.glance.asking {
            VStack(alignment: .leading, spacing: 6) {
                Text("DID YOU DO IT?")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(.secondary)
                ThoughtText(text: moment.thought.text, size: 15)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    RickSprite(image: sprite, maxPoints: 2)
                    VStack(spacing: 8) {
                        smallButton(DidToday(), "checkmark", "Did it")
                        smallButton(RestToday(), "moon.zzz", "Not today")
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                // A quote can run to 123 characters, more than twice his
                // longest line: it takes the room and Rick gets smaller.
                ThoughtText(text: moment.thought.shown, size: 14)
                    .lineLimit(moment.thought.isQuote ? 7 : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                author.layoutPriority(1)
                HStack(alignment: .bottom) {
                    RickSprite(image: sprite, maxPoints: 2)
                    if !entry.glance.replaced { another(compact: true) }
                }
            }
        }
    }

    /// On the Lock Screen: the studio hour's countdown, the day's one thing, or his line.
    @ViewBuilder private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            switch (entry.glance.studio, entry.glance.phase) {
            case (.running(let end, let thing), _):
                Text("Studio hour").font(.caption2.weight(.semibold)).widgetAccentable()
                Text(timerInterval: entry.date...max(entry.date, end), countsDown: true)
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                if let thing { Text(thing).font(.caption).lineLimit(1) }
            case (_, .prompt) where entry.glance.suggestion != nil:
                Label("From your jar", systemImage: "lightbulb")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(entry.glance.suggestion!.text)
                    .font(.custom("Georgia", size: 15, relativeTo: .body))
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
            case (_, .prompt):
                Text("Today").font(.caption2.weight(.semibold)).widgetAccentable()
                Text("What's your one thing?")
                    .font(.custom("Georgia", size: 15, relativeTo: .body))
                    .lineLimit(2)
            case (_, .done(let thing)):
                Label("Done today", systemImage: "checkmark.circle.fill")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(thing)
                    .font(.custom("Georgia", size: 15, relativeTo: .body))
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
            case (_, .pending(let thing)), (_, .ask(let thing)):
                Text("Today").font(.caption2.weight(.semibold)).widgetAccentable()
                Text(thing)
                    .font(.custom("Georgia", size: 15, relativeTo: .body))
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
            default:
                Text(moment.thought.author ?? "Otto")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(moment.thought.text)
                    .font(.custom("Georgia", size: 14, relativeTo: .body))
                    .lineLimit(4)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Who said it, under a quote; nothing under his own lines.
    @ViewBuilder private var author: some View {
        if let who = moment.thought.author {
            Text("— \(who)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func smallButton(_ intent: some AppIntent, _ symbol: String, _ label: String) -> some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .frame(width: 36, height: 36)
                .background(Circle().fill(accented ? AnyShapeStyle(Color.primary.opacity(0.2)) : AnyShapeStyle(RickArt.orange.opacity(0.15))))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(accented ? AnyShapeStyle(.primary) : AnyShapeStyle(RickArt.orange))
        .accessibilityLabel(label)
    }

    private func another(compact: Bool) -> some View {
        Button(intent: AnotherThought()) {
            if compact {
                // A fingertip-sized target round a small glyph; the negative
                // padding keeps the layout as if it were only the glyph, so a
                // near miss changes the line instead of opening the app.
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .padding(-15)
            } else {
                Label("Another", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(accented ? AnyShapeStyle(.primary) : AnyShapeStyle(RickArt.orange))
        .accessibilityLabel("Another thought")
    }
}

struct RickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RickWidget", provider: RickProvider()) { entry in
            RickWidgetView(entry: entry)
        }
        .configurationDisplayName("Otto")
        .description("A thought every hour, your one thing for the day, and his room filling up with what you make.")
        .contentMarginsDisabled()  // the medium widget runs edge to edge; the rest pad themselves
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryRectangular, .accessoryInline, .accessoryCircular,
        ])
    }
}

@main
struct RickWidgets: WidgetBundle {
    var body: some Widget {
        RickWidget()
        StudioLockWidget()
        IdeaLockWidget()
        StudioActivity()
        StudioControl()
        IdeaControl()
    }
}
