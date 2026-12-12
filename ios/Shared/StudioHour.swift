// A studio hour: Rick puts his headphones on and keeps time while you make
// something — on the Lock Screen and in the Dynamic Island as a Live
// Activity, the one place iOS lets a widget count in real time. At the end he
// asks what you made, and that goes in his room.
//
// Compiled into the app and the widgets (the widgets draw the Live Activity
// and offer the buttons), but a Live Activity can only be started from the
// app's own process: StartStudio is a LiveActivityIntent, which iOS runs there
// even when it's tapped on a widget or in Control Center.

import ActivityKit
import Foundation
import UserNotifications
import WidgetKit

struct StudioAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var start: Date
        var end: Date
    }

    /// The day's one thing, if the hour is for it.
    var thing: String?
    var outfit: String?
}

enum StudioHour {
    /// 25 or 50 minutes. Launching with -studioTestMinutes N offers N first (for checking the ending).
    static var lengths: [Int] {
        let test = UserDefaults.standard.integer(forKey: "studioTestMinutes")
        return test > 0 ? [test, 25] : [25, 50]
    }
    private static let reminder = "studio-hour-end"

    /// Starts one: the shared day, the Live Activity, and a notification at the
    /// end if you've allowed them. Returns nil if the shared day couldn't be read.
    @discardableResult
    static func start(minutes: Int, at date: Date = Date()) async -> Studio? {
        var session: Studio?
        let saved = SharedLife.update { life in
            session = life.startStudio(minutes: minutes, at: date)
            return true
        }
        guard saved != nil, let session else { return nil }
        await endActivities()
        let attributes = StudioAttributes(thing: session.thing, outfit: Schedule.outfit(on: date))
        let content = ActivityContent(state: StudioAttributes.ContentState(start: session.start, end: session.end),
                                      staleDate: session.end)
        _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        await remind(at: session.end, thing: session.thing)
        WidgetCenter.shared.reloadAllTimelines()
        return session
    }

    /// The hour is over (or ended early): what was made goes in the room.
    static func finish(note: String) async {
        SharedLife.update { $0.finishStudio(note: note, at: Date()) }
        await endActivities()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [reminder])
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func endActivities() async {
        for activity in Activity<StudioAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Asked once, from the app, the first time you start one there.
    static func askToRemind() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    private static func remind(at end: Date, thing: String?) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = "Time."
        content.categoryIdentifier = Mornings.studioCategory
        content.body = thing.map { "What did you make for \u{201C}\($0)\u{201D}?" } ?? "What did you make?"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: reminder, content: content, trigger: trigger))
    }
}
