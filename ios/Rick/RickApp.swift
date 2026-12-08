// Rick for iPhone: the app. He stands on the page doing what the hour has him
// doing — animated, unlike the widget — with his current line above him.
// Another thought, keep it, share it as a picture.

import SwiftUI
import WidgetKit

@main
struct RickApp: App {
    @StateObject private var model = RickModel()

    var body: some Scene {
        WindowGroup {
            if CommandLine.arguments.contains("-widgetGallery") {
                WidgetGallery()
            } else {
                RickScreen()
                    .environmentObject(model)
                    .onOpenURL { model.open($0) }
            }
        }
    }
}

@MainActor
final class RickModel: ObservableObject {
    @Published private(set) var thought: Thought
    @Published private(set) var kept: [String]
    @Published var nodding = false

    /// Another taps, shared with the widgets so both show the same line.
    private var skip: Int
    private let defaults = UserDefaults.standard
    /// When the line on screen was chosen, so coming back to the app only
    /// changes it once the hour has moved on.
    private var shownAt = Date()

    init() {
        let skip = SharedSkip.value
        self.skip = skip
        kept = defaults.stringArray(forKey: "kept") ?? []
        thought = RickArt.deck.thought(at: Date(), skip: skip)
    }

    var outfit: String? { Schedule.outfit(on: Date()) }
    var pose: Pose { Schedule.pose(at: Date()) }
    var isKept: Bool { kept.contains(thought.text) }

    func another() {
        skip = SharedSkip.advance()
        thought = RickArt.deck.thought(at: Date(), skip: skip)
        shownAt = Date()
        WidgetCenter.shared.reloadAllTimelines()
        nod()
    }

    /// Coming back to the app: a new hour, or an Another tapped on the
    /// widget meanwhile, brings the line the widget shows. Otherwise keep
    /// what's showing — above all the line the widget just opened it on (the
    /// link arrives before the app turns active, and used to be replaced).
    func refresh() {
        let latest = SharedSkip.value
        guard latest != skip || !Calendar.current.isDate(shownAt, equalTo: Date(), toGranularity: .hour) else { return }
        skip = latest
        thought = RickArt.deck.thought(at: Date(), skip: skip)
        shownAt = Date()
    }

    func toggleKeep() {
        if isKept { kept.removeAll { $0 == thought.text } } else { kept.insert(thought.text, at: 0) }
        defaults.set(kept, forKey: "kept")
    }

    func remove(at offsets: IndexSet) {
        kept.remove(atOffsets: offsets)
        defaults.set(kept, forKey: "kept")
    }

    /// rick://thought?text=… — the widget opening the app on its line.
    func open(_ url: URL) {
        guard url.scheme == "rick",
            let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "text" })?.value
        else { return }
        thought = RickArt.thought(for: text)
        skip = SharedSkip.value
        shownAt = Date()
        nod()
    }

    func nod() {
        nodding = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in self?.nodding = false }
    }
}

struct RickScreen: View {
    @EnvironmentObject private var model: RickModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var showingKept = false

    var body: some View {
        ZStack {
            (scheme == .dark ? RickArt.night : RickArt.paper).ignoresSafeArea()
            VStack(spacing: 24) {
                HStack {
                    Spacer()
                    Button { showingKept = true } label: {
                        Label("Kept", systemImage: "bookmark")
                    }
                    .accessibilityLabel("Kept thoughts")
                }
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    ThoughtText(text: model.thought.shown, size: 30)
                    Attribution(thought: model.thought)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .id(model.thought.text)
                .transition(.opacity)
                AnimatedRick(pose: model.nodding ? Pose(animation: "nod", frame: 0) : model.pose,
                             outfit: model.outfit)
                    .frame(height: 260)
                    .onTapGesture { model.another() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Another thought")
                Spacer()
                HStack(spacing: 12) {
                    Button {
                        withAnimation { model.another() }
                    } label: {
                        Label("Another thought", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(RickArt.orange)
                    Button(action: model.toggleKeep) {
                        Image(systemName: model.isKept ? "bookmark.fill" : "bookmark")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(model.isKept ? "Kept" : "Keep this thought")
                    ShareLink(item: ThoughtCard.image(for: model.thought, outfit: model.outfit),
                              preview: SharePreview(model.thought.text,
                                                    image: ThoughtCard.image(for: model.thought, outfit: model.outfit))) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Share as a picture")
                }
                .controlSize(.large)
                InstallNote()
            }
            .padding(24)
        }
        .tint(scheme == .dark ? RickArt.paper : RickArt.ink)
        .sheet(isPresented: $showingKept) { KeptList().environmentObject(model) }
        .onChange(of: phase) { _, now in
            if now == .active {
                model.refresh()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }
}

/// His animation for the pose, playing at the Mac app's 30 ticks a second,
/// each frame held for its own count — the same timings as on the desktop.
struct AnimatedRick: View {
    let pose: Pose
    let outfit: String?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            RickSprite(image: frame(at: context.date), maxPoints: 7)
        }
    }

    private func frame(at date: Date) -> UIImage? {
        guard let frames = RickArt.manifest?.animations[pose.animation]?.frames, !frames.isEmpty else {
            return RickArt.image(for: pose, outfit: outfit)
        }
        let total = max(1, frames.reduce(0) { $0 + max(1, $1.hold) })
        var tick = Int(date.timeIntervalSinceReferenceDate * 30) % total
        for (index, frame) in frames.enumerated() {
            tick -= max(1, frame.hold)
            if tick < 0 {
                return RickArt.image(for: Pose(animation: pose.animation, frame: index), outfit: outfit)
            }
        }
        return RickArt.image(for: pose, outfit: outfit)
    }
}

struct KeptList: View {
    @EnvironmentObject private var model: RickModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.kept.isEmpty {
                    Text("A thought worth keeping will find you.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.kept, id: \.self) { text in
                    let thought = RickArt.thought(for: text)
                    VStack(alignment: .leading, spacing: 6) {
                        ThoughtText(text: thought.shown)
                        Attribution(thought: thought, withSource: false)
                    }
                    .padding(.vertical, 6)
                    .contextMenu {
                        Button("Copy") {
                            UIPasteboard.general.string = thought.author.map { "\(text) — \($0)" } ?? text
                        }
                        ShareLink(item: ThoughtCard.image(for: thought, outfit: model.outfit),
                                  preview: SharePreview(text))
                    }
                }
                .onDelete(perform: model.remove)
            }
            .navigationTitle("Kept")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

/// Who said it and where, under a quote. His own lines go unsigned.
struct Attribution: View {
    let thought: Thought
    var withSource = true

    var body: some View {
        if let who = thought.author {
            VStack(alignment: .leading, spacing: 2) {
                Text("— \(who)")
                    .font(.subheadline.weight(.semibold))
                if withSource, let source = thought.source {
                    Text(source)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}

/// The Mac app's thought picture, for sharing: the line on paper, Rick beside it.
enum ThoughtCard {
    @MainActor
    static func image(for thought: Thought, outfit: String?) -> Image {
        let card = HStack(alignment: .bottom, spacing: 28) {
            VStack(alignment: .leading, spacing: 18) {
                Text("“\(thought.text)”")
                    .font(.custom("Georgia", size: 40))
                    .foregroundStyle(RickArt.ink)
                    .minimumScaleFactor(0.5)
                if let who = thought.author {
                    Text("— \(who)")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(RickArt.ink.opacity(0.8))
                }
                Text("A little company for the work. · rick-buddy.netlify.app")
                    .font(.system(size: 16))
                    .foregroundStyle(RickArt.ink.opacity(0.7))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RickSprite(image: RickArt.image(for: Pose(animation: "idle", frame: 0), outfit: outfit), maxPoints: 5)
                .frame(width: 130, height: 190)
        }
        .padding(56)
        .frame(width: 1000, height: 560)
        .background(RickArt.paper)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        return renderer.uiImage.map { Image(uiImage: $0) } ?? Image(systemName: "quote.bubble")
    }
}

/// A free Apple ID's installs expire a week after they're made. Say when this
/// one does, so an expiry is never a surprise.
struct InstallNote: View {
    var body: some View {
        if let until = Self.expiry {
            Text("This install lasts until \(until.formatted(date: .abbreviated, time: .omitted)).")
                .font(.caption)
                .foregroundStyle(until.timeIntervalSinceNow < 2 * 86400 ? .red : .secondary)
        }
    }

    /// The expiry inside the app's own provisioning profile — a signed blob
    /// with a plain XML plist in the middle.
    static let expiry: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
            let data = try? Data(contentsOf: url),
            let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
            let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }()
}

/// Launch with -widgetGallery: the medium widget at an iPhone Pro Max's size,
/// through the day and in both looks iOS gives it, for checking the design in
/// one screenshot. Not reachable from the app's own screens.
struct WidgetGallery: View {
    private let hours = [7, 12, 18, 20, 2]

    private func moment(at hour: Int) -> Moment {
        let date = Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: Date()) ?? Date()
        return Moment.day(from: date, hours: 0, skip: hour, deck: RickArt.deck)[0]
    }

    /// A thought pinned to an hour, whatever the deck would deal.
    private func pinned(_ thought: Thought, hour: Int = 12) -> Moment {
        let date = Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: Date()) ?? Date()
        return Moment(date: date, thought: thought, pose: Schedule.pose(at: date), outfit: Schedule.outfit(on: date))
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

    private func card(_ hour: Int, accented: Bool, moment fixed: Moment? = nil,
                      size: CGSize = CGSize(width: 364, height: 170)) -> some View {
        let moment = fixed ?? moment(at: hour)
        return MediumRick(
            moment: moment, accented: accented,
            another: Image(systemName: "arrow.clockwise")
                .font(.caption.weight(.semibold))
                .foregroundStyle(accented ? AnyShapeStyle(.primary) : AnyShapeStyle(RickArt.orange)))
            .frame(width: size.width, height: size.height)
            .background {
                if accented {
                    ZStack {
                        LinearGradient(colors: [Color(red: 0.55, green: 0.40, blue: 0.27), Color(red: 0.30, green: 0.22, blue: 0.17)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Rectangle().fill(.ultraThinMaterial)
                    }
                } else {
                    Sky.gradient(at: moment.date)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, accented ? .dark : .light)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                card(12, accented: true, moment: shortest)
                if let quote {
                    card(15, accented: true, moment: quote)
                    card(15, accented: false, moment: quote, size: CGSize(width: 329, height: 155))
                }
                card(12, accented: false, moment: longest, size: CGSize(width: 343, height: 161))
                card(12, accented: true, moment: longest, size: CGSize(width: 329, height: 155))
                card(12, accented: true)
                card(2, accented: true)
                ForEach(hours, id: \.self) { card($0, accented: false) }
            }
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background(Color(red: 0.35, green: 0.33, blue: 0.36))
    }
}
