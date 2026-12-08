// His room, and the list of what put each thing there. Swipe one away to take
// it back out (a Did it tapped by mistake, say).

import SwiftUI

struct RoomSheet: View {
    @EnvironmentObject private var model: RickModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    RoomView(count: model.made.count, pose: model.pose, outfit: model.outfit, date: Date())
                        .frame(height: 230)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } footer: {
                    Text(Self.caption(model.made.count))
                }
                Section("What put it there") {
                    if model.made.isEmpty {
                        Text("Do one thing today and tap Did it. It'll show up here, and in his room.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.made.reversed()) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: Self.symbol(item.kind))
                                .foregroundStyle(RickArt.orange)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.note)
                                    .font(.custom("Georgia", size: 17))
                                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("Take out", role: .destructive) { model.removeMade(item) }
                        }
                    }
                }
            }
            .navigationTitle("Rick's room")
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    static func caption(_ count: Int) -> String {
        switch count {
        case 0: return "Empty, for now. Everything you make or do puts something here."
        case 1: return "One thing made. It shows."
        default:
            let full = count >= RoomArt.slots.count ? " The room's full; he's counting." : ""
            return "\(count) things made.\(full)"
        }
    }

    static func symbol(_ kind: Made.Kind) -> String {
        switch kind {
        case .oneThing: return "checkmark.circle"
        case .action: return "figure.walk"
        case .studio: return "headphones"
        }
    }
}
