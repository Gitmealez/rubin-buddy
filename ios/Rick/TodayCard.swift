// The day's one thing, under him. Name it; then tick it off, start a studio
// hour for it, or, in the evening, let it go. The widgets show the same day:
// what you tick here they tick, and the other way round.

import SwiftUI

struct TodayCard: View {
    @EnvironmentObject private var model: RickModel
    @FocusState private var focused: Bool
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        let today = model.life.intention(on: Date())
        VStack(alignment: .leading, spacing: 10) {
            Text("TODAY")
                .font(.caption2.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
            if editing || today == nil {
                field
            } else if let today {
                switch today.outcome {
                case nil: pending(today.text)
                case .did: done(today.text)
                case .rest:
                    Text("Not today. Tomorrow, then.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear(perform: answerLink)
        .onChange(of: model.askingToday) { _, _ in answerLink() }
        .onChange(of: focused) { _, now in
            if !now { save() }
        }
    }

    /// A widget's "What's your one thing today?" opened the app.
    private func answerLink() {
        guard model.askingToday else { return }
        model.askingToday = false
        let today = model.life.intention(on: Date())
        guard today == nil || today?.outcome == nil else { return }
        startEditing(today?.text ?? "")
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("What's your one thing today?", text: $draft)
                    .font(.body.weight(.semibold))
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(save)
                if focused || editing {
                    Button("Done", action: save)
                        .fontWeight(.semibold)
                        .foregroundStyle(RickArt.orange)
                }
            }
            // Nothing named yet: the jar's idea for today, one tap to take it.
            if !editing, draft.isEmpty, let idea = model.suggestion {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb")
                        .foregroundStyle(RickArt.orange)
                    Text(idea.text)
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Today") {
                        focused = false
                        model.pickIdea(idea)
                    }
                    .fontWeight(.semibold)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(RickArt.orange)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("From your jar: \(idea.text)")
            }
        }
    }

    private func pending(_ thing: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button(action: model.didToday) {
                    Image(systemName: "circle")
                        .font(.title2)
                        .foregroundStyle(RickArt.orange)
                }
                .accessibilityLabel("Did it: \(thing)")
                Button { startEditing(thing) } label: {
                    Text(thing)
                        .font(.body.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityHint("Change it")
                Button { model.sheet = .studio } label: {
                    Image(systemName: "headphones")
                        .font(.title3)
                        .foregroundStyle(RickArt.orange)
                }
                .accessibilityLabel("Start a studio hour for it")
            }
            if Calendar.current.component(.hour, from: Date()) >= Life.eveningHour {
                Button("Not today", action: model.restToday)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 40)
            }
        }
    }

    private func done(_ thing: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(RickArt.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(thing)
                    .font(.body.weight(.semibold))
                Text("Done. It's in his room.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.sheet = .room } label: {
                Image(systemName: "sofa")
                    .font(.title3)
            }
            .accessibilityLabel("Otto's room")
        }
    }

    private func startEditing(_ text: String = "") {
        draft = text
        editing = true
        focused = true
    }

    /// Saved on Done or on looking away. Empty words while changing it take
    /// the thing away.
    private func save() {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty || editing { model.setToday(words) }
        editing = false
        focused = false
        draft = ""
    }
}
