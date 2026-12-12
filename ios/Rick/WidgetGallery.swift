// Launch with -widgetGallery: the widgets at an iPhone Pro Max's size and the
// smallest phone's, through the day, in both looks iOS gives them, and in
// every state of your day — for checking the design in a few screenshots.
// Not reachable from the app's own screens.

import SwiftUI

struct WidgetGallery: View {
    private let hours = [7, 12, 18, 20, 2]

    private func date(_ hour: Int, _ minute: Int = 30) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    private func moment(at hour: Int) -> Moment {
        Moment.day(from: date(hour), hours: 0, skip: hour, deck: RickArt.deck)[0]
    }

    /// A thought pinned to an hour, whatever the deck would deal.
    private func pinned(_ thought: Thought, hour: Int = 12) -> Moment {
        let at = date(hour)
        return Moment(date: at, thought: thought, pose: Schedule.pose(at: at), outfit: Schedule.outfit(on: at))
    }

    /// The worst case: the longest line under the longest label.
    private var longest: Moment {
        let lines = RickArt.deck.all.filter { !$0.isQuote }
        let text = lines.map(\.text).max { $0.count < $1.count } ?? ""
        let theme = lines.map(\.theme).max { $0.count < $1.count } ?? ""
        return pinned(Thought(text: text, theme: theme))
    }

    /// The shortest line, for the biggest type.
    private var shortest: Moment {
        pinned(RickArt.deck.all.filter { !$0.isQuote }.min { $0.text.count < $1.text.count } ?? Thought(text: "", theme: ""))
    }

    /// The worst case for a quote: the longest words under the longest name.
    private var quote: Moment? {
        let quotes = RickArt.deck.all.filter(\.isQuote)
        guard let words = quotes.max(by: { $0.text.count < $1.text.count }),
              let who = quotes.compactMap(\.author).max(by: { $0.count < $1.count }) else { return nil }
        return pinned(Thought(text: words.text, theme: "quotes", author: who), hour: 15)
    }

    // MARK: Days to draw

    private static let thing = "Finish the chorus and send it to Sam"

    private func day(_ build: (inout Life) -> Void) -> Life {
        var life = Life()
        build(&life)
        return life
    }

    private var named: Life { day { _ = $0.setToday(Self.thing, at: date(9)) } }
    private var didIt: Life {
        day { life in
            _ = life.setToday(Self.thing, at: date(9))
            _ = life.didToday(at: date(19, 25))
            life.archived = 11
        }
    }
    private var rested: Life {
        day { life in
            _ = life.setToday(Self.thing, at: date(9))
            _ = life.restToday(at: date(19, 25))
        }
    }
    /// Nothing named, ideas in the jar: the jar's idea is offered.
    private var jarFull: Life {
        day { life in
            _ = life.addIdea("Record the hum from the shower before it's gone for good", at: date(8))
            _ = life.addIdea("Paint the door", at: date(8))
        }
    }
    private var inStudio: Life { day { _ = $0.startStudio(minutes: 25, at: date(15, 20)) } }

    private func glance(_ moment: Moment, _ life: Life = Life()) -> Glance { Glance.make(moment, life: life) }

    /// An action line, so the Did it pill shows.
    private var actionLine: Moment { pinned(Thought(text: "Go outside. Notice one thing.", theme: "stepping away"), hour: 14) }

    // MARK: Cards

    private func card(_ glance: Glance, accented: Bool, size: CGSize = CGSize(width: 364, height: 170)) -> some View {
        MediumRick(
            glance: glance, accented: accented,
            another: Image(systemName: "arrow.clockwise")
                .font(.caption.weight(.semibold))
                .foregroundStyle(accented ? AnyShapeStyle(.primary) : AnyShapeStyle(RickArt.orange)))
            .frame(width: size.width, height: size.height)
            .background { background(accented: accented, date: glance.moment.date) }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, accented ? .dark : .light)
    }

    @ViewBuilder private func background(accented: Bool, date: Date) -> some View {
        if accented {
            ZStack {
                LinearGradient(colors: [Color(red: 0.55, green: 0.40, blue: 0.27), Color(red: 0.30, green: 0.22, blue: 0.17)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Rectangle().fill(.ultraThinMaterial)
            }
        } else {
            Sky.gradient(at: date)
        }
    }

    /// The large widget's room and strip, as the widget lays them out.
    private func large(_ glance: Glance, count: Int, size: CGSize = CGSize(width: 364, height: 382)) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(glance.moment.date, format: .dateTime.weekday(.wide).hour())
                .font(.caption)
                .foregroundStyle(.secondary)
            ThoughtText(text: glance.moment.thought.shown, size: 22).lineLimit(4).layoutPriority(1)
            RoomView(count: count, pose: glance.moment.pose, outfit: glance.moment.outfit, date: glance.moment.date)
                .frame(maxHeight: .infinity)
            TodayStrip(glance: glance, ink: .primary, accented: false, roomy: true)
        }
        .padding(16)
        .frame(width: size.width, height: size.height)
        .background(RickArt.paper)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .environment(\.colorScheme, .light)
    }

    /// The small widget in StandBy, on black, as the nightstand shows it.
    private func nightstand(_ moment: Moment) -> some View {
        NightstandRick(moment: moment)
            .padding(14)
            .frame(width: 170, height: 170)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    var body: some View {
        let args = CommandLine.arguments
        let section = args.contains("-day") ? 1 : args.contains("-room") ? 2 : args.contains("-jar") ? 3 : 0
        ScrollView {
            VStack(spacing: 14) {
                switch section {
                case 1:
                    // The day: named, the worst case at the smallest size, the
                    // evening question, his reactions, the studio, an action line.
                    card(glance(pinned(longest.thought, hour: 11), named), accented: false)
                    card(glance(pinned(longest.thought, hour: 11), named), accented: true, size: CGSize(width: 329, height: 155))
                    if let quote {
                        card(glance(Moment(date: date(11), thought: quote.thought, pose: quote.pose, outfit: quote.outfit), named),
                             accented: false, size: CGSize(width: 329, height: 155))
                    }
                    card(glance(moment(at: 19), named), accented: false)
                    card(glance(moment(at: 19), named), accented: true, size: CGSize(width: 329, height: 155))
                    card(glance(Moment.day(from: date(19, 30), hours: 0, skip: 0, deck: RickArt.deck)[0], didIt), accented: false)
                    card(glance(Moment.day(from: date(19, 30), hours: 0, skip: 0, deck: RickArt.deck)[0], rested), accented: false)
                    card(glance(Moment.day(from: date(15, 30), hours: 0, skip: 0, deck: RickArt.deck)[0], inStudio), accented: false)
                    card(glance(Moment.day(from: date(15, 50), hours: 0, skip: 0, deck: RickArt.deck)[0], inStudio), accented: true)
                    card(glance(moment(at: 10)), accented: false)
                    card(glance(actionLine), accented: false)
                case 2:
                    large(glance(pinned(shortest.thought, hour: 11), named), count: 0)
                    large(glance(moment(at: 14)), count: 8)
                    large(glance(moment(at: 22), didIt), count: RoomArt.slots.count)
                    HStack(spacing: 14) {
                        nightstand(moment(at: 2))
                        nightstand(moment(at: 15))
                    }
                case 3:
                    // The jar's idea, offered on a day with nothing named.
                    card(glance(moment(at: 10), jarFull), accented: false)
                    card(glance(pinned(longest.thought, hour: 10), jarFull), accented: true, size: CGSize(width: 329, height: 155))
                    large(glance(moment(at: 9), jarFull), count: 3)
                default:
                    card(glance(shortest), accented: true)
                    if let quote {
                        card(glance(quote), accented: true)
                        card(glance(quote), accented: false, size: CGSize(width: 329, height: 155))
                    }
                    card(glance(longest), accented: false, size: CGSize(width: 343, height: 161))
                    card(glance(longest), accented: true, size: CGSize(width: 329, height: 155))
                    card(glance(moment(at: 12)), accented: true)
                    card(glance(moment(at: 2)), accented: true)
                    ForEach(hours, id: \.self) { card(glance(moment(at: $0)), accented: false) }
                }
            }
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background(Color(red: 0.35, green: 0.33, blue: 0.36))
    }
}
