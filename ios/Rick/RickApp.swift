// Otto for iPhone: the app. He stands on the page doing what the hour has him
// doing — animated, unlike the widget — with his current line above him.
// Another thought, keep it, share it as a picture. Below him, the day's one
// thing; at the top, the idea jar, a studio hour, his room, and the thoughts you kept.

import SwiftUI
import UserNotifications
import WidgetKit

@main
struct RickApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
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

/// Set up before anything else, so a notification answered with the app
/// closed is handled when iOS wakes it for that.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Mornings.register()
        UNUserNotificationCenter.current().delegate = NotificationAnswers.shared
        return true
    }
}

/// Answers typed into a notification: the day's one thing in the morning,
/// the jar's idea taken, or what you made when a studio hour ends.
final class NotificationAnswers: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationAnswers()
    static let lifeChanged = Notification.Name("otto.life")

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        let typed = (response as? UNTextInputNotificationResponse)?.userText ?? ""
        let studio = content.categoryIdentifier == Mornings.studioCategory
        switch response.actionIdentifier {
        case Mornings.answerAction where studio:
            await StudioHour.finish(note: typed)
        case Mornings.answerAction:
            SharedLife.update { $0.setToday(typed, at: Date()) }
        case Mornings.pickAction:
            if let id = content.userInfo["idea"] as? String { SharedLife.update { $0.pickIdea(id, at: Date()) } }
        case UNNotificationDefaultActionIdentifier:
            await MainActor.run { AppRoute.go(studio ? "studio" : "today") }
        default:
            break
        }
        if let life = SharedLife.load() { await Mornings.plan(life) }
        WidgetCenter.shared.reloadAllTimelines()
        await MainActor.run { NotificationCenter.default.post(name: Self.lifeChanged, object: nil) }
    }
}

@MainActor
final class RickModel: ObservableObject {
    @Published private(set) var thought: Thought
    @Published private(set) var kept: [String]
    @Published var nodding = false
    /// Your day as the widgets see it, and everything you've made, filed here.
    @Published private(set) var life: Life
    @Published private(set) var made: [Made]
    @Published var sheet: RickSheet?
    /// A widget link asked to name the day's one thing.
    @Published var askingToday = false
    /// The jar was opened to write a new idea straight away.
    @Published var catchingIdea = false
    private var observers: [NSObjectProtocol] = []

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
        life = SharedLife.current
        made = MadeArchive.load()
        syncLife()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AppRoute.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followRoute() }
        })
        observers.append(center.addObserver(forName: NotificationAnswers.lifeChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncLife() }
        })
        followRoute()
    }

    /// Where an intent (Catch an idea) or a tapped notification asked to go.
    func followRoute() {
        guard let place = AppRoute.take() else { return }
        open(URL(string: "rick://\(place)")!)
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

    // MARK: The day

    var todayText: String? {
        guard let it = life.intention(on: Date()), it.outcome == nil else { return nil }
        return it.text
    }

    /// Files what the widgets added into the app's own list, keeps the shared
    /// count in step with it, and brings up the studio question if it's waiting.
    func syncLife() {
        guard let shared = SharedLife.load() else {
            life = SharedLife.current
            return
        }
        let known = Set(made.map(\.id))
        let waiting = shared.inbox.filter { !known.contains($0.id) }
        if !waiting.isEmpty {
            made = (made + waiting).sorted { $0.date < $1.date }
            MadeArchive.save(made)
        }
        if !shared.inbox.isEmpty || shared.archived != made.count {
            let filed = Set(shared.inbox.map(\.id))
            let total = made.count
            life = SharedLife.update { day in
                day.filed(filed, total: total)
                return true
            } ?? shared
            WidgetCenter.shared.reloadAllTimelines()
        } else {
            life = shared
        }
        if case .over = life.studio(at: Date()), sheet == nil { sheet = .studio }
    }

    private func change(_ edit: (inout Life) -> Bool) {
        if let saved = SharedLife.update(edit) {
            syncLife()
            WidgetCenter.shared.reloadAllTimelines()
            Task { await Mornings.plan(saved) }
        }
    }

    // MARK: The idea jar

    func addIdea(_ text: String) { change { $0.addIdea(text, at: Date()) } }
    func removeIdea(_ idea: Idea) { change { $0.removeIdea(idea.id) } }
    func pickIdea(_ idea: Idea) { change { $0.pickIdea(idea.id, at: Date()) } }
    var suggestion: Idea? { life.intention(on: Date()) == nil ? life.suggestion(on: Date()) : nil }

    /// Each morning's question, at this time (minutes after midnight), or none.
    func setMorning(_ minutes: Int?) {
        Task {
            if minutes != nil, !(await Mornings.allow()) { return }
            change { $0.setMorning(minutes) }
        }
    }

    /// Coming back to the app: the week's morning questions, from the day as it is.
    func planMornings() { Task { [life] in await Mornings.plan(life) } }

    func setToday(_ text: String) { change { $0.setToday(text, at: Date()) } }

    func didToday() {
        change { $0.didToday(at: Date()) }
        celebrate()
    }

    func restToday() { change { $0.restToday(at: Date()) } }

    func didLine() {
        change { [text = thought.text] in $0.didLine(text, at: Date()) }
        celebrate()
    }

    var canMarkLine: Bool { RickArt.actions.contains(thought.text) && !life.didLine(thought.text, on: Date()) }

    func startStudio(minutes: Int) {
        Task {
            await StudioHour.askToRemind()
            await StudioHour.start(minutes: minutes)
            syncLife()
        }
    }

    func finishStudio(note: String) {
        let made = !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Task {
            await StudioHour.finish(note: note)
            syncLife()
            if made { celebrate() }
        }
    }

    /// Taking something back out of the room.
    func removeMade(_ item: Made) {
        made.removeAll { $0.id == item.id }
        MadeArchive.save(made)
        syncLife()
    }

    @Published var celebrating = false

    func celebrate() {
        celebrating = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.celebrating = false }
    }

    func toggleKeep() {
        if isKept { kept.removeAll { $0 == thought.text } } else { kept.insert(thought.text, at: 0) }
        defaults.set(kept, forKey: "kept")
    }

    func remove(at offsets: IndexSet) {
        kept.remove(atOffsets: offsets)
        defaults.set(kept, forKey: "kept")
    }

    /// rick://thought?text=… — the widget opening the app on its line;
    /// rick://today, rick://studio, rick://room — its other links.
    func open(_ url: URL) {
        guard url.scheme == "rick" else { return }
        syncLife()
        switch url.host {
        case "today": sheet = nil; askingToday = true; return
        case "studio": sheet = .studio; return
        case "room": sheet = .room; return
        case "idea": sheet = .ideas; catchingIdea = true; return
        default: break
        }
        guard let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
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

enum RickSheet: String, Identifiable {
    case kept, room, studio, ideas
    var id: String { rawValue }
}

struct RickScreen: View {
    @EnvironmentObject private var model: RickModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            (scheme == .dark ? RickArt.night : RickArt.paper).ignoresSafeArea()
            VStack(spacing: 18) {
                HStack(spacing: 22) {
                    Spacer()
                    Button { model.sheet = .ideas } label: {
                        Image(systemName: "lightbulb")
                    }
                    .accessibilityLabel("Idea jar")
                    Button { model.sheet = .studio } label: {
                        Image(systemName: "headphones")
                    }
                    .accessibilityLabel("Studio hour")
                    Button { model.sheet = .room } label: {
                        Image(systemName: "sofa")
                    }
                    .accessibilityLabel("Otto's room")
                    Button { model.sheet = .kept } label: {
                        Image(systemName: "bookmark")
                    }
                    .accessibilityLabel("Kept thoughts")
                }
                .font(.title3)
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    ThoughtText(text: model.thought.shown, size: 30)
                    Attribution(thought: model.thought)
                    lineDone
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .id(model.thought.text)
                .transition(.opacity)
                AnimatedRick(pose: model.celebrating ? Pose(animation: "fistpump", frame: 0)
                                 : model.nodding ? Pose(animation: "nod", frame: 0) : model.pose,
                             outfit: model.outfit)
                    // Up to 230 pt, smaller when the keyboard is up for the Today card.
                    .frame(minHeight: 76, maxHeight: 230)
                    .layoutPriority(1)
                    .onTapGesture { model.another() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Another thought")
                Spacer()
                TodayCard()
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
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .tint(scheme == .dark ? RickArt.paper : RickArt.ink)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .kept: KeptList().environmentObject(model)
            case .room: RoomSheet().environmentObject(model)
            case .studio: StudioSheet().environmentObject(model)
            case .ideas: IdeasSheet().environmentObject(model)
            }
        }
        .onChange(of: phase) { _, now in
            if now == .active {
                model.refresh()
                model.syncLife()
                model.followRoute()
                model.planMornings()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    /// One of his lines that asks you to do something: tick it off once a day.
    @ViewBuilder private var lineDone: some View {
        if RickArt.actions.contains(model.thought.text) {
            Group {
                if model.canMarkLine {
                    Button(action: model.didLine) {
                        Label("Did it", systemImage: "circle")
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                } else {
                    Label("Did it today", systemImage: "checkmark.circle.fill")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(RickArt.orange)
            .padding(.top, 2)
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

/// The Mac app's thought picture, for sharing: the line on paper, Otto beside it.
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
