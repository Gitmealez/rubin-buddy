// The idea jar: write an idea down for another day, take one for today, and
// when Otto should ask each morning for the day's one thing.

import SwiftUI

struct IdeasSheet: View {
    @EnvironmentObject private var model: RickModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("An idea for another day", text: $draft, axis: .vertical)
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit(add)
                        Button("Add", action: add)
                            .fontWeight(.semibold)
                            .foregroundStyle(RickArt.orange)
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } footer: {
                    Text("On a day you haven't named a thing, Otto offers one of these back.")
                }

                Section("In the jar") {
                    if model.life.ideas.isEmpty {
                        Text("Nothing yet. Catch the next one here, with Siri (\u{201C}Give Otto an idea\u{201D}), or from the Lock Screen.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.life.ideas.reversed()) { idea in
                        HStack(alignment: .firstTextBaseline) {
                            Text(idea.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if canPick {
                                Button("Today") {
                                    model.pickIdea(idea)
                                    dismiss()
                                }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .tint(RickArt.orange)
                            }
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { model.removeIdea(idea) }
                        }
                    }
                }

                Section {
                    Toggle("Ask me each morning", isOn: Binding(
                        get: { model.life.morningMinutes != nil },
                        set: { model.setMorning($0 ? (model.life.morningMinutes ?? 8 * 60 + 30) : nil) }))
                    if let minutes = model.life.morningMinutes {
                        DatePicker("At", selection: Binding(
                            get: { Self.time(minutes) },
                            set: { model.setMorning(Self.minutes($0)) }),
                                   displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text("Mornings")
                } footer: {
                    Text("A notification you answer right there, without opening the app. Days you've already named aren't asked about.")
                }
            }
            .navigationTitle("Idea jar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onAppear {
                if model.catchingIdea {
                    model.catchingIdea = false
                    focused = true
                }
            }
        }
    }

    /// Today can still take one: nothing named, or named and not done yet.
    private var canPick: Bool { model.life.intention(on: Date())?.outcome == nil }

    private func add() {
        model.addIdea(draft)
        draft = ""
        focused = true
    }

    private static func time(_ minutes: Int) -> Date {
        Calendar.current.date(byAdding: .minute, value: minutes, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    private static func minutes(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 8) * 60 + (parts.minute ?? 30)
    }
}
