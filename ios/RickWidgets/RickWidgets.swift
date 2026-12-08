// Rick on the home screen and the Lock Screen.
//
// A widget is a series of snapshots, not an animation: each one is a line
// and a still of him, worked out a day ahead — a new line every hour, a pose
// for the time of day, the seasonal hat by date. "Another thought" moves the
// whole day along by one line. Everything it needs is bundled in this
// extension, so it shares nothing with the app (free Apple IDs may not get
// a shared container); tapping it opens the app on the same line.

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
    let entry: RickEntry

    private var sprite: UIImage? {
        RickArt.image(for: entry.moment.pose, outfit: entry.moment.outfit)
    }

    var body: some View {
        content
            .widgetURL(entry.moment.thought.link)
            .containerBackground(for: .widget) { scheme == .dark ? RickArt.night : RickArt.paper }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 4) {
                ThoughtText(text: entry.moment.thought.text, size: 14)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .bottom) {
                    RickSprite(image: sprite, maxPoints: 2)
                    another(compact: true)
                }
            }
        case .systemMedium:
            HStack(alignment: .bottom, spacing: 12) {
                RickSprite(image: sprite, maxPoints: 3)
                    .frame(width: 80)
                VStack(alignment: .leading, spacing: 8) {
                    Spacer(minLength: 0)
                    ThoughtText(text: entry.moment.thought.text, size: 18)
                        .lineLimit(4)
                    another(compact: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 12) {
                Text(entry.date, format: .dateTime.weekday(.wide).hour())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ThoughtText(text: entry.moment.thought.text, size: 24)
                    .lineLimit(5)
                RickSprite(image: sprite, maxPoints: 6)
                HStack {
                    Spacer()
                    another(compact: false)
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("Rick")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(entry.moment.thought.text)
                    .font(.custom("Georgia", size: 14, relativeTo: .body))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            Text(entry.moment.thought.text)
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

    private func another(compact: Bool) -> some View {
        Button(intent: AnotherThought()) {
            if compact {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            } else {
                Label("Another", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(RickArt.orange)
        .accessibilityLabel("Another thought")
    }
}

struct RickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RickWidget", provider: RickProvider()) { entry in
            RickWidgetView(entry: entry)
        }
        .configurationDisplayName("Rick")
        .description("A thought, a new one every hour. He sleeps at night.")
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
