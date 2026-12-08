// What the widget's buttons, the Control Center control and Shortcuts can do.
// Compiled into the app and the widgets; each changes the shared day
// (SharedStore.swift) and the widgets redraw from it.

import AppIntents
import Foundation
import WidgetKit

/// Did the day's one thing: it goes in the room.
struct DidToday: AppIntent {
    static var title: LocalizedStringResource = "Did my one thing"
    static var description = IntentDescription("Tell Rick you did today's one thing. It goes in his room.")

    func perform() async throws -> some IntentResult {
        SharedLife.update { $0.didToday(at: Date()) }
        return .result()
    }
}

/// Not today. Nothing lost.
struct RestToday: AppIntent {
    static var title: LocalizedStringResource = "Not today"
    static var description = IntentDescription("Let today's one thing go until tomorrow.")
    static var isDiscoverable = false

    func perform() async throws -> some IntentResult {
        SharedLife.update { $0.restToday(at: Date()) }
        return .result()
    }
}

/// Did what the line on the widget said.
struct DidLine: AppIntent {
    static var title: LocalizedStringResource = "Did it"
    static var description = IntentDescription("You did what Rick's line said.")
    static var isDiscoverable = false

    @Parameter(title: "Line") var text: String

    init() {}
    init(_ text: String) { self.text = text }

    func perform() async throws -> some IntentResult {
        SharedLife.update { $0.didLine(text, at: Date()) }
        return .result()
    }
}

/// A studio hour, from a widget, Control Center, the Action button or Siri.
/// Runs in the app's process, where a Live Activity can start.
struct StartStudio: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start a studio hour"
    static var description = IntentDescription("Rick puts his headphones on and keeps time while you make something.")

    /// 0: the length you used last.
    @Parameter(title: "Minutes", default: 0) var minutes: Int

    init() {}
    init(minutes: Int) { self.minutes = minutes }

    func perform() async throws -> some IntentResult {
        let length = minutes > 0 ? minutes : SharedLife.current.studioMinutes
        await StudioHour.start(minutes: max(1, length))
        return .result()
    }
}
