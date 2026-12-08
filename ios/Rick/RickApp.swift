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
            RickScreen()
                .environmentObject(model)
                .onOpenURL { model.open($0) }
        }
    }
}

@MainActor
final class RickModel: ObservableObject {
    @Published private(set) var thought: Thought
    @Published private(set) var kept: [String]
    @Published var nodding = false

    private var skip: Int
    private let defaults = UserDefaults.standard

    init() {
        skip = defaults.integer(forKey: "appSkip")
        kept = defaults.stringArray(forKey: "kept") ?? []
        thought = RickArt.deck.thought(at: Date(), skip: defaults.integer(forKey: "appSkip"))
    }

    var outfit: String? { Schedule.outfit(on: Date()) }
    var pose: Pose { Schedule.pose(at: Date()) }
    var isKept: Bool { kept.contains(thought.text) }

    func another() {
        skip += 1
        defaults.set(skip, forKey: "appSkip")
        thought = RickArt.deck.thought(at: Date(), skip: skip)
        nod()
    }

    func refresh() {
        thought = RickArt.deck.thought(at: Date(), skip: skip)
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
        thought = RickArt.deck.all.first { $0.text == text } ?? Thought(text: text, theme: "")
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
                ThoughtText(text: model.thought.text, size: 30)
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
                    ThoughtText(text: text)
                        .padding(.vertical, 6)
                        .contextMenu {
                            Button("Copy") { UIPasteboard.general.string = text }
                            ShareLink(item: ThoughtCard.image(for: Thought(text: text, theme: ""), outfit: model.outfit),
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
