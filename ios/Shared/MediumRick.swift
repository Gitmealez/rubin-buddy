// The medium widget: Rick standing on the widget's floor, saying his line in
// the Mac app's speech bubble, under a sky that follows the day.
//
// Shared with the app so its hidden gallery (launch with -widgetGallery) can
// draw every hour and both looks side by side. iOS hands a widget one of two
// looks: full colour, or — on a Clear or Tinted home screen — "accented",
// where it drops the background and draws everything but Rick in one tint.

import SwiftUI

/// What the sky behind him is doing at that hour.
enum Sky {
    static func colors(at date: Date, calendar: Calendar = .current) -> [Color] {
        switch calendar.component(.hour, from: date) {
        case 5..<8:   // dawn
            return [Color(red: 0.96, green: 0.80, blue: 0.68), Color(red: 0.97, green: 0.93, blue: 0.87)]
        case 8..<17:  // day: a shade under his paper, so his white pom-pom and outline still read
            return [Color(red: 0.91, green: 0.88, blue: 0.82), Color(red: 0.85, green: 0.81, blue: 0.74)]
        case 17..<19: // golden hour
            return [Color(red: 0.97, green: 0.78, blue: 0.56), Color(red: 0.84, green: 0.53, blue: 0.40)]
        case 19..<21: // dusk
            return [Color(red: 0.45, green: 0.38, blue: 0.54), Color(red: 0.21, green: 0.18, blue: 0.29)]
        default:      // night
            return [Color(red: 0.09, green: 0.10, blue: 0.18), Color(red: 0.17, green: 0.15, blue: 0.25)]
        }
    }

    static func isNight(at date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 20 || hour < 5
    }

    static func gradient(at date: Date) -> LinearGradient {
        LinearGradient(colors: colors(at: date), startPoint: .top, endPoint: .bottom)
    }
}

/// The Mac app's bubble: bevelled corners — drawn on a grid, not rounded —
/// and a tail reaching left to whoever's talking.
struct BubbleShape: Shape {
    var cut: CGFloat = 7
    var tail: CGFloat = 11
    /// The tail's tip, measured down from the top; nil puts it halfway.
    var tailY: CGFloat? = nil

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX + tail, y: rect.minY, width: rect.width - tail, height: rect.height)
        let tip = min(max(tailY ?? body.midY, body.minY + cut + 9), body.maxY - cut - 9)
        var path = Path()
        path.move(to: CGPoint(x: body.minX + cut, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX - cut, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX, y: body.minY + cut))
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - cut))
        path.addLine(to: CGPoint(x: body.maxX - cut, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX + cut, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX, y: body.maxY - cut))
        path.addLine(to: CGPoint(x: body.minX, y: tip + 7))
        path.addLine(to: CGPoint(x: rect.minX, y: tip + 4))
        path.addLine(to: CGPoint(x: body.minX, y: tip - 5))
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + cut))
        path.closeSubpath()
        return path
    }
}

/// A few pixel stars over his head at night.
struct Stars: View {
    private static let spots: [(CGFloat, CGFloat, CGFloat)] = [  // x, y as fractions; size in points
        (0.05, 0.10, 2), (0.17, 0.05, 3), (0.27, 0.16, 2), (0.10, 0.27, 2),
        (0.33, 0.07, 2), (0.92, 0.08, 2), (0.97, 0.20, 3), (0.62, 0.04, 2),
    ]

    var body: some View {
        GeometryReader { space in
            ForEach(Self.spots.indices, id: \.self) { index in
                let (x, y, size) = Self.spots[index]
                Rectangle()
                    .fill(RickArt.paper.opacity(index % 3 == 0 ? 0.55 : 0.85))
                    .frame(width: size, height: size)
                    .position(x: (x * space.size.width).rounded(), y: (y * space.size.height).rounded())
            }
        }
    }
}

struct MediumRick<Another: View>: View {
    let glance: Glance
    /// Clear or Tinted home screen: no background, one tint for everything but him.
    let accented: Bool
    let another: Another

    private var moment: Moment { glance.moment }

    /// Who said it, for a quote; otherwise the theme it sits under.
    private var label: String {
        if let author = moment.thought.author { return author.uppercased() }
        return moment.thought.theme.isEmpty ? "RICK" : moment.thought.theme.uppercased()
    }


    /// Asleep or meditating, he isn't talking: a thought bubble instead.
    private var dreaming: Bool { ["sleep", "meditate"].contains(moment.pose.animation) }

    var body: some View {
        GeometryReader { space in
            let rows = CGFloat(RickArt.manifest?.height ?? 38)
            let cols = CGFloat(RickArt.manifest?.width ?? 26)
            // As big as the widget's height allows, in whole points per pixel.
            let pixel = max(2, floor((space.size.height - 6) / rows))
            ZStack(alignment: .bottomLeading) {
                if !accented, Sky.isNight(at: moment.date) { Stars() }
                HStack(alignment: .center, spacing: 0) {
                    RickSprite(image: RickArt.image(for: moment.pose, outfit: moment.outfit), maxPoints: pixel)
                        .frame(width: cols * pixel, height: rows * pixel)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 3)
                        // A new pose fades in when the widget changes.
                        .id("\(moment.pose.animation)-\(moment.pose.frame)")
                        .transition(.opacity)
                        .accessibilityHidden(true)
                    bubble
                        .padding(.vertical, 12)
                        .padding(.trailing, 14)
                }
                .padding(.leading, 6)
            }
        }
    }

    private var bubble: some View {
        let ink: Color = accented ? .primary : RickArt.ink
        let tail: CGFloat = dreaming ? 0 : 11
        let shape = BubbleShape(tail: tail)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(ink.opacity(accented ? 0.75 : 0.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if !glance.replaced { another }
            }
            line(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(moment.thought.text)
                .transition(.push(from: .bottom))
            TodayStrip(glance: glance, ink: ink, accented: accented)
        }
        .padding(.leading, tail + 12)
        .padding(.trailing, 12)
        .padding(.vertical, 11)
        .background {
            if accented {
                shape.fill(Color.primary.opacity(0.12))
                    .overlay(shape.stroke(Color.primary.opacity(0.7), lineWidth: 1.5))
            } else {
                shape.fill(RickArt.paper)
                    .overlay(shape.stroke(RickArt.ink, lineWidth: 2))
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            }
        }
        // A thought bubble trails off in squares toward him.
        .overlay(alignment: .leading) {
            if dreaming {
                ZStack {
                    dot(7).offset(x: -10, y: 2)
                    dot(4).offset(x: -19, y: 13)
                }
            }
        }
    }

    /// As big as the line allows: a short one gets one big line of type, a
    /// longer one wraps smaller, and the longest shrink to fit. Fixed sizes —
    /// the layout is measured, so the phone's text size doesn't move it.
    private func line(_ ink: Color) -> some View {
        ViewThatFits(in: .horizontal) {
            type(31, ink).lineLimit(1)
            type(27, ink).lineLimit(1)
            type(moment.thought.text.count <= 34 ? 25 : 23, ink)
                .lineLimit(4)
                .minimumScaleFactor(0.55)
        }
    }

    private func type(_ size: CGFloat, _ ink: Color) -> some View {
        Text(moment.thought.shown)
            .font(.custom("Georgia", fixedSize: size))
            .foregroundStyle(ink)
    }

    /// One square of the thought bubble's trail, drawn like the bubble itself
    /// so it never reads as a stray pixel on a Clear or Tinted home screen.
    private func dot(_ size: CGFloat) -> some View {
        Rectangle()
            .fill(accented ? AnyShapeStyle(Color.primary.opacity(0.12)) : AnyShapeStyle(RickArt.paper))
            .overlay(Rectangle().stroke(accented ? Color.primary.opacity(0.7) : RickArt.ink, lineWidth: 1.5))
            .frame(width: size, height: size)
    }
}
