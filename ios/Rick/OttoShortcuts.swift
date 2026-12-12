// What you can say to Siri, and what Shortcuts and Spotlight offer, without
// setting anything up. Every phrase has to name the app.

import AppIntents

struct OttoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SetToday(),
            phrases: [
                "Tell \(.applicationName) my one thing",
                "Set my one thing in \(.applicationName)",
                "\(.applicationName), today I'll",
            ],
            shortTitle: "Today's one thing",
            systemImageName: "circle")
        AppShortcut(
            intent: AddIdea(),
            phrases: [
                "Give \(.applicationName) an idea",
                "Add an idea to \(.applicationName)",
                "\(.applicationName), I have an idea",
            ],
            shortTitle: "Add an idea",
            systemImageName: "lightbulb")
        AppShortcut(
            intent: DidToday(),
            phrases: [
                "I did my one thing in \(.applicationName)",
                "Tell \(.applicationName) I did it",
            ],
            shortTitle: "Did my one thing",
            systemImageName: "checkmark.circle")
        AppShortcut(
            intent: StartStudio(),
            phrases: [
                "Start a studio hour in \(.applicationName)",
                "\(.applicationName), studio hour",
            ],
            shortTitle: "Studio hour",
            systemImageName: "headphones")
    }
}
