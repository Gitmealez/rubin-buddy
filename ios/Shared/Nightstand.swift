// The small widget in StandBy — the phone charging on its side — where iOS
// takes the background away and shows the widget big. At night he's asleep
// under a few stars and says nothing: the phone as a quiet clock, not a feed.
// By day, him and a short line.

import SwiftUI

struct NightstandRick: View {
    let moment: Moment

    private var asleep: Bool { moment.pose.animation == "sleep" }

    var body: some View {
        ZStack {
            if asleep || Sky.isNight(at: moment.date) { Stars() }
            VStack(spacing: 8) {
                RickSprite(image: RickArt.image(for: moment.pose, outfit: moment.outfit), maxPoints: asleep ? 4 : 3)
                    .frame(maxHeight: .infinity)
                if !asleep {
                    Text(moment.thought.text)
                        .font(.custom("Georgia", fixedSize: 14))
                        .foregroundStyle(RickArt.paper)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
