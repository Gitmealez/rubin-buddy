// Naming the day's one thing without opening the app: a question each morning
// that you answer right in the notification (or take the jar's idea with one
// button), and the studio hour's "What did you make?", answered the same way.
//
// Morning questions are planned a week ahead as one-off notifications, and
// planned again whenever the day changes, so a day you've already named is
// never asked about. Compiled into the app and the widgets: both re-plan after
// a change. The answers are handled in the app (RickApp.swift, NotificationAnswers).

import Foundation
import UserNotifications

enum Mornings {
    static let askCategory = "otto.morning"
    static let jarCategory = "otto.morning.jar"
    static let studioCategory = "otto.studio"
    static let answerAction = "otto.answer"
    static let pickAction = "otto.pick"
    private static let prefix = "otto.morning."
    private static let days = 7

    /// The categories and their buttons. Registered by the app at launch.
    static func register() {
        let answer = UNTextInputNotificationAction(
            identifier: answerAction, title: "Name it", options: [],
            textInputButtonTitle: "Set", textInputPlaceholder: "Today I'll…")
        let pick = UNNotificationAction(identifier: pickAction, title: "Do the jar's idea", options: [])
        let made = UNTextInputNotificationAction(
            identifier: answerAction, title: "Tell him", options: [],
            textInputButtonTitle: "Done", textInputPlaceholder: "I made…")
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: askCategory, actions: [answer], intentIdentifiers: []),
            UNNotificationCategory(identifier: jarCategory, actions: [pick, answer], intentIdentifiers: []),
            UNNotificationCategory(identifier: studioCategory, actions: [made], intentIdentifiers: []),
        ])
    }

    /// Asks for permission if it hasn't been asked yet. True if notifications can be shown.
    static func allow() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default: return false
        }
    }

    /// The next week of morning questions, from the shared day as it is now.
    static func plan(_ life: Life, now: Date = Date(), calendar: Calendar = .current) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard let minutes = life.morningMinutes else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let today = calendar.startOfDay(for: now)
        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let at = calendar.date(byAdding: .minute, value: minutes, to: day),
                  at > now, life.intention(on: at, calendar: calendar) == nil
            else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Morning."
            if let idea = life.suggestion(on: at, calendar: calendar) {
                content.body = "What's your one thing today? From your jar: \u{201C}\(idea.text)\u{201D}"
                content.categoryIdentifier = jarCategory
                content.userInfo = ["idea": idea.id]
            } else {
                content.body = "What's your one thing today?"
                content.categoryIdentifier = askCategory
            }
            content.sound = .default
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            let request = UNNotificationRequest(
                identifier: prefix + Life.day(at, calendar: calendar), content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
            try? await center.add(request)
        }
    }
}
