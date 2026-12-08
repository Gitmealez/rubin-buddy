// The studio hour in the app: pick a length, watch him keep time with his
// headphones on, and at the end say what you made.

import SwiftUI

struct StudioSheet: View {
    @EnvironmentObject private var model: RickModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var note = ""
    @State private var endingEarly = false
    @FocusState private var writing: Bool

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(at: context.date)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background((scheme == .dark ? RickArt.night : RickArt.paper).ignoresSafeArea())
            .toolbar { Button("Close") { dismiss() } }
        }
        .tint(scheme == .dark ? RickArt.paper : RickArt.ink)
    }

    @ViewBuilder private func content(at now: Date) -> some View {
        switch (model.life.studio(at: now), endingEarly) {
        case (.running(let end, let thing), false):
            running(end: end, thing: thing)
        case (.running(_, let thing), true), (.over(let thing), _):
            ask(thing: thing)
        case (nil, _):
            if model.life.studio != nil { ask(thing: model.life.studio?.thing) } else { start }
        }
    }

    private var start: some View {
        VStack(spacing: 20) {
            Spacer()
            AnimatedRick(pose: Pose(animation: "groove", frame: 0), outfit: model.outfit)
                .frame(height: 220)
            Text("Studio hour")
                .font(.custom("Georgia", size: 30))
            Text(model.todayText.map { "For: \($0)" } ?? "Make something. He'll keep time.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            HStack(spacing: 12) {
                ForEach(StudioHour.lengths, id: \.self) { minutes in
                    Button {
                        model.startStudio(minutes: minutes)
                    } label: {
                        Text("\(minutes) min").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(minutes == model.life.studioMinutes ? RickArt.orange : .gray)
                }
            }
            .controlSize(.large)
        }
    }

    private func running(end: Date, thing: String?) -> some View {
        VStack(spacing: 18) {
            Spacer()
            AnimatedRick(pose: Pose(animation: "groove", frame: 0), outfit: model.outfit)
                .frame(height: 240)
            Text(timerInterval: Date()...max(Date(), end), countsDown: true)
                .font(.system(size: 54, weight: .semibold).monospacedDigit())
            Text(thing ?? "Make something.")
                .font(.custom("Georgia", size: 22))
                .multilineTextAlignment(.center)
            Text("It's on your Lock Screen too. Put the phone down.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Done early") { endingEarly = true }
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
    }

    private func ask(thing: String?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Spacer()
                AnimatedRick(pose: Pose(animation: "proud", frame: 0), outfit: model.outfit)
                    .frame(height: 170)
                Spacer()
            }
            Text("Time. What did you make?")
                .font(.custom("Georgia", size: 28))
            if let thing { Text("For: \(thing)").foregroundStyle(.secondary) }
            TextField("A verse, a sketch, three pages…", text: $note, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
                .focused($writing)
                .submitLabel(.done)
            Button {
                model.finishStudio(note: note)
                dismiss()
            } label: {
                Text("Put it in the room").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(RickArt.orange)
            .controlSize(.large)
            .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Nothing this time") {
                model.finishStudio(note: "")
                dismiss()
            }
            .frame(maxWidth: .infinity)
            Spacer()
        }
        .onAppear { writing = true }
    }
}
