// Two round Lock Screen buttons, each its own widget so you can have either:
// a studio hour (its ring counting down while one is on) and the idea jar.
// And the idea jar's control, for Control Center and the Action button.

import AppIntents
import SwiftUI
import WidgetKit

/// Start a studio hour from the Lock Screen; while one runs, its ring.
struct StudioLockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OttoStudioLock", provider: RickProvider()) { entry in
            StudioLockView(glance: entry.glance)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Studio hour")
        .description("One tap and Otto keeps time while you make something.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct StudioLockView: View {
    let glance: Glance

    var body: some View {
        switch glance.studio {
        case .running(let end, _):
            let start = min(glance.studioStart ?? end.addingTimeInterval(-25 * 60), end)
            ProgressView(timerInterval: start...end, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                Image(systemName: "headphones").font(.system(size: 18, weight: .semibold))
            }
            .progressViewStyle(.circular)
            .widgetAccentable()
            .widgetURL(URL(string: "rick://studio"))
        case .over:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "headphones").font(.system(size: 14, weight: .semibold))
                    Text("Made?").font(.system(size: 11, weight: .bold))
                }
            }
            .widgetURL(URL(string: "rick://studio"))
            .accessibilityLabel("Time's up. What did you make?")
        case nil:
            Button(intent: StartStudio()) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "headphones").font(.system(size: 22, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .widgetAccentable()
            .accessibilityLabel("Start a studio hour")
        }
    }
}

/// Catch an idea from the Lock Screen: opens the app ready to write it down.
struct IdeaLockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OttoIdeaLock", provider: StillProvider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "lightbulb").font(.system(size: 22, weight: .semibold))
            }
            .widgetAccentable()
            .widgetURL(URL(string: "rick://idea"))
            .accessibilityLabel("Catch an idea")
            .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Idea jar")
        .description("Catch an idea the moment you have it. Otto offers it back on a day you haven't named a thing.")
        .supportedFamilies([.accessoryCircular])
    }
}

/// A widget that never changes.
struct StillProvider: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }
    func placeholder(in context: Context) -> Entry { Entry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: Date())], policy: .never))
    }
}

/// Control Center and the Action button: straight to a new idea.
struct IdeaControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "IdeaControl") {
            ControlWidgetButton(action: CatchIdea()) {
                Label("Catch an idea", systemImage: "lightbulb")
            }
        }
        .displayName("Catch an idea")
        .description("Open Otto ready to write an idea into the jar.")
    }
}
