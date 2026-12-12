// What the widget's buttons, the Control Center control and Shortcuts can do.
// Compiled into the app and the widgets; each changes the shared day
// (SharedStore.swift) and the widgets redraw from it.

import AppIntents
import Foundation
import WidgetKit

/// Did the day's one thing: it goes in the room.
struct DidToday: AppIntent {
    static var title: LocalizedStringResource = "Did my one thing"
    static var description = IntentDescription("Tell Otto you did today's one thing. It goes in his room.")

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
    static var description = IntentDescription("You did what Otto's line said.")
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
    static var description = IntentDescription("Otto puts his headphones on and keeps time while you make something.")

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

// MARK: Naming the day and the idea jar, without opening the app

/// Name the day's one thing: from Siri ("Tell Otto my one thing") or Shortcuts.
struct SetToday: AppIntent {
    static var title: LocalizedStringResource = "Set today's one thing"
    static var description = IntentDescription("Name the one thing you'll make or do today. Otto keeps it on your widgets.")

    @Parameter(title: "One thing", requestValueDialog: "What's your one thing today?")
    var text: String

    init() {}
    init(text: String) { self.text = text }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return .result(dialog: "Nothing named. Tell me when you know.") }
        guard let life = SharedLife.update({ $0.setToday(words, at: Date()) }) ?? SharedLife.load() else {
            return .result(dialog: "I couldn't write it down. Open Otto and try there.")
        }
        await Mornings.plan(life)
        WidgetCenter.shared.reloadAllTimelines()
        if let it = life.intention(on: Date()), it.outcome != nil {
            return .result(dialog: "Today's already settled. Tomorrow, then.")
        }
        return .result(dialog: "Got it. Today: \(words).")
    }
}

/// Into the jar, for another day: from Siri ("Give Otto an idea") or Shortcuts.
struct AddIdea: AppIntent {
    static var title: LocalizedStringResource = "Add an idea"
    static var description = IntentDescription("Put an idea in Otto's jar. On a day you haven't named a thing, he'll offer it back.")

    @Parameter(title: "Idea", requestValueDialog: "What's the idea?")
    var text: String

    init() {}
    init(text: String) { self.text = text }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return .result(dialog: "Nothing to keep.") }
        guard let life = SharedLife.update({ $0.addIdea(words, at: Date()) }) ?? SharedLife.load() else {
            return .result(dialog: "I couldn't write it down. Open Otto and try there.")
        }
        await Mornings.plan(life)
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "In the jar.")
    }
}

/// The jar's idea, tapped on a widget: today's one thing.
struct PickIdea: AppIntent {
    static var title: LocalizedStringResource = "Do this idea today"
    static var description = IntentDescription("Make an idea from the jar today's one thing.")
    static var isDiscoverable = false

    @Parameter(title: "Idea") var id: String

    init() {}
    init(_ id: String) { self.id = id }

    func perform() async throws -> some IntentResult {
        if let life = SharedLife.update({ $0.pickIdea(id, at: Date()) }) { await Mornings.plan(life) }
        return .result()
    }
}

/// Control Center, the Action button: open the app ready to write an idea down.
struct CatchIdea: AppIntent {
    static var title: LocalizedStringResource = "Catch an idea"
    static var description = IntentDescription("Open Otto ready to write an idea into the jar.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRoute.go("idea")
        return .result()
    }
}

/// Where an intent or a notification asked the app to go, for the app to
/// pick up when it's ready: "idea", "today" or "studio".
@MainActor
enum AppRoute {
    static let changed = Notification.Name("otto.route")
    private(set) static var pending: String?

    static func go(_ place: String) {
        pending = place
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static func take() -> String? {
        defer { pending = nil }
        return pending
    }
}
