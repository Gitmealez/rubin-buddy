// Rick on the home screen and the Lock Screen.
//
// A widget is a series of snapshots, not an animation: each one is a line
// and a still of him, worked out a day ahead — a new line every hour (his own,
// or a quote with who said it), a new pose every quarter hour, the seasonal
// hat by date. "Another thought" moves the whole day along by one line.
// Everything it needs is bundled in this extension, so it shares nothing with
// the app (free Apple IDs may not get a shared container); tapping it opens
// the app on the same line.

import AppIntents
import SwiftUI
import WidgetKit

private let skipKey = "rickSkip"

struct RickEntry: TimelineEntry {
    let date: Date
    let moment: Moment
}

struct RickProvider: TimelineProvider {
    func placeholder(in context: Context) -> RickEntry { entry(at: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (RickEntry) -> Void) {
        completion(entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RickEntry>) -> Void) {
        let skip = UserDefaults.standard.integer(forKey: skipKey)
        let moments = Moment.day(from: Date(), hours: 24, skip: skip, deck: RickArt.deck)
        completion(Timeline(entries: moments.map { RickEntry(date: $0.date, moment: $0) }, policy: .atEnd))
    }

    private func entry(at date: Date) -> RickEntry {
        let skip = UserDefaults.standard.integer(forKey: skipKey)
        return RickEntry(date: date, moment: Moment.day(from: date, hours: 0, skip: skip, deck: RickArt.deck)[0])
    }
}

/// Tapped on the widget: the next line, now and for the rest of the day.
struct AnotherThought: AppIntent {
    static var title: LocalizedStringResource = "Another thought"
    static var description = IntentDescription("Rick says something else.")

    func perform() async throws -> some IntentResult {
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: skipKey) + 1, forKey: skipKey)
        return .result()
    }
}

struct RickWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.widgetContentMargins) private var margins
    let entry: RickEntry

    /// Clear or Tinted home screen: iOS drops the background and tints
    /// everything but Rick.
    private var accented: Bool { rendering != .fullColor }

    private var sprite: UIImage? {
        RickArt.image(for: entry.moment.pose, outfit: entry.moment.outfit)
    }

    var body: some View {
        content
            .widgetURL(entry.moment.thought.link)
            .containerBackground(for: .widget) {
                if family == .systemMedium {
                    Sky.gradient(at: entry.moment.date)
                } else {
                    scheme == .dark ? RickArt.night : RickArt.paper
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .systemMedium:
            // Edge to edge, so he can stand on the widget's floor.
            MediumRick(moment: entry.moment, accented: accented, another: another(compact: true))
        default:
            framed.padding(margins)
        }
    }

    @ViewBuilder private var framed: some View {
        switch family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 4) {
                // A quote can run to 115 characters, more than twice his
                // longest line: it takes the room and Rick gets smaller.
                ThoughtText(text: entry.moment.thought.shown, size: 14)
                    .lineLimit(entry.moment.thought.isQuote ? 7 : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                author.layoutPriority(1)
                HStack(alignment: .bottom) {
                    RickSprite(image: sprite, maxPoints: 2)
                    another(compact: true)
                }
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 12) {
                Text(entry.date, format: .dateTime.weekday(.wide).hour())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ThoughtText(text: entry.moment.thought.shown, size: 24)
                    .lineLimit(6)
                    .layoutPriority(1)
                author.layoutPriority(1)
                RickSprite(image: sprite, maxPoints: 6)
                HStack {
                    Spacer()
                    another(compact: false)
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.moment.thought.author ?? "Rick")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(entry.moment.thought.text)
                    .font(.custom("Georgia", size: 14, relativeTo: .body))
                    .lineLimit(4)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            if let who = entry.moment.thought.author {
                Text("\(who): \(entry.moment.thought.text)")
            } else {
                Text(entry.moment.thought.text)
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
            ThoughtText(text: entry.moment.thought.text)
        }
    }

    /// Who said it, under a quote; nothing under his own lines.
    @ViewBuilder private var author: some View {
        if let who = entry.moment.thought.author {
            Text("— \(who)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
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
        .configurationDisplayName("Rick")
        .description("A thought every hour — his, or a quote from someone who kept it simple. He sleeps at night.")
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
    }
}
