// The studio hour on the Lock Screen, in the Dynamic Island, and as a button
// in Control Center (also on the Lock Screen and the Action button).

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct StudioActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StudioAttributes.self) { context in
            StudioLockScreen(context: context)
                .activityBackgroundTint(RickArt.night.opacity(0.92))
                .activitySystemActionForegroundColor(RickArt.paper)
                .widgetURL(URL(string: "rick://studio"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StudioRick(context: context, points: 2)
                        .frame(width: 52, height: 76)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StudioClock(context: context, size: 30)
                        .foregroundStyle(RickArt.paper)
                        .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.isStale ? "Time." : "STUDIO HOUR")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(RickArt.paper.opacity(0.6))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(StudioWords.headline(context))
                            .font(.custom("Georgia", fixedSize: 17))
                            .foregroundStyle(RickArt.paper)
                            .lineLimit(2)
                        if !context.isStale {
                            ProgressView(timerInterval: context.state.start...context.state.end, countsDown: false) {
                                EmptyView()
                            } currentValueLabel: {
                                EmptyView()
                            }
                            .tint(RickArt.orange)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "headphones")
                    .foregroundStyle(RickArt.orange)
            } compactTrailing: {
                StudioClock(context: context, size: 14)
                    .foregroundStyle(RickArt.paper)
                    .frame(maxWidth: 44)
            } minimal: {
                Image(systemName: context.isStale ? "checkmark" : "headphones")
                    .foregroundStyle(RickArt.orange)
            }
            .widgetURL(URL(string: "rick://studio"))
            .keylineTint(RickArt.orange)
        }
    }
}

enum StudioWords {
    static func headline(_ context: ActivityViewContext<StudioAttributes>) -> String {
        if context.isStale { return "What did you make?" }
        return context.attributes.thing ?? "Make something."
    }
}

/// Rick with his headphones on, or — time's up — looking pleased.
struct StudioRick: View {
    let context: ActivityViewContext<StudioAttributes>
    var points: CGFloat = 2

    var body: some View {
        let pose = context.isStale ? Pose(animation: "proud", frame: 6) : Pose(animation: "groove", frame: 0)
        RickSprite(image: RickArt.image(for: pose, outfit: context.attributes.outfit), maxPoints: points)
    }
}

/// Minutes left, counting down by itself; "0:00" once it's over.
struct StudioClock: View {
    let context: ActivityViewContext<StudioAttributes>
    var size: CGFloat

    var body: some View {
        Group {
            if context.isStale {
                Text("0:00")
            } else {
                Text(timerInterval: context.state.start...context.state.end, countsDown: true)
            }
        }
        .font(.system(size: size, weight: .semibold).monospacedDigit())
        .multilineTextAlignment(.trailing)
    }
}

struct StudioLockScreen: View {
    let context: ActivityViewContext<StudioAttributes>

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            StudioRick(context: context, points: 2)
                .frame(width: 52, height: 76)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(context.isStale ? "TIME" : "STUDIO HOUR")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(RickArt.paper.opacity(0.6))
                    Spacer()
                    if !context.isStale {
                        StudioClock(context: context, size: 26)
                            .foregroundStyle(RickArt.paper)
                    }
                }
                Text(StudioWords.headline(context))
                    .font(.custom("Georgia", fixedSize: 19))
                    .foregroundStyle(RickArt.paper)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if context.isStale {
                    Text("Tap to tell him.")
                        .font(.caption)
                        .foregroundStyle(RickArt.paper.opacity(0.65))
                } else {
                    ProgressView(timerInterval: context.state.start...context.state.end, countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(RickArt.orange)
                }
            }
        }
        .padding(16)
    }
}

/// Control Center, the Lock Screen's controls and the Action button: one tap,
/// a studio hour of the length you used last.
struct StudioControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "StudioControl") {
            ControlWidgetButton(action: StartStudio()) {
                Label("Studio hour", systemImage: "headphones")
            }
        }
        .displayName("Studio hour")
        .description("Rick keeps time while you make something.")
    }
}
